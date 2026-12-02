import Foundation

/// One decoded message from the printer's `1A TT …` status stream.
///
/// Byte meanings come from community reverse engineering of the M02 family
/// (vivier/phomemo-tools README §4.5 and the M02 status query tables collected in
/// nik2208/raw-bt-print-bridge#10); Phomemo publishes no specification.
public enum PrinterStatusEvent: Equatable, Sendable, Codable {
    /// `1A 0F 0C`: the printer finished a job.
    case printComplete
    /// `1A 06 88` / `1A 06 89`.
    case paper(present: Bool)
    /// `1A 05 99` / `1A 05 98`.
    case cover(open: Bool)
    /// `1A 03 A9` / `1A 03 A8`.
    case printHead(overheated: Bool)
    /// `1A 04 VV`: battery percentage.
    case battery(percent: Int)
    /// `1A 07 a b c`.
    case firmware(String)
    /// Any other `1A TT VV` frame.
    case unrecognised(type: UInt8, value: UInt8)

    /// The failure this event reports, if it is a fault.
    public var fault: PrintFailure? {
        switch self {
        case .paper(present: false):
            return PrintFailure(.paperOut, "The printer is out of paper. Load a new roll and print again.")
        case .cover(open: true):
            return PrintFailure(.coverOpen, "The printer cover is open. Close it and print again.")
        case .printHead(overheated: true):
            return PrintFailure(.overheated, "The print head is too hot. Let the printer cool down and print again.")
        default:
            return nil
        }
    }
}

/// Incremental decoder for the printer's status byte stream.
///
/// Bytes arrive in arbitrary chunks over RFCOMM, so frames may be split; the parser
/// buffers partial frames and skips bytes that are not part of a `1A` frame
/// (for example the ASCII serial number that follows `1A 08`).
public struct PrinterStatusParser: Sendable {
    private static let frameMarker: UInt8 = 0x1A
    private var buffer: [UInt8] = []

    public init() {}

    public mutating func consume(_ bytes: some Sequence<UInt8>) -> [PrinterStatusEvent] {
        buffer.append(contentsOf: bytes)
        var events: [PrinterStatusEvent] = []
        var index = 0

        while index < buffer.count {
            guard buffer[index] == Self.frameMarker else {
                index += 1
                continue
            }
            guard index + 1 < buffer.count else { break }
            let type = buffer[index + 1]
            let valueLength = Self.valueLength(forType: type)
            guard index + 2 + valueLength <= buffer.count else { break }
            let value = Array(buffer[(index + 2)..<(index + 2 + valueLength)])
            if let event = Self.decode(type: type, value: value) {
                events.append(event)
            }
            index += 2 + valueLength
        }

        buffer.removeFirst(index)
        return events
    }

    private static func valueLength(forType type: UInt8) -> Int {
        switch type {
        case 0x07: return 3
        case 0x08: return 0
        default: return 1
        }
    }

    private static func decode(type: UInt8, value: [UInt8]) -> PrinterStatusEvent? {
        switch (type, value.first) {
        case (0x08, _):
            return nil
        case (0x07, _):
            return .firmware(value.map(String.init).joined(separator: "."))
        case (0x0F, 0x0C):
            return .printComplete
        case (0x06, 0x88):
            return .paper(present: false)
        case (0x06, 0x89):
            return .paper(present: true)
        case (0x05, 0x99):
            return .cover(open: true)
        case (0x05, 0x98):
            return .cover(open: false)
        case (0x03, 0xA9):
            return .printHead(overheated: true)
        case (0x03, 0xA8):
            return .printHead(overheated: false)
        case let (0x04, level?) where level <= 100:
            return .battery(percent: Int(level))
        case let (_, raw?):
            return .unrecognised(type: type, value: raw)
        case (_, nil):
            return nil
        }
    }
}

/// Tracks one job's status stream and decides when the job has finished or failed.
public struct PrintStatusMonitor: Sendable {
    private var parser = PrinterStatusParser()
    public private(set) var events: [PrinterStatusEvent] = []
    public private(set) var rawBytes: [UInt8] = []

    public init() {}

    public mutating func consume(_ bytes: some Sequence<UInt8>) {
        let chunk = Array(bytes)
        rawBytes.append(contentsOf: chunk)
        events.append(contentsOf: parser.consume(chunk))
    }

    /// The first fault the printer reported, if any.
    public var fault: PrintFailure? {
        events.lazy.compactMap(\.fault).first
    }

    public var isComplete: Bool {
        events.contains(.printComplete)
    }

    public var batteryPercent: Int? {
        events.reversed().lazy.compactMap { event -> Int? in
            if case let .battery(percent) = event { return percent }
            return nil
        }.first
    }
}

/// Read-only status queries (`1F 11 NN`). Opcodes above 0x14 have bricked
/// M02-family printers, so only these known-safe queries exist.
public enum PrinterStatusQuery: UInt8, CaseIterable, Sendable {
    case paper = 0x11
    case cover = 0x12
    case temperature = 0x13

    public var command: [UInt8] { [0x1F, 0x11, rawValue] }

    /// The queries sent before a job so known faults fail fast instead of wasting a label.
    public static let preflight: [PrinterStatusQuery] = [.paper, .cover, .temperature]
}
