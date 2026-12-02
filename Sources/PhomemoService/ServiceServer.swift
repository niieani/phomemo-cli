import Darwin
import Foundation
import PhomemoCore

/// Accepts client connections on the service socket and answers one request per connection.
public final class ServiceServer: @unchecked Sendable {
    public typealias Handler = @Sendable (ServiceRequest.Command, _ deadline: Date) -> ServiceResponse

    /// Images travel inline as base64, so requests can be a few megabytes.
    private static let requestLimit = 32 << 20
    private static let requestReadTimeout: TimeInterval = 15
    private static let responseWriteTimeout: TimeInterval = 5
    private static let maximumJobDeadline: TimeInterval = 600

    public let endpoint: ServiceEndpoint
    private let handler: Handler
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var listener: UnixSocket?

    public init(endpoint: ServiceEndpoint, log: @escaping @Sendable (String) -> Void = { _ in }, handler: @escaping Handler) {
        self.endpoint = endpoint
        self.log = log
        self.handler = handler
    }

    /// Binds the socket and starts accepting on a background thread.
    public func start() throws(PrintFailure) {
        try prepareDirectory()
        try removeStaleSocket()
        let socket: UnixSocket
        do {
            socket = try UnixSocket.listen(at: endpoint.socketPath)
        } catch {
            throw PrintFailure(.internalError, "Could not listen on \(endpoint.socketPath): \(error)")
        }
        lock.withLock { listener = socket }
        let thread = Thread { [self] in acceptLoop(socket) }
        thread.name = "phomemo.service.accept"
        thread.start()
        log("Listening on \(endpoint.socketPath)")
    }

    public func stop() {
        let socket = lock.withLock {
            defer { listener = nil }
            return listener
        }
        if socket != nil {
            unlink(endpoint.socketPath)
        }
    }

    private func acceptLoop(_ socket: UnixSocket) {
        while lock.withLock({ listener === socket }) {
            let client: UnixSocket
            do {
                guard let accepted = try socket.accept(timeout: 0.5) else { continue }
                client = accepted
            } catch {
                log("accept failed: \(error)")
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                serve(client)
            }
        }
    }

    private func serve(_ client: UnixSocket) {
        let response: ServiceResponse
        do {
            let uid = try client.peerUserID()
            guard uid == getuid() else {
                log("Rejected connection from uid \(uid)")
                return
            }
            let line = try client.readLine(limit: Self.requestLimit, deadline: Date().addingTimeInterval(Self.requestReadTimeout))
            response = respond(to: line)
        } catch {
            log("Dropped connection: \(error)")
            return
        }
        do {
            try client.writeAll(try WireCoding.encode(response), deadline: Date().addingTimeInterval(Self.responseWriteTimeout))
        } catch {
            log("Could not deliver response: \(error)")
        }
    }

    /// The version is checked before the command is decoded: another version's command
    /// may have different fields, and its client needs the upgrade hint, not a decode error.
    func respond(to line: Data) -> ServiceResponse {
        struct Envelope: Decodable { var protocolVersion: Int }
        let request: ServiceRequest
        do {
            let version = try WireCoding.decode(Envelope.self, from: line).protocolVersion
            guard version == serviceProtocolVersion else {
                return .failed(PrintFailure(
                    .protocolError,
                    "Protocol version mismatch: client speaks \(version), service speaks \(serviceProtocolVersion). Upgrade the CLI and the app together."
                ))
            }
            request = try WireCoding.decode(ServiceRequest.self, from: line)
        } catch {
            return .failed(PrintFailure(.invalidRequest, "Malformed request: \(error)"))
        }
        let seconds = min(max(1, request.deadline), Self.maximumJobDeadline)
        return handler(request.command, Date().addingTimeInterval(seconds))
    }

    private func prepareDirectory() throws(PrintFailure) {
        let directory = endpoint.directory
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } catch {
            throw PrintFailure(.internalError, "Could not create \(directory): \(error.localizedDescription)")
        }
        guard chmod(directory, 0o700) == 0 else {
            throw PrintFailure(.internalError, "Could not restrict \(directory) to the current user (errno \(errno)).")
        }
    }

    /// A socket file left by a crashed service is removed; a live one means another instance runs.
    private func removeStaleSocket() throws(PrintFailure) {
        guard FileManager.default.fileExists(atPath: endpoint.socketPath) else { return }
        if (try? UnixSocket.connect(to: endpoint.socketPath)) != nil {
            throw PrintFailure(.internalError, "Another Phomemo Printer service is already listening on \(endpoint.socketPath).")
        }
        unlink(endpoint.socketPath)
    }
}
