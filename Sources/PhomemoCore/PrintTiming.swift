import Foundation

/// Timing heuristics for one job, derived from observed M02 behaviour (PROGRESS.md).
public struct PrintTiming: Equatable, Sendable {
    /// How long to wait for `1A 0F 0C` (print complete) after the last write.
    public let completionTimeout: TimeInterval
    /// Minimum time the RFCOMM channel must stay open after the last write.
    /// Closing earlier aborts the job silently, even when the printer already answered.
    public let minimumHold: TimeInterval

    public init(completionTimeout: TimeInterval, minimumHold: TimeInterval) {
        self.completionTimeout = completionTimeout
        self.minimumHold = minimumHold
    }

    public init(for payload: LabelImageEncoder.Payload) {
        let bytes = Double(payload.data.count)
        let rows = Double(payload.pixelHeight)
        let secondsPerRow = 0.0025

        let processingRate = 2300.0 // bytes/s observed end to end
        let completion = bytes / processingRate + rows * secondsPerRow + 2
        self.completionTimeout = max(8, completion)

        let baseHold = 2.0
        let throughput = 2800.0 // bytes/s observed during sustained transfers
        let hold = baseHold + max(bytes / throughput, rows * secondsPerRow)
        self.minimumHold = max(baseHold, min(20, hold))
    }

    /// Upper bound for the whole post-write phase of the job.
    public var worstCase: TimeInterval { max(completionTimeout, minimumHold) }
}
