import CoreGraphics
import Testing

@testable import PhomemoCore

@Suite("LabelTextRenderer")
struct LabelTextRendererTests {
    @Test("Renders emoji text and encodes to printer width")
    func rendersEmojiText() throws {
        let renderer = LabelTextRenderer()
        let image = try renderer.render(text: "Edge-to-edge 😀🚀")

        #expect(image.width == 384 * 3)
        #expect(image.height > 0)

        let encoder = LabelImageEncoder()
        let payload = try encoder.encodePayload(image: image, autoRotate: false)

        #expect(payload.pixelWidth == 384)
        #expect(payload.pixelHeight == payload.originalPixelHeight + 1)
        #expect(payload.data.count > 0)
    }

    @Test("Multi-line text increases rendered height")
    func multilineTextIsTaller() throws {
        let renderer = LabelTextRenderer()
        let singleLine = try renderer.render(text: "Single line sample text for sizing.")
        let multiLine = try renderer.render(
            text: """
            First line for comparison
            Second line wraps below
            Third line seals the deal
            """
        )

        #expect(multiLine.height > singleLine.height)
    }
}
