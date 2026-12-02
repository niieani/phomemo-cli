import Foundation

/// Where the print service listens.
public struct ServiceEndpoint: Equatable, Sendable {
    public let socketPath: String

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    /// `~/Library/Application Support/Phomemo Printer/service.sock` for the current user.
    /// The directory is created with mode 0700 by the service.
    public static var userDefault: ServiceEndpoint {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let path = home
            .appending(path: "Library/Application Support/Phomemo Printer", directoryHint: .isDirectory)
            .appending(path: "service.sock")
            .path(percentEncoded: false)
        return ServiceEndpoint(socketPath: path)
    }

    var directory: String {
        (socketPath as NSString).deletingLastPathComponent
    }
}
