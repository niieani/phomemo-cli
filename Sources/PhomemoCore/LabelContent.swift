import Foundation

/// What to print. This is the job model shared by direct mode and the print service,
/// and it is what travels over the service socket.
public enum LabelContent: Equatable, Sendable {
    case text(TextLabel)
    case image(ImageLabel)
}

public struct TextLabel: Codable, Equatable, Sendable {
    public typealias Alignment = LabelTextRenderer.TextAlignment

    public var text: String
    public var alignment: Alignment
    /// Symmetrical left/right margin in printer dots.
    public var margin: Double

    public init(text: String, alignment: Alignment = .center, margin: Double = 10) {
        self.text = text
        self.alignment = alignment
        self.margin = margin
    }
}

public struct ImageLabel: Codable, Equatable, Sendable {
    /// Encoded image file contents (PNG, JPEG, … anything ImageIO decodes).
    public var data: Data
    /// Scale images narrower than the print head up to its full width.
    public var zoomToFit: Bool

    public init(data: Data, zoomToFit: Bool = false) {
        self.data = data
        self.zoomToFit = zoomToFit
    }
}

extension LabelContent: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, text, image
    }

    private enum Kind: String, Codable {
        case text, image
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .text:
            self = .text(try container.decode(TextLabel.self, forKey: .text))
        case .image:
            self = .image(try container.decode(ImageLabel.self, forKey: .image))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(label):
            try container.encode(Kind.text, forKey: .kind)
            try container.encode(label, forKey: .text)
        case let .image(label):
            try container.encode(Kind.image, forKey: .kind)
            try container.encode(label, forKey: .image)
        }
    }
}
