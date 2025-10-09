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

    @Test("Text baseline is oriented correctly")
    func textOrientationIsUpright() throws {
        let renderer = LabelTextRenderer()
        let image = try renderer.render(text: "Orientation Probe")

        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow
        #expect(bytesPerPixel >= 4)

        guard
            let dataProvider = image.dataProvider,
            let buffer = CFDataGetBytePtr(dataProvider.data)
        else {
            Issue.record("Failed to access rendered pixel buffer")
            return
        }

        var topDarkPixels = 0
        var bottomDarkPixels = 0

        for x in stride(from: 0, to: image.width, by: max(1, image.width / 256)) {
            let topOffset = x * bytesPerPixel
            let bottomOffset = (image.height - 1) * bytesPerRow + x * bytesPerPixel

            if buffer[topOffset] < 196 { // Inspect red channel as luminance proxy.
                topDarkPixels += 1
            }
            if buffer[bottomOffset] < 196 {
                bottomDarkPixels += 1
            }
        }

        #expect(bottomDarkPixels >= topDarkPixels)
    }

    @Test("Left edge text stays on the left")
    func textIsNotMirroredHorizontally() throws {
        let renderer = LabelTextRenderer()
        let image = try renderer.render(text: "LLLL")

        guard
            let dataProvider = image.dataProvider,
            let buffer = CFDataGetBytePtr(dataProvider.data)
        else {
            Issue.record("Failed to access rendered pixel buffer")
            return
        }

        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow

        var firstDarkColumn: Int?
        var lastDarkColumn: Int?

        for x in 0..<image.width {
            var columnHasInk = false
            for y in 0..<image.height {
                let offset = y * bytesPerRow + x * bytesPerPixel
                if buffer[offset] < 196 {
                    columnHasInk = true
                    break
                }
            }

            if columnHasInk {
                if firstDarkColumn == nil {
                    firstDarkColumn = x
                }
                lastDarkColumn = x
            }
        }

        guard let left = firstDarkColumn, let right = lastDarkColumn else {
            Issue.record("No ink detected in rendered text.")
            return
        }

        #expect(left < image.width / 4)
        #expect(right > image.width / 2)
    }
}
