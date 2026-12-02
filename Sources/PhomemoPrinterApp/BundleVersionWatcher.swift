import Foundation
import PhomemoCore

/// Notices when the app bundle on disk was replaced by another version (e.g. `brew upgrade`),
/// so the running service can exit and launchd (KeepAlive) starts the new binary.
struct BundleVersionWatcher {
    private let infoPlist: URL?
    private let runningVersion: String
    private let interval: TimeInterval
    private var lastCheck = Date()

    init(runningVersion: String = PhomemoVersion.current, interval: TimeInterval = 30) {
        let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let contents = executable?.deletingLastPathComponent().deletingLastPathComponent()
        self.infoPlist = contents?.lastPathComponent == "Contents" ? contents?.appending(path: "Info.plist") : nil
        self.runningVersion = runningVersion
        self.interval = interval
    }

    /// The version now on disk, when it differs from the running one. Checked at most every `interval`.
    mutating func replacementVersion(now: Date = Date()) -> String? {
        guard let infoPlist, now.timeIntervalSince(lastCheck) >= interval else { return nil }
        lastCheck = now
        // Read the file directly: Bundle caches its info dictionary for the life of the process.
        guard
            let info = NSDictionary(contentsOf: infoPlist),
            let onDisk = info[PhomemoVersion.infoPlistKey] as? String,
            onDisk != runningVersion
        else {
            return nil
        }
        return onDisk
    }
}
