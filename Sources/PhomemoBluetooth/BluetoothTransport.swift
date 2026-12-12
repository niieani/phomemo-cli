import Foundation
import IOBluetooth
import PhomemoCore

/// Thin IOBluetooth layer: discovery of paired devices and opening RFCOMM channels.
///
/// Must be used from a single thread; synchronous IOBluetooth calls and the waits
/// below pump that thread's run loop.
struct BluetoothTransport {
    var basebandTimeout: TimeInterval = 5
    var sdpTimeout: TimeInterval = 5

    func pairedDevices() -> [PrinterDescriptor] {
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return devices
            .compactMap { device -> PrinterDescriptor? in
                guard let name = device.name, !name.isEmpty, let address = device.addressString else {
                    return nil
                }
                return PrinterDescriptor(name: name, address: address)
            }
            .sorted { lhs, rhs in
                lhs.name == rhs.name
                    ? lhs.address < rhs.address
                    : lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    /// Opens a baseband link and an RFCOMM channel. One attempt; retries live in the caller.
    func openConnection(to printer: PrinterDescriptor) throws(PrintFailure) -> RFCOMMConnection {
        guard let device = IOBluetoothDevice(addressString: printer.address) else {
            throw PrintFailure(.connectionFailed, "The Bluetooth device \(printer.address) is no longer paired or reachable.")
        }

        let linkWasOpen = device.isConnected()
        try ensureBasebandConnection(to: device, printer: printer)

        let candidates = channelCandidates(for: device)
        var lastStatus: IOReturn = kIOReturnError
        for channelID in candidates {
            let delegate = RFCOMMChannelDelegateProxy()
            var channel: IOBluetoothRFCOMMChannel?
            let status = device.openRFCOMMChannelSync(&channel, withChannelID: channelID, delegate: delegate)
            if status == kIOReturnSuccess, let channel {
                return RFCOMMConnection(channel: channel, delegate: delegate, device: device)
            }
            lastStatus = status
            if status == kIOReturnTimeout {
                // The device stopped answering; probing further channels only burns time.
                break
            }
        }

        // No channel: release the link this attempt opened, or this process keeps holding the
        // printer and every other process fails to open a channel (IOReturn 0xE00002BC).
        if !linkWasOpen {
            _ = device.closeConnection()
        }
        let tried = candidates.map(String.init).joined(separator: ", ")
        throw PrintFailure(
            .connectionFailed,
            "Unable to open an RFCOMM channel to \(printer.name) [\(printer.address)] (IOReturn \(describe(lastStatus)); channels tried: \(tried)). Make sure the printer is on and not connected to another device or app, such as the Phomemo Printer service when using --direct."
        )
    }

    private func ensureBasebandConnection(to device: IOBluetoothDevice, printer: PrinterDescriptor) throws(PrintFailure) {
        if device.isConnected() {
            return
        }
        let status = device.openConnection()
        let deadline = Date().addingTimeInterval(basebandTimeout)
        while !device.isConnected(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
        }
        guard device.isConnected() else {
            throw PrintFailure(
                .connectionFailed,
                "Could not connect to \(printer.name) [\(printer.address)] (IOReturn \(describe(status))). Make sure the printer is powered on and in range."
            )
        }
    }

    /// RFCOMM channels to try: those advertised over SDP, else the full 1…30 range.
    private func channelCandidates(for device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        populateServices(of: device)
        var advertised: [BluetoothRFCOMMChannelID] = []
        for service in device.services as? [IOBluetoothSDPServiceRecord] ?? [] {
            var channelID: BluetoothRFCOMMChannelID = 0
            if service.getRFCOMMChannelID(&channelID) == kIOReturnSuccess, channelID > 0, !advertised.contains(channelID) {
                advertised.append(channelID)
            }
        }
        return advertised.isEmpty ? Array(1...30) : advertised
    }

    private func populateServices(of device: IOBluetoothDevice) {
        if let services = device.services, !services.isEmpty {
            return
        }
        guard device.performSDPQuery(nil) == kIOReturnSuccess else {
            return
        }
        let deadline = Date().addingTimeInterval(sdpTimeout)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
            if let services = device.services, !services.isEmpty {
                return
            }
        }
    }
}

func describe(_ status: IOReturn) -> String {
    String(format: "0x%08X", UInt32(bitPattern: status))
}
