import Darwin
import Foundation
import PhomemoBluetooth
import PhomemoCore
import PhomemoService
import os

enum AppIdentity {
    static let bundleIdentifier = "dev.niieani.phomemo-printer"
    static let serviceLabel = "dev.niieani.phomemo-printer.service"
    static let displayName = "Phomemo Printer"
    static let logger = Logger(subsystem: bundleIdentifier, category: "service")
}

/// The print service: socket server on background threads, Bluetooth jobs on the main thread.
enum ServiceRunner {
    /// How long a connection stays open after a job so the next label prints without reconnecting.
    static let keepWarmFor: TimeInterval = 60

    static func run(socketPath: String?) -> Never {
        let log: @Sendable (String) -> Void = { AppIdentity.logger.info("\($0, privacy: .public)") }
        let endpoint = socketPath.map(ServiceEndpoint.init(socketPath:)) ?? .userDefault

        let queue = PrintJobQueue(stallExplanation: {
            BluetoothAuthorization.current == .notDetermined
                ? "macOS is asking whether \(AppIdentity.displayName) may use Bluetooth; answer the prompt on this Mac's display."
                : ""
        })
        let service = PrintService(queue: queue) {
            ServiceStatus(
                version: PhomemoVersion.current,
                bluetoothAuthorization: BluetoothAuthorization.current.rawValue,
                pendingJobs: queue.depth,
                socketPath: endpoint.socketPath
            )
        }
        let server = ServiceServer(endpoint: endpoint, log: log, handler: service.handler)
        do {
            try server.start()
        } catch {
            AppIdentity.logger.error("Service failed to start: \(error.message, privacy: .public)")
            FileHandle.standardError.write(Data("error: \(error.message)\n".utf8))
            exit(EXIT_FAILURE)
        }

        let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        signal(SIGTERM, SIG_IGN)
        terminate.setEventHandler {
            log("SIGTERM received; shutting down.")
            server.stop()
            exit(EXIT_SUCCESS)
        }
        terminate.resume()

        log("\(AppIdentity.displayName) \(PhomemoVersion.current) serving; Bluetooth permission: \(BluetoothAuthorization.current.rawValue)")
        let printer = BluetoothLabelPrinter(
            configuration: .init(permissionSubject: AppIdentity.displayName, keepWarmFor: keepWarmFor, log: log)
        )
        var versionWatcher = BundleVersionWatcher()
        queue.run(printer: printer) {
            printer.closeIdleConnection()
            if let replacement = versionWatcher.replacementVersion() {
                log("App bundle now holds version \(replacement); exiting so launchd restarts the new binary.")
                queue.stop()
            }
        }
        server.stop()
        exit(EXIT_SUCCESS)
    }
}
