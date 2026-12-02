/// Blank paper fed after a label's content, so its end clears the tear edge.
///
/// Encoded as blank raster rows rather than ESC/POS feed commands: rows advance the
/// paper by an exact number of dots on any firmware.
public struct PaperFeed: Codable, Equatable, Sendable {
    public static let dotsPerMillimetre = 8.0
    /// Longest feed accepted: 100 mm.
    public static let maximumDots = 800

    /// Feed that brings the last printed row of a label just past the M02's tear edge.
    /// Measured on 2026-12-01: the tear edge is 8 mm past the print head; 1 mm more clears it.
    public static let tearOff = PaperFeed(dots: 72)

    public let dots: Int

    public init(dots: Int) {
        precondition((0...Self.maximumDots).contains(dots), "Paper feed must be 0…\(Self.maximumDots) dots")
        self.dots = dots
    }

    public init(millimetres: Double) throws(PrintFailure) {
        let dots = (millimetres * Self.dotsPerMillimetre).rounded()
        guard millimetres.isFinite, dots >= 0, dots <= Double(Self.maximumDots) else {
            throw PrintFailure(.invalidRequest, "Paper feed must be between 0 and \(Self.maximumDots / 8) mm.")
        }
        self.init(dots: Int(dots))
    }

    public var millimetres: Double { Double(dots) / Self.dotsPerMillimetre }

    public init(from decoder: any Decoder) throws {
        let dots = try decoder.singleValueContainer().decode(Int.self)
        guard (0...Self.maximumDots).contains(dots) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Paper feed must be 0…\(Self.maximumDots) dots, got \(dots)"))
        }
        self.dots = dots
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(dots)
    }
}
