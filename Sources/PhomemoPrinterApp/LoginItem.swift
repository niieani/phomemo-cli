import AppKit
import Darwin
import Foundation
import ServiceManagement

/// Registers the LaunchAgent bundled at
/// `Contents/Library/LaunchAgents/dev.niieani.phomemo-printer.service.plist`
/// through `SMAppService`, so it appears under System Settings → General → Login Items.
@MainActor
enum LoginItem {
    static var agent: SMAppService {
        SMAppService.agent(plistName: "\(AppIdentity.serviceLabel).plist")
    }

    static func registerAndReport() -> Int32 {
        let outcome = register()
        report(outcome)
        return outcome.exitCode
    }

    static func unregisterAndReport() -> Int32 {
        do {
            try agent.unregister()
            report(Outcome(message: "The \(AppIdentity.displayName) service was removed from Login Items.", exitCode: EXIT_SUCCESS))
            return EXIT_SUCCESS
        } catch {
            let outcome = Outcome(message: "Could not remove the login item: \(error.localizedDescription)", exitCode: EXIT_FAILURE)
            report(outcome)
            return outcome.exitCode
        }
    }

    private struct Outcome {
        let message: String
        let exitCode: Int32
    }

    private static func register() -> Outcome {
        let agent = agent
        do {
            if agent.status != .enabled {
                try agent.register()
            }
        } catch {
            if agent.status != .requiresApproval {
                return Outcome(message: "Could not register the \(AppIdentity.displayName) service: \(error.localizedDescription)", exitCode: EXIT_FAILURE)
            }
        }

        switch agent.status {
        case .enabled:
            // Restart so an upgraded app bundle serves with its new binary.
            let restarted = restartAgent()
            return Outcome(
                message: "The \(AppIdentity.displayName) service is enabled\(restarted ? " and running" : "") (System Settings → General → Login Items). Print with `phomemo-printer print`.",
                exitCode: EXIT_SUCCESS
            )
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            return Outcome(
                message: "Allow \(AppIdentity.displayName) in System Settings → General → Login Items (opened for you), then open the app again.",
                exitCode: EXIT_FAILURE
            )
        case .notRegistered, .notFound:
            return Outcome(message: "macOS did not register the \(AppIdentity.displayName) service (status: \(agent.status.rawValue)). Move the app to /Applications and open it again.", exitCode: EXIT_FAILURE)
        @unknown default:
            return Outcome(message: "Unknown login item status \(agent.status.rawValue).", exitCode: EXIT_FAILURE)
        }
    }

    /// `launchctl kickstart -k` restarts the agent if it is running, or starts it.
    private static func restartAgent() -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = ["kickstart", "-k", "gui/\(getuid())/\(AppIdentity.serviceLabel)"]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Terminal launches get text; Finder launches get an alert, since the app has no window.
    private static func report(_ outcome: Outcome) {
        AppIdentity.logger.notice("\(outcome.message, privacy: .public)")
        if isatty(STDOUT_FILENO) != 0 {
            print(outcome.message)
            return
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.activate()
        let alert = NSAlert()
        alert.messageText = AppIdentity.displayName
        alert.informativeText = outcome.message
        alert.alertStyle = outcome.exitCode == EXIT_SUCCESS ? .informational : .warning
        alert.runModal()
    }
}
