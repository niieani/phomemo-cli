import ArgumentParser
import Foundation
import PhomemoCore
import PhomemoService

/// Prints results and failures, and maps failures to exit codes.
struct Reporter: Sendable {
    let json: Bool

    func log(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    func report(_ response: ServiceResponse, human: () -> String) throws {
        if json {
            FileHandle.standardOutput.write(try response.jsonLine())
        } else {
            print(human())
        }
    }

    /// Writes the failure and returns the exit code to end the process with.
    func fail(_ failure: PrintFailure) -> ExitCode {
        if json {
            if let line = try? ServiceResponse.failed(failure).jsonLine() {
                FileHandle.standardOutput.write(line)
            }
        }
        log("error [\(failure.code.rawValue)]: \(failure.message)")
        return Self.exitCode(for: failure.code)
    }

    /// sysexits(3) codes so scripts can tell usage, availability and transient errors apart.
    static func exitCode(for code: PrintFailure.Code) -> ExitCode {
        switch code {
        case .invalidRequest: return ExitCode(EX_USAGE)
        case .serviceUnavailable: return ExitCode(EX_UNAVAILABLE)
        case .deadlineExceeded, .bluetoothUnresponsive: return ExitCode(EX_TEMPFAIL)
        case .bluetoothPermissionDenied: return ExitCode(EX_NOPERM)
        case .protocolError: return ExitCode(EX_PROTOCOL)
        case .internalError: return ExitCode(EX_SOFTWARE)
        case .printerNotFound, .printerAmbiguous, .connectionFailed, .transferFailed, .paperOut, .coverOpen, .overheated:
            return ExitCode.failure
        }
    }
}

extension PrintReceipt {
    var summary: String {
        var parts = ["Printed on \(printer.name) [\(printer.address)]: \(bytesSent) bytes, \(pixelHeight) rows in \(String(format: "%.1f", duration))s"]
        parts.append(completionConfirmed ? "printer confirmed completion" : "no completion message from the printer")
        if let batteryPercent {
            parts.append("battery \(batteryPercent)%")
        }
        if !statusBytesHex.isEmpty {
            parts.append("status bytes: \(statusBytesHex)")
        }
        return parts.joined(separator: "; ")
    }
}
