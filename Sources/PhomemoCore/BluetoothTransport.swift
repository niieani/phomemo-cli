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
        case openChannelFailed(IOReturn)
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

                return BluetoothPrinterDescriptor(
                    name: name,
                    address: normalisedAddress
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

        var channelPointer: IOBluetoothRFCOMMChannel?
        let status = device.openRFCOMMChannelSync(
            &channelPointer,
            withChannelID: descriptor.channelID,
            delegate: nil
        )

        guard status == kIOReturnSuccess, let channel = channelPointer else {
            throw TransportError.openChannelFailed(status)
        }

        return RFCOMMConnection(channel: channel)
    }

    private static func isLikelyPhomemoPrinter(name: String) -> Bool {
        let target = name.lowercased()
        let prefixes = ["phomemo", "m02", "m03", "m04", "d30", "d35"]
        return prefixes.contains(where: { target.hasPrefix($0) })
    }
}

public final class RFCOMMConnection {
    private let channel: IOBluetoothRFCOMMChannel
    private var closed = false

    init(channel: IOBluetoothRFCOMMChannel) {
        self.channel = channel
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
