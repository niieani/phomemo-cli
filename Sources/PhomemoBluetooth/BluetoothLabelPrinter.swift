import Foundation
import IOBluetooth
import PhomemoCore

/// `LabelPrinter` over Bluetooth RFCOMM.
///
/// Adds the behaviour the raw transport lacks: retries for the timeout an idle printer
/// returns on the first connection attempt, an optional warm connection reused across
/// jobs, and decoding of the printer's status stream into errors.
///
/// There is no status preflight: the M02 (firmware 1.0.6) does not answer the `1F 11 NN`
/// queries, and the job's own status stream reports paper, cover and heat faults.
///
/// Single-thread use only, from a thread whose run loop the calls may pump.
public final class BluetoothLabelPrinter: LabelPrinter {
    public struct Configuration: Sendable {
        /// Who macOS asks for Bluetooth permission, used in error messages.
        public var permissionSubject: String
        /// Keep the channel open this long after a job for the next one; `nil` closes it after each job.
        public var keepWarmFor: TimeInterval?
        public var connectAttempts: Int
        public var retryDelay: TimeInterval
        public var log: @Sendable (String) -> Void

        public init(
            permissionSubject: String,
            keepWarmFor: TimeInterval? = nil,
            connectAttempts: Int = 3,
            retryDelay: TimeInterval = 1.5,
            log: @escaping @Sendable (String) -> Void = { _ in }
        ) {
            self.permissionSubject = permissionSubject
            self.keepWarmFor = keepWarmFor
            self.connectAttempts = connectAttempts
            self.retryDelay = retryDelay
            self.log = log
        }
    }

    private struct WarmConnection {
        let printer: PrinterDescriptor
        let connection: RFCOMMConnection
        var lastUsed: Date
    }

    private let configuration: Configuration
    private let transport = BluetoothTransport()
    private var warm: WarmConnection?

    public init(configuration: Configuration) {
        self.configuration = configuration
    }

    deinit {
        warm?.connection.close()
    }

    public func pairedPrinters() throws(PrintFailure) -> [PrinterDescriptor] {
        try BluetoothAuthorization.requireNotDenied(subject: configuration.permissionSubject)
        return transport.pairedDevices()
    }

    public func print(_ payload: LabelImageEncoder.Payload, to selector: PrinterSelector) throws(PrintFailure) -> PrintReceipt {
        let start = Date()
        let printer = try selector.resolve(among: try pairedPrinters())
        let timing = PrintTiming(for: payload)

        let connection = try transmit(payload, to: printer)
        let sentAt = Date()
        var monitor = PrintStatusMonitor()
        configuration.log("Sent \(payload.data.count) bytes; waiting up to \(format(timing.completionTimeout)) for the printer to finish.")
        connection.collectStatus(into: &monitor, until: sentAt.addingTimeInterval(timing.completionTimeout)) { monitor in
            monitor.isComplete || monitor.fault != nil
        }
        if let fault = monitor.fault {
            dropConnection()
            connection.close()
            throw fault
        }
        // Closing the channel too early aborts the job, even after the printer answered.
        connection.collectStatus(into: &monitor, until: sentAt.addingTimeInterval(timing.minimumHold)) { _ in false }
        if let fault = monitor.fault {
            dropConnection()
            connection.close()
            throw fault
        }

        finishJob(on: connection, printer: printer)
        return PrintReceipt(
            printer: printer,
            bytesSent: payload.data.count,
            pixelHeight: payload.pixelHeight,
            completionConfirmed: monitor.isComplete,
            statusEvents: monitor.events,
            statusBytesHex: monitor.rawBytes.map { String(format: "%02X", $0) }.joined(separator: " "),
            batteryPercent: monitor.batteryPercent,
            duration: Date().timeIntervalSince(start)
        )
    }

    /// Closes the warm connection once it has been idle longer than `keepWarmFor`.
    public func closeIdleConnection(now: Date = Date()) {
        guard let warm, let keepWarmFor = configuration.keepWarmFor else { return }
        if !warm.connection.isOpen || now.timeIntervalSince(warm.lastUsed) >= keepWarmFor {
            configuration.log("Closing idle connection to \(warm.printer.name).")
            dropConnection()
        }
    }

    // MARK: - Connection management

    private func connection(to printer: PrinterDescriptor) throws(PrintFailure) -> (connection: RFCOMMConnection, reused: Bool) {
        if let warm, warm.printer == printer, warm.connection.isOpen {
            return (warm.connection, true)
        }
        dropConnection()
        return (try openWithRetry(to: printer), false)
    }

    private func openWithRetry(to printer: PrinterDescriptor) throws(PrintFailure) -> RFCOMMConnection {
        var attempt = 1
        while true {
            do {
                return try transport.openConnection(to: printer)
            } catch {
                guard attempt < configuration.connectAttempts else { throw error }
                configuration.log("Connection attempt \(attempt) failed: \(error.message) Retrying.")
                attempt += 1
                RunLoop.current.run(until: Date().addingTimeInterval(configuration.retryDelay))
            }
        }
    }

    private func finishJob(on connection: RFCOMMConnection, printer: PrinterDescriptor) {
        if configuration.keepWarmFor != nil, connection.isOpen {
            warm = WarmConnection(printer: printer, connection: connection, lastUsed: Date())
        } else {
            connection.close()
            warm = nil
        }
    }

    private func dropConnection() {
        warm?.connection.close()
        warm = nil
    }

    /// Gets a connection and writes the payload.
    ///
    /// A warm channel can die while idle and still look open. Its first write then fails before any
    /// byte reaches the printer, so one reconnect is safe. A failure after bytes went out is never
    /// retried, so a label cannot print twice.
    private func transmit(_ payload: LabelImageEncoder.Payload, to printer: PrinterDescriptor) throws(PrintFailure) -> RFCOMMConnection {
        let acquired = try connection(to: printer)
        var connection = acquired.connection
        var failure = write(payload, over: connection)
        if let error = failure, acquired.reused, error.bytesWritten == 0 {
            dropConnection()
            connection.close()
            configuration.log("Warm connection was stale (IOReturn \(describe(error.status))); reconnecting.")
            connection = try openWithRetry(to: printer)
            failure = write(payload, over: connection)
        }
        if let error = failure {
            dropConnection()
            connection.close()
            throw PrintFailure(
                .transferFailed,
                "Writing to \(printer.name) failed after \(error.bytesWritten) of \(payload.data.count) bytes (IOReturn \(describe(error.status)))."
            )
        }
        return connection
    }

    private func write(_ payload: LabelImageEncoder.Payload, over connection: RFCOMMConnection) -> RFCOMMConnection.WriteError? {
        _ = connection.takeReceived() // discard leftovers, e.g. a late completion from the previous job
        do throws(RFCOMMConnection.WriteError) {
            try connection.send(payload.data)
            return nil
        } catch {
            return error
        }
    }
}

private func format(_ interval: TimeInterval) -> String {
    String(format: "%.1fs", interval)
}
