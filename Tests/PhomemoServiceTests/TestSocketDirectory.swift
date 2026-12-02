import Foundation

/// A throwaway directory for test sockets under the repository's gitignored `tmp/`.
///
/// Socket paths must fit `sun_path` (104 bytes on macOS), so names stay short:
/// `<repo>/tmp/s<6 hex>/s` (about 90 bytes for a typical worktree path). A checkout
/// whose path is too long fails with `pathTooLong`; see AGENTS.md.
struct TestSocketDirectory {
    let url: URL

    init() throws {
        let repository = URL(filePath: #filePath)
            .deletingLastPathComponent() // PhomemoServiceTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent()
        url = repository.appending(path: "tmp/s\(UUID().uuidString.prefix(6).lowercased())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func socketPath(_ name: String = "s") -> String {
        url.appending(path: name).path(percentEncoded: false)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
