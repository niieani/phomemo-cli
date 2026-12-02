import Foundation

/// A paired printer as seen by the host.
public struct PrinterDescriptor: Codable, Hashable, Sendable {
    public let name: String
    /// Upper-case, colon-separated MAC address.
    public let address: String

    public init(name: String, address: String) {
        self.name = name
        self.address = PrinterSelector.normalise(address: address)
    }
}

/// Which paired printer a job targets. Empty selector = the only Phomemo-looking printer.
public struct PrinterSelector: Codable, Hashable, Sendable {
    public var nameSubstring: String?
    public var address: String?

    public init(nameSubstring: String? = nil, address: String? = nil) {
        self.nameSubstring = nameSubstring
        self.address = address.map(Self.normalise(address:))
    }

    public static let any = PrinterSelector()

    public static func normalise(address: String) -> String {
        address
            .replacingOccurrences(of: "-", with: ":")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
    }

    public func matches(_ printer: PrinterDescriptor) -> Bool {
        if let address, address != printer.address {
            return false
        }
        if let nameSubstring {
            return printer.name.localizedCaseInsensitiveContains(nameSubstring)
        }
        return address != nil || Self.isLikelyPhomemo(name: printer.name)
    }

    /// Picks exactly one printer or explains why it cannot.
    public func resolve(among printers: [PrinterDescriptor]) throws(PrintFailure) -> PrinterDescriptor {
        let matches = printers.filter(matches)
        switch matches.count {
        case 1:
            return matches[0]
        case 0:
            throw PrintFailure(
                .printerNotFound,
                "No paired Phomemo printer matched \(description). Pair it in System Settings → Bluetooth, or pass --device-name / --device-mac."
            )
        default:
            let names = matches.map { "\($0.name) [\($0.address)]" }.joined(separator: ", ")
            throw PrintFailure(.printerAmbiguous, "Several printers matched \(description): \(names). Narrow it with --device-mac or --device-name.")
        }
    }

    private var description: String {
        switch (nameSubstring, address) {
        case let (name?, address?): return "name '\(name)' and address \(address)"
        case let (name?, nil): return "name '\(name)'"
        case let (nil, address?): return "address \(address)"
        case (nil, nil): return "the default Phomemo name patterns"
        }
    }

    private static func isLikelyPhomemo(name: String) -> Bool {
        let lowered = name.lowercased()
        return ["phomemo", "m02", "m03", "m04", "d30", "d35"].contains(where: lowered.contains)
    }
}

/// What a completed job reports back.
public struct PrintReceipt: Codable, Equatable, Sendable {
    public let printer: PrinterDescriptor
    public let bytesSent: Int
    public let pixelHeight: Int
    /// `true` once the printer sent `1A 0F 0C`. Some M02 units stay silent, so
    /// `false` is not an error by itself.
    public let completionConfirmed: Bool
    public let statusEvents: [PrinterStatusEvent]
    public let statusBytesHex: String
    public let batteryPercent: Int?
    /// Seconds from the start of the job to its end, including connection setup.
    public let duration: TimeInterval

    public init(
        printer: PrinterDescriptor,
        bytesSent: Int,
        pixelHeight: Int,
        completionConfirmed: Bool,
        statusEvents: [PrinterStatusEvent],
        statusBytesHex: String,
        batteryPercent: Int?,
        duration: TimeInterval
    ) {
        self.printer = printer
        self.bytesSent = bytesSent
        self.pixelHeight = pixelHeight
        self.completionConfirmed = completionConfirmed
        self.statusEvents = statusEvents
        self.statusBytesHex = statusBytesHex
        self.batteryPercent = batteryPercent
        self.duration = duration
    }
}

/// The seam between "what to print" and "how bytes reach a printer".
///
/// Implementations are not thread-safe: callers must use one instance from a single
/// thread (Bluetooth needs that thread's run loop).
public protocol LabelPrinter: AnyObject {
    func pairedPrinters() throws(PrintFailure) -> [PrinterDescriptor]
    func print(_ payload: LabelImageEncoder.Payload, to selector: PrinterSelector) throws(PrintFailure) -> PrintReceipt
}

public extension LabelPrinter {
    /// The shared print path: compose the label, then send it.
    func printLabel(
        _ content: LabelContent,
        settings: PrintSettings,
        to selector: PrinterSelector,
        composer: LabelComposer = LabelComposer()
    ) throws(PrintFailure) -> PrintReceipt {
        try print(try composer.compose(content, settings: settings), to: selector)
    }

    func pairedPrinters(matching selector: PrinterSelector) throws(PrintFailure) -> [PrinterDescriptor] {
        try pairedPrinters().filter(selector.matches)
    }
}
