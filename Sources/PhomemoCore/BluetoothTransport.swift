import Foundation
import IOBluetooth

public struct BluetoothPrinterDescriptor: Hashable, Sendable {
    public let name: String
    public let address: String
    public let channelID: BluetoothRFCOMMChannelID

    public init(
        name: String,
        address: String,
        channelID: BluetoothRFCOMMChannelID = 1
    ) {
        self.name = name
        self.address = BluetoothPrinterDescriptor.normalise(address: address)
        self.channelID = channelID
    }

    static func normalise(address: String) -> String {
        address
            .replacingOccurrences(of: "-", with: ":")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
    }
}

public final class BluetoothTransport {
    public enum TransportError: Swift.Error, Sendable {
        case deviceUnavailable(String)
        case channelNotFound
        case connectionFailed(IOReturn)
        case openChannelFailed(IOReturn, [BluetoothRFCOMMChannelID])
        case writeFailed(IOReturn)
        case closeFailed(IOReturn)
    }

    public struct DiscoveryFilter: Hashable, Sendable {
        public var nameSubstring: String?
        public var address: String?

        public init(nameSubstring: String? = nil, address: String? = nil) {
            self.nameSubstring = nameSubstring
            self.address = address.map { BluetoothPrinterDescriptor.normalise(address: $0) }
        }
    }

    public init() {}

    public func pairedPrinters(matching filter: DiscoveryFilter = .phomemoDefault) -> [BluetoothPrinterDescriptor] {
        guard let rawDevices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return []
        }

        return rawDevices
            .compactMap { device in
                guard
                    let name = device.name,
                    !name.isEmpty,
                    let address = device.addressString
                else {
                    return nil
                }

                let normalisedAddress = BluetoothPrinterDescriptor.normalise(address: address)
                if let filteredAddress = filter.address, filteredAddress != normalisedAddress {
                    return nil
                }

                if let substring = filter.nameSubstring,
                   !name.localizedCaseInsensitiveContains(substring) {
                    return nil
                }

                if filter.nameSubstring == nil,
                   !Self.isLikelyPhomemoPrinter(name: name) {
                    return nil
                }

                let resolvedChannel = Self.preferredChannelID(for: device) ?? 1

                return BluetoothPrinterDescriptor(
                    name: name,
                    address: normalisedAddress,
                    channelID: resolvedChannel
                )
            }
            .sorted(by: { lhs, rhs in
                if lhs.name == rhs.name {
                    return lhs.address < rhs.address
                } else {
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
            })
    }

    public func openConnection(to descriptor: BluetoothPrinterDescriptor) throws -> RFCOMMConnection {
        guard let device = IOBluetoothDevice(addressString: descriptor.address) else {
            throw TransportError.deviceUnavailable(descriptor.address)
        }

        try Self.ensureBasebandConnection(for: device)

        let candidates = Self.channelCandidates(for: device, preferred: descriptor.channelID)
        guard !candidates.isEmpty else {
            throw TransportError.channelNotFound
        }

        var lastStatus: IOReturn = kIOReturnError

        for candidateID in candidates {
            let delegateProxy = RFCOMMChannelDelegateProxy()
            var channelPointer: IOBluetoothRFCOMMChannel?
            let status = device.openRFCOMMChannelSync(
                &channelPointer,
                withChannelID: candidateID,
                delegate: delegateProxy
            )

            if status == kIOReturnSuccess, let channel = channelPointer {
                return RFCOMMConnection(channel: channel, delegate: delegateProxy)
            }

            lastStatus = status
        }

        throw TransportError.openChannelFailed(lastStatus, candidates)
    }

    private static func preferredChannelID(for device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        channelCandidates(for: device, preferred: 0).first
    }

    private static func channelCandidates(for device: IOBluetoothDevice, preferred: BluetoothRFCOMMChannelID) -> [BluetoothRFCOMMChannelID] {
        var candidates: [BluetoothRFCOMMChannelID] = []
        var seen = Set<BluetoothRFCOMMChannelID>()

        func appendIfNeeded(_ value: BluetoothRFCOMMChannelID) {
            guard value > 0, !seen.contains(value) else { return }
            candidates.append(value)
            seen.insert(value)
        }

        appendIfNeeded(preferred)

        populateServicesIfNeeded(for: device)

        if let services = device.services as? [IOBluetoothSDPServiceRecord] {
            for service in services {
                var channelID: BluetoothRFCOMMChannelID = 0
                let status = service.getRFCOMMChannelID(&channelID)
                if status == kIOReturnSuccess {
                    appendIfNeeded(channelID)
                }
            }
        }

        for fallback in BluetoothRFCOMMChannelID(1)...BluetoothRFCOMMChannelID(30) {
            appendIfNeeded(fallback)
        }

        return candidates
    }

    private static func isLikelyPhomemoPrinter(name: String) -> Bool {
        let target = name.lowercased()
        let prefixes = ["phomemo", "m02", "m03", "m04", "d30", "d35"]
        return prefixes.contains(where: { target.contains($0) })
    }
}

extension BluetoothTransport {
    private static func ensureBasebandConnection(for device: IOBluetoothDevice) throws {
        if device.isConnected() {
            return
        }

        let status = device.openConnection()

        let timeout: TimeInterval = 5
        let deadline = Date().addingTimeInterval(timeout)
        while !device.isConnected(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
        }

        if !device.isConnected() {
            throw TransportError.connectionFailed(status)
        }
    }
}

extension BluetoothTransport {
    private static func populateServicesIfNeeded(for device: IOBluetoothDevice) {
        if let services = device.services as? [IOBluetoothSDPServiceRecord],
           !services.isEmpty {
            return
        }

        let status = device.performSDPQuery(nil)
        if status != kIOReturnSuccess {
            return
        }

        let timeout: TimeInterval = 5
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))

            if let services = device.services as? [IOBluetoothSDPServiceRecord],
               !services.isEmpty {
                break
            }
        }
    }
}

public final class RFCOMMConnection {
    private let channel: IOBluetoothRFCOMMChannel
    private let delegate: RFCOMMChannelDelegateProxy
    private var closed = false

    init(channel: IOBluetoothRFCOMMChannel, delegate: RFCOMMChannelDelegateProxy) {
        self.channel = channel
        self.delegate = delegate
        self.delegate.onClosed = { [weak self] in
            self?.closed = true
        }
    }

    deinit {
        try? close()
    }

    public func send(_ data: Data) throws {
        guard !closed else {
            throw BluetoothTransport.TransportError.writeFailed(kIOReturnNotOpen)
        }

        try data.withUnsafeBytes { bufferPointer in
            guard let baseAddress = bufferPointer.baseAddress else {
                throw BluetoothTransport.TransportError.writeFailed(kIOReturnBadArgument)
            }

            var offset = 0
            let mtu = Int(max(1, channel.getMTU()))

            while offset < bufferPointer.count {
                let remaining = bufferPointer.count - offset
                let chunkSize = min(remaining, mtu)
                let pointer = baseAddress.advanced(by: offset)

                let result = channel.writeSync(
                    UnsafeMutableRawPointer(mutating: pointer),
                    length: UInt16(chunkSize)
                )

                guard result == kIOReturnSuccess else {
                    throw BluetoothTransport.TransportError.writeFailed(result)
                }

                offset += chunkSize
            }
        }
    }

    public func waitForStatusBytes(
        timeout: TimeInterval,
        drainWindow: TimeInterval = 0.5,
        pollInterval: TimeInterval = 0.05
    ) -> Data? {
        guard !closed else { return nil }

        let timeoutDeadline = Date().addingTimeInterval(max(0, timeout))
        var accumulated = Data()

        while Date() < timeoutDeadline {
            if let chunk = delegate.dequeueAllBufferedData() {
                accumulated.append(chunk)
                break
            }

            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: pollInterval))
        }

        guard !accumulated.isEmpty else {
            return nil
        }

        let drainDeadline = Date().addingTimeInterval(max(0, drainWindow))
        while Date() < drainDeadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: pollInterval))
            guard let chunk = delegate.dequeueAllBufferedData() else {
                break
            }
            accumulated.append(chunk)
        }

        return accumulated
    }

    public func close() throws {
        guard !closed else { return }
        let status = channel.close()
        if status == kIOReturnSuccess {
            closed = true
        } else {
            throw BluetoothTransport.TransportError.closeFailed(status)
        }
    }
}

public extension BluetoothTransport.DiscoveryFilter {
    static let phomemoDefault = BluetoothTransport.DiscoveryFilter(nameSubstring: nil, address: nil)
}

extension BluetoothTransport.TransportError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .deviceUnavailable(let address):
            return "The Bluetooth device at \(address) is no longer paired or reachable."
        case .channelNotFound:
            return "No RFCOMM service advertisement was found on the device. Re-pair the printer or power cycle it and try again."
        case .connectionFailed(let status):
            return "Failed to establish a baseband connection to the printer (IOReturn \(describe(status))). Ensure the printer is powered on and not connected elsewhere."
        case .openChannelFailed(let status, let channels):
            let channelList = channels.map(String.init).joined(separator: ", ")
            return "Unable to open an RFCOMM channel to the printer (IOReturn \(describe(status))). Channels attempted: [\(channelList)]. Ensure Bluetooth permissions are granted and the printer is available."
        case .writeFailed(let status):
            return "Failed while writing to the RFCOMM channel (IOReturn \(describe(status)))."
        case .closeFailed(let status):
            return "Closing the RFCOMM channel failed (IOReturn \(describe(status)))."
        }
    }
}

private func describe(_ status: IOReturn) -> String {
    let hex = String(format: "0x%08X", UInt32(bitPattern: status))
    return "\(hex) / \(status)"
}

final class RFCOMMChannelDelegateProxy: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var onClosed: (() -> Void)?
    private let bufferQueue = DispatchQueue(label: "io.codex.phomemo.rfcomm.buffer")
    private var bufferedChunks: [Data] = []

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        onClosed?()
    }

    func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: UInt16
    ) {
        guard let dataPointer, dataLength > 0 else {
            return
        }

        let chunk = Data(bytes: dataPointer, count: Int(dataLength))
        bufferQueue.sync {
            bufferedChunks.append(chunk)
        }
    }

    func dequeueAllBufferedData() -> Data? {
        bufferQueue.sync {
            guard !bufferedChunks.isEmpty else {
                return nil
            }

            let totalSize = bufferedChunks.reduce(0) { $0 + $1.count }
            var merged = Data()
            merged.reserveCapacity(totalSize)
            for chunk in bufferedChunks {
                merged.append(chunk)
            }
            bufferedChunks.removeAll(keepingCapacity: true)
            return merged
        }
    }
}
