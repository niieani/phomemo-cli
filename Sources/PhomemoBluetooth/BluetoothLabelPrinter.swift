import Foundation
import IOBluetooth
import PhomemoCore

/// `LabelPrinter` over Bluetooth RFCOMM.
///
/// Adds the behaviour the raw transport lacks: retries for the timeout an idle printer
/// returns on the first connection attempt, an optional warm connection reused across
/// jobs, a status preflight, and decoding of the printer's status stream into errors.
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
        /// How long to wait for answers to the paper/cover/temperature queries before printing.
        public var preflightTimeout: TimeInterval
        public var log: @Sendable (String) -> Void

        public init(
            permissionSubject: String,
            keepWarmFor: TimeInterval? = nil,
            connectAttempts: Int = 3,
            retryDelay: TimeInterval = 1.5,
            preflightTimeout: TimeInterval = 1.0,
            log: @escaping @Sendable (String) -> Void = { _ in }
        ) {
            self.permissionSubject = permissionSubject
            self.keepWarmFor = keepWarmFor
            self.connectAttempts = connectAttempts
            self.retryDelay = retryDelay
            self.preflightTimeout = preflightTimeout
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

        var (connection, reused) = try connection(to: printer)
        var monitor = PrintStatusMonitor()
        _ = connection.takeReceived() // discard leftovers, e.g. a late completion from the previous job

        do {
            try preflight(connection, monitor: &monitor)
            do {
                try connection.send(payload.data)
            } catch let error where reused && error.bytesWritten == 0 {
                // The warm channel died while idle; nothing reached the printer, so start over once.
                configuration.log("Warm connection was stale (IOReturn \(describe(error.status))); reconnecting.")
                dropConnection()
                connection = try openWithRetry(to: printer)
                reused = false
                try connection.send(payload.data)
            }
        } catch let error as RFCOMMConnection.WriteError {
            dropConnection()
            throw PrintFailure(
                .transferFailed,
                "Writing to \(printer.name) failed after \(error.bytesWritten) of \(payload.data.count) bytes (IOReturn \(describe(error.status)))."
            )
        } catch let failure as PrintFailure {
            dropConnection()
            throw failure
        } catch {
            dropConnection()
            throw PrintFailure.wrapping(error)
        }

        let sentAt = Date()
        configuration.log("Sent \(payload.data.count) bytes; waiting up to \(format(timing.completionTimeout)) for the printer to finish.")
        connection.pump(until: sentAt.addingTimeInterval(timing.completionTimeout)) {
            monitor.consume(connection.takeReceived())
            return monitor.isComplete || monitor.fault != nil || !connection.isOpen
        }
        if let fault = monitor.fault {
            dropConnection()
            throw fault
        }
        // Closing the channel too early aborts the job, even after the printer answered.
        connection.pump(until: sentAt.addingTimeInterval(timing.minimumHold)) {
            monitor.consume(connection.takeReceived())
            return !connection.isOpen
        }
        if let fault = monitor.fault {
            dropConnection()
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

    private func connection(to printer: PrinterDescriptor) throws(PrintFailure) -> (RFCOMMConnection, reused: Bool) {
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

    /// Asks for paper, cover and temperature state; fails before printing on a known fault.
    /// Printers that do not answer are not an error: the job's own status stream still reports faults.
    private func preflight(_ connection: RFCOMMConnection, monitor: inout PrintStatusMonitor) throws {
        let queries = PrinterStatusQuery.preflight.flatMap(\.command)
        try connection.send(Data(queries))
        var local = PrintStatusMonitor()
        connection.pump(until: Date().addingTimeInterval(configuration.preflightTimeout)) {
            local.consume(connection.takeReceived())
            return local.fault != nil || Self.answeredAllPreflightQueries(local.events)
        }
        monitor.consume(local.rawBytes)
        if let fault = monitor.fault {
            throw fault
        }
    }

    private static func answeredAllPreflightQueries(_ events: [PrinterStatusEvent]) -> Bool {
        var paper = false, cover = false, head = false
        for event in events {
            switch event {
            case .paper: paper = true
            case .cover: cover = true
            case .printHead: head = true
            default: break
            }
        }
        return paper && cover && head
    }
}

private func format(_ interval: TimeInterval) -> String {
    String(format: "%.1fs", interval)
}
