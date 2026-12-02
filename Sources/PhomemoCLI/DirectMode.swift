import ArgumentParser
import Darwin
import Foundation
import PhomemoBluetooth
import PhomemoCore

/// Direct mode: Bluetooth from this process, bounded by a hard deadline.
///
/// IOBluetooth calls block without any callback while macOS waits for an answer to a
/// Bluetooth permission prompt, so the deadline is enforced by a watchdog on another
/// thread that reports the failure and exits the process.
enum DirectMode {
    static let permissionSubject = "the app that launched phomemo-printer (Terminal, T3 Code, bun, …)"

    static func run<T>(
        timeout: TimeInterval,
        reporter: Reporter,
        _ operation: (BluetoothLabelPrinter) throws(PrintFailure) -> T
    ) throws(PrintFailure) -> T {
        try BluetoothAuthorization.requireNotDenied(subject: permissionSubject)

        let watchdog = DispatchSource.makeTimerSource(queue: .global())
        watchdog.schedule(deadline: .now() + timeout)
        watchdog.setEventHandler {
            let code = reporter.fail(stallFailure(after: timeout))
            Darwin.exit(code.rawValue)
        }
        watchdog.resume()
        defer { watchdog.cancel() }

        let printer = BluetoothLabelPrinter(
            configuration: .init(permissionSubject: permissionSubject, log: { reporter.log($0) })
        )
        return try operation(printer)
    }

    static func stallFailure(after timeout: TimeInterval) -> PrintFailure {
        if BluetoothAuthorization.current == .notDetermined {
            return PrintFailure(
                .bluetoothUnresponsive,
                "Bluetooth did not answer within \(Int(timeout))s because macOS is waiting for a Bluetooth permission answer for \(permissionSubject). Answer the prompt, or allow it in System Settings → Privacy & Security → Bluetooth, then try again. To avoid per-app prompts, print through the service (omit --direct)."
            )
        }
        return PrintFailure(
            .bluetoothUnresponsive,
            "Bluetooth did not finish within \(Int(timeout))s. Make sure the printer is on and in range, then try again."
        )
    }
}
