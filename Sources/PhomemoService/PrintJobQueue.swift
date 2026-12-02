import Foundation
import PhomemoCore

/// Runs print jobs one at a time on a single thread that owns the `LabelPrinter`.
///
/// Socket handlers call `submit` from any thread and block until the job finishes or
/// their deadline passes. The worker thread calls `run`, which never returns until
/// `stop()`; Bluetooth needs that thread's run loop, which `run` keeps pumping while idle.
public final class PrintJobQueue: @unchecked Sendable {
    public typealias Work = @Sendable (any LabelPrinter) -> ServiceResponse

    private final class Job: @unchecked Sendable {
        let work: Work
        let finished = DispatchSemaphore(value: 0)
        var response: ServiceResponse?
        init(work: @escaping Work) { self.work = work }
    }

    private let lock = NSLock()
    private var pending: [Job] = []
    private var running: Job?
    private var stopped = false
    private let idleInterval: TimeInterval
    /// Explains a job that outlived its deadline, e.g. a pending Bluetooth permission prompt.
    private let stallExplanation: @Sendable () -> String

    public init(idleInterval: TimeInterval = 0.2, stallExplanation: @escaping @Sendable () -> String = { "" }) {
        self.idleInterval = idleInterval
        self.stallExplanation = stallExplanation
    }

    /// Jobs waiting plus the one running.
    public var depth: Int {
        lock.withLock { pending.count + (running == nil ? 0 : 1) }
    }

    public func submit(deadline: Date, _ work: @escaping Work) -> ServiceResponse {
        let job = Job(work: work)
        let ahead: Int = lock.withLock {
            pending.append(job)
            return pending.count - 1 + (running == nil ? 0 : 1)
        }

        let timeout = DispatchTime.now() + max(0, deadline.timeIntervalSinceNow)
        if job.finished.wait(timeout: timeout) == .success {
            return lock.withLock { job.response } ?? .failed(PrintFailure(.internalError, "Job finished without a response."))
        }

        let stillQueued: Bool = lock.withLock {
            guard let index = pending.firstIndex(where: { $0 === job }) else { return false }
            pending.remove(at: index)
            return true
        }
        if stillQueued {
            return .failed(PrintFailure(
                .deadlineExceeded,
                "The job did not start before its deadline: \(ahead) earlier job(s) were still running. \(stallExplanation())"
                    .trimmingCharacters(in: .whitespaces)
            ))
        }
        return .failed(PrintFailure(
            .bluetoothUnresponsive,
            "The printer did not finish before the deadline; the service is still waiting on Bluetooth. \(stallExplanation())"
                .trimmingCharacters(in: .whitespaces)
        ))
    }

    /// Processes jobs on the calling thread until `stop()`. `idle` runs between jobs.
    public func run(printer: any LabelPrinter, idle: () -> Void = {}) {
        // A port keeps the run loop from returning immediately when nothing else is scheduled.
        RunLoop.current.add(NSMachPort(), forMode: .default)
        while true {
            let next: Job? = lock.withLock {
                if stopped { return nil }
                guard !pending.isEmpty else { return nil }
                running = pending.removeFirst()
                return running
            }
            if lock.withLock({ stopped }) {
                return
            }
            guard let job = next else {
                idle()
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: idleInterval))
                continue
            }
            let response = job.work(printer)
            lock.withLock {
                job.response = response
                running = nil
            }
            job.finished.signal()
        }
    }

    public func stop() {
        lock.withLock { stopped = true }
    }
}
