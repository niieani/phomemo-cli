import Darwin
import Foundation
import PhomemoCore

/// Client mode: sends one request to the print service and waits for its answer,
/// never longer than the deadline. It never touches Bluetooth.
public struct ServiceClient: Sendable {
    public let endpoint: ServiceEndpoint
    /// Maximum seconds to wait for the whole exchange.
    public let timeout: TimeInterval
    /// Response size limit (receipts and printer lists are small).
    private let responseLimit = 1 << 20

    public init(endpoint: ServiceEndpoint = .userDefault, timeout: TimeInterval) {
        self.endpoint = endpoint
        self.timeout = timeout
    }

    public func print(_ content: LabelContent, settings: PrintSettings, to selector: PrinterSelector) throws(PrintFailure) -> PrintReceipt {
        switch try send(.print(content: content, settings: settings, selector: selector)) {
        case let .printed(receipt): return receipt
        case let other: throw unexpected(other)
        }
    }

    public func pairedPrinters(matching selector: PrinterSelector) throws(PrintFailure) -> [PrinterDescriptor] {
        switch try send(.listPrinters(selector: selector)) {
        case let .printers(printers): return printers
        case let other: throw unexpected(other)
        }
    }

    public func status() throws(PrintFailure) -> ServiceStatus {
        switch try send(.status) {
        case let .status(status): return status
        case let other: throw unexpected(other)
        }
    }

    func send(_ command: ServiceRequest.Command) throws(PrintFailure) -> ServiceResponse {
        let deadline = Date().addingTimeInterval(timeout)
        let socket: UnixSocket
        do {
            socket = try UnixSocket.connect(to: endpoint.socketPath)
        } catch {
            throw unavailable(error)
        }

        // Leave the service a margin to report its own deadline error before ours fires.
        let request = ServiceRequest(command: command, deadline: max(1, timeout - 2))
        let line: Data
        do {
            try socket.writeAll(try WireCoding.encode(request), deadline: deadline)
            socket.shutdownWrite()
            line = try socket.readLine(limit: responseLimit, deadline: deadline)
        } catch UnixSocket.SocketError.timedOut {
            throw PrintFailure(
                .deadlineExceeded,
                "The print service did not answer within \(Int(timeout))s. If this was the first print, macOS may be showing a Bluetooth permission prompt for Phomemo Printer; answer it and try again."
            )
        } catch {
            throw PrintFailure(.protocolError, "Talking to the print service at \(endpoint.socketPath) failed: \(error)")
        }

        let response: ServiceResponse
        do {
            response = try WireCoding.decode(ServiceResponse.self, from: line)
        } catch {
            throw PrintFailure(.protocolError, "The print service sent an invalid response: \(error)")
        }
        if case let .failed(failure) = response {
            throw failure
        }
        return response
    }

    private func unavailable(_ error: UnixSocket.SocketError) -> PrintFailure {
        let fix = "Start it by opening Phomemo Printer.app once (`open -a \"Phomemo Printer\"`), which registers its login item, and check it is enabled in System Settings → General → Login Items. Or print without the service using --direct."
        switch error.errnoCode {
        case ENOENT?:
            return PrintFailure(.serviceUnavailable, "The Phomemo Printer service is not running (no socket at \(endpoint.socketPath)). \(fix)")
        case ECONNREFUSED?:
            return PrintFailure(.serviceUnavailable, "The Phomemo Printer service is not running (nothing listens on \(endpoint.socketPath)). \(fix)")
        default:
            return PrintFailure(.serviceUnavailable, "Could not connect to the Phomemo Printer service at \(endpoint.socketPath): \(error). \(fix)")
        }
    }

    private func unexpected(_ response: ServiceResponse) -> PrintFailure {
        PrintFailure(.protocolError, "The print service answered with an unexpected response: \(response)")
    }
}
