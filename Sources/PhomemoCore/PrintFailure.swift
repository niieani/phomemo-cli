import Foundation

/// The single error type that crosses module, process and socket boundaries.
///
/// Every failure the CLI, the service or the Bluetooth layer can report is mapped
/// to one `Code`, so callers (scripts, Julian Service) can branch on a stable
/// machine-readable value while humans read `message`.
public struct PrintFailure: Error, Codable, Equatable, Sendable, LocalizedError {
    public enum Code: String, Codable, Sendable, CaseIterable {
        /// The request itself is malformed (bad options, empty text, unreadable image).
        case invalidRequest = "invalid_request"
        /// No paired printer matched the selection.
        case printerNotFound = "printer_not_found"
        /// More than one paired printer matched the selection.
        case printerAmbiguous = "printer_ambiguous"
        /// macOS denied Bluetooth access to the process that owns the connection.
        case bluetoothPermissionDenied = "bluetooth_permission_denied"
        /// Bluetooth did not answer in time (often an unanswered permission prompt).
        case bluetoothUnresponsive = "bluetooth_unresponsive"
        /// The printer could not be reached or the RFCOMM channel failed to open.
        case connectionFailed = "connection_failed"
        /// Writing to an open channel failed.
        case transferFailed = "transfer_failed"
        case paperOut = "paper_out"
        case coverOpen = "cover_open"
        case overheated = "overheated"
        /// The print service socket does not exist or nobody listens on it.
        case serviceUnavailable = "service_unavailable"
        /// The service answered with something that is not a valid response.
        case protocolError = "protocol_error"
        /// The overall deadline for the request passed.
        case deadlineExceeded = "deadline_exceeded"
        case internalError = "internal_error"
    }

    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }
}

public extension PrintFailure {
    /// Wraps any error into a `PrintFailure`, keeping existing failures intact.
    static func wrapping(_ error: any Error, as code: Code = .internalError) -> PrintFailure {
        if let failure = error as? PrintFailure {
            return failure
        }
        return PrintFailure(code, error.localizedDescription)
    }
}
