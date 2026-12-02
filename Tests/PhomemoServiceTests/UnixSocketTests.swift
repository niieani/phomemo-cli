import Foundation
import Testing

@testable import PhomemoService

@Suite("Unix socket")
struct UnixSocketTests {
    @Test("A write to a peer that stops reading ends at its deadline")
    func writeHonoursDeadline() throws {
        let directory = try TestSocketDirectory()
        defer { directory.remove() }
        let listener = try UnixSocket.listen(at: directory.socketPath())
        let client = try UnixSocket.connect(to: directory.socketPath())
        let peer = try #require(try listener.accept(timeout: 2)) // accepted, never read

        let finished = DispatchSemaphore(value: 0)
        let outcome = WriteOutcome()
        Thread {
            let start = Date()
            do throws(UnixSocket.SocketError) {
                try client.writeAll(Data(count: 16 * 1024 * 1024), deadline: start.addingTimeInterval(0.5))
                outcome.set(.completed)
            } catch {
                outcome.set(.failed(error, elapsed: Date().timeIntervalSince(start)))
            }
            finished.signal()
        }.start()

        let returned = finished.wait(timeout: .now() + 3) == .success
        withExtendedLifetime(peer) {} // keep the peer open (and unread) until here
        #expect(returned, "writeAll blocked past its deadline")
        guard returned, case let .failed(error, elapsed) = outcome.value else { return }
        guard case .timedOut = error else {
            Issue.record("expected timedOut, got \(error)")
            return
        }
        #expect(elapsed < 1.5)
    }
}

private final class WriteOutcome: @unchecked Sendable {
    enum Value {
        case pending, completed
        case failed(UnixSocket.SocketError, elapsed: TimeInterval)
    }

    private let lock = NSLock()
    private var stored = Value.pending
    var value: Value { lock.withLock { stored } }
    func set(_ value: Value) { lock.withLock { stored = value } }
}
