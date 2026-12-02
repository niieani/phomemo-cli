import Foundation

public enum PhomemoVersion {
    /// Info.plist key holding the full release version, including prerelease suffixes
    /// (`CFBundleShortVersionString` only allows numeric `X.Y.Z`).
    public static let infoPlistKey = "PhomemoReleaseVersion"

    /// The release version of the enclosing `Phomemo Printer.app`, or a dev marker for
    /// SwiftPM builds that run outside the bundle.
    public static var current: String {
        enclosingAppBundle?.object(forInfoDictionaryKey: infoPlistKey) as? String ?? "0.0.0-dev (unbundled build)"
    }

    /// The `.app` whose `Contents/MacOS` holds this executable. Symlinks are resolved first:
    /// Homebrew puts the CLI on the PATH as a symlink, and `Bundle.main` does not follow it.
    private static var enclosingAppBundle: Bundle? {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        let macOS = executable.deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents", app.pathExtension == "app" else {
            return nil
        }
        return Bundle(url: app)
    }
}
