import Foundation
import IOBluetooth
import PhomemoCore

/// An open RFCOMM channel to a printer. Single-thread use only.
final class RFCOMMConnection {
    struct WriteError: Error {
        let status: IOReturn
        let bytesWritten: Int
    }

    private let channel: IOBluetoothRFCOMMChannel
    private let delegate: RFCOMMChannelDelegateProxy
    /// Held from open to close: once the printer has closed the channel, the channel no
    /// longer reports its device, and the baseband link under it would stay open.
    private let device: IOBluetoothDevice
    private var closedLocally = false

    init(channel: IOBluetoothRFCOMMChannel, delegate: RFCOMMChannelDelegateProxy, device: IOBluetoothDevice) {
        self.channel = channel
        self.delegate = delegate
        self.device = device
    }

    deinit {
        close()
    }

    var isOpen: Bool {
        !closedLocally && !delegate.remoteClosed && channel.isOpen()
    }

    /// Writes all bytes in MTU-sized chunks.
    func send(_ data: Data) throws(WriteError) {
        guard isOpen else {
            throw WriteError(status: kIOReturnNotOpen, bytesWritten: 0)
        }
        let mtu = Int(max(1, channel.getMTU()))
        var bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let chunkSize = min(bytes.count - offset, mtu)
            let status = bytes.withUnsafeMutableBytes { buffer in
                channel.writeSync(buffer.baseAddress!.advanced(by: offset), length: UInt16(chunkSize))
            }
            guard status == kIOReturnSuccess else {
                throw WriteError(status: status, bytesWritten: offset)
            }
            offset += chunkSize
        }
    }

    /// Bytes received since the last call.
    func takeReceived() -> [UInt8] {
        delegate.takeBuffered()
    }

    /// Pumps the current run loop, feeding received bytes into `monitor`, until `isDone(monitor)`,
    /// the channel closes, or `deadline` passes.
    func collectStatus(
        into monitor: inout PrintStatusMonitor,
        until deadline: Date,
        isDone: (PrintStatusMonitor) -> Bool
    ) {
        while true {
            monitor.consume(takeReceived())
            if isDone(monitor) || !isOpen || Date() >= deadline {
                return
            }
            RunLoop.current.run(mode: .default, before: min(deadline, Date(timeIntervalSinceNow: 0.05)))
        }
    }

    /// Closes the channel and the baseband link under it. A link left open keeps the printer
    /// bound to this process, and other processes then fail to open a channel (IOReturn 0xE00002BC).
    func close() {
        guard !closedLocally else { return }
        closedLocally = true
        _ = channel.close()
        _ = device.closeConnection()
    }
}

final class RFCOMMChannelDelegateProxy: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private(set) var remoteClosed = false
    private let lock = NSLock()
    private var buffered: [UInt8] = []

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        remoteClosed = true
    }

    func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: Int
    ) {
        guard let dataPointer, dataLength > 0 else { return }
        let chunk = UnsafeRawBufferPointer(start: dataPointer, count: dataLength)
        lock.withLock { buffered.append(contentsOf: chunk) }
    }

    func takeBuffered() -> [UInt8] {
        lock.withLock {
            defer { buffered.removeAll(keepingCapacity: true) }
            return buffered
        }
    }
}
