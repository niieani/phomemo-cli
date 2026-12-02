/// How a label is put on paper: the job options shared by direct mode and the service.
public struct PrintSettings: Codable, Equatable, Sendable {
    /// Heat level sent as `1F 11 02 <level>`, the Darkness setting of Phomemo's own app.
    public enum Darkness: String, Codable, CaseIterable, Sendable {
        case light, medium, dark

        public var level: UInt8 {
            switch self {
            case .light: 1
            case .medium: 2
            case .dark: 4
            }
        }
    }

    /// How grey pixels become black or white dots.
    public enum Halftone: String, Codable, CaseIterable, Sendable {
        /// Floyd–Steinberg error diffusion: keeps tones in photos and illustrations.
        case dither
        /// Below mid-grey is black, the rest white: crisp edges for text and line art.
        case threshold
    }

    public var feed: PaperFeed
    public var darkness: Darkness
    public var halftone: Halftone

    public init(feed: PaperFeed = .tearOff, darkness: Darkness = .dark, halftone: Halftone = .dither) {
        self.feed = feed
        self.darkness = darkness
        self.halftone = halftone
    }
}
