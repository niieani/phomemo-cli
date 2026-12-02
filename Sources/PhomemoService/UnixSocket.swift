import Darwin
import Foundation

/// Minimal POSIX Unix-domain stream socket with deadline-bounded IO.
///
/// Connected and accepted descriptors are nonblocking: `poll` only says that *some* buffer space
/// or data is available, so a blocking `write` of a large payload could outlive its deadline.
final class UnixSocket: @unchecked Sendable {
    enum SocketError: Error, CustomStringConvertible {
        case system(operation: String, errno: Int32)
        case pathTooLong(String)
        case timedOut
        case messageTooLarge(limit: Int)
        case closedBeforeMessageEnd

        var description: String {
            switch self {
            case let .system(operation, code):
                return "\(operation) failed: \(String(cString: strerror(code))) (errno \(code))"
            case let .pathTooLong(path):
                return "Socket path is too long for a Unix socket (max \(UnixSocket.maxPathLength) bytes): \(path)"
            case .timedOut:
                return "timed out"
            case let .messageTooLarge(limit):
                return "message exceeds \(limit) bytes"
            case .closedBeforeMessageEnd:
                return "peer closed the connection before a complete message arrived"
            }
        }

        var errnoCode: Int32? {
            if case let .system(_, code) = self { return code }
            return nil
        }
    }

    static let maxPathLength = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1

    let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        Darwin.close(descriptor)
    }

    // MARK: - Setup

    static func connect(to path: String) throws(SocketError) -> UnixSocket {
        let socket = try makeSocket()
        var address = try makeAddress(path)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket.descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw .system(operation: "connect", errno: errno) }
        try socket.setNonblocking()
        return socket
    }

    /// Binds and listens with permissions that only let the current user connect.
    static func listen(at path: String, backlog: Int32 = 16) throws(SocketError) -> UnixSocket {
        let socket = try makeSocket()
        var address = try makeAddress(path)
        let previousMask = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(socket.descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        let bindErrno = errno
        umask(previousMask)
        guard bound == 0 else { throw .system(operation: "bind \(path)", errno: bindErrno) }
        guard chmod(path, 0o600) == 0 else { throw .system(operation: "chmod \(path)", errno: errno) }
        guard Darwin.listen(socket.descriptor, backlog) == 0 else { throw .system(operation: "listen", errno: errno) }
        return socket
    }

    /// Waits up to `timeout` for a connection; `nil` when none arrived.
    func accept(timeout: TimeInterval) throws(SocketError) -> UnixSocket? {
        do {
            try wait(for: Int16(POLLIN), until: Date().addingTimeInterval(timeout))
        } catch .timedOut {
            return nil
        }
        while true {
            let client = Darwin.accept(descriptor, nil, nil)
            if client >= 0 {
                let socket = UnixSocket(descriptor: client)
                socket.disableSigpipe()
                try socket.setNonblocking()
                return socket
            }
            switch errno {
            case EINTR: continue
            case EAGAIN, ECONNABORTED: return nil // the peer gave up between poll and accept
            default: throw .system(operation: "accept", errno: errno)
            }
        }
    }

    /// User ID of the connected peer.
    func peerUserID() throws(SocketError) -> uid_t {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(descriptor, &uid, &gid) == 0 else { throw .system(operation: "getpeereid", errno: errno) }
        return uid
    }

    func shutdownWrite() {
        Darwin.shutdown(descriptor, SHUT_WR)
    }

    // MARK: - IO

    /// Writes everything or throws; partial writes and `EAGAIN` go back to `poll` until `deadline`.
    func writeAll(_ data: Data, deadline: Date) throws(SocketError) {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            try wait(for: Int16(POLLOUT), until: deadline)
            let written = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if written < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw .system(operation: "write", errno: errno)
            }
            offset += written
        }
    }

    /// Reads up to and excluding the first newline.
    func readLine(limit: Int, deadline: Date) throws(SocketError) -> Data {
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            try wait(for: Int16(POLLIN), until: deadline)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw .system(operation: "read", errno: errno)
            }
            if count == 0 {
                throw .closedBeforeMessageEnd
            }
            if let newline = chunk[0..<count].firstIndex(of: 0x0A) {
                received.append(contentsOf: chunk[0..<newline])
                return received
            }
            received.append(contentsOf: chunk[0..<count])
            guard received.count <= limit else { throw .messageTooLarge(limit: limit) }
        }
    }

    private func wait(for events: Int16, until deadline: Date) throws(SocketError) {
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw .timedOut }
            var pollDescriptor = pollfd(fd: descriptor, events: events, revents: 0)
            let result = poll(&pollDescriptor, 1, Int32(min(remaining * 1000, Double(Int32.max)).rounded(.up)))
            if result > 0 { return }
            if result == 0 { throw .timedOut }
            if errno != EINTR { throw .system(operation: "poll", errno: errno) }
        }
    }

    // MARK: - Helpers

    private static func makeSocket() throws(SocketError) -> UnixSocket {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .system(operation: "socket", errno: errno) }
        let socket = UnixSocket(descriptor: descriptor)
        socket.disableSigpipe()
        return socket
    }

    private func setNonblocking() throws(SocketError) {
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw .system(operation: "fcntl(O_NONBLOCK)", errno: errno)
        }
    }

    private func disableSigpipe() {
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func makeAddress(_ path: String) throws(SocketError) -> sockaddr_un {
        let pathBytes = Array(path.utf8)
        guard pathBytes.count <= maxPathLength else { throw .pathTooLong(path) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
        }
        return address
    }
}
