import CoreGraphics
import Testing

@testable import PhomemoCore

@Suite("LabelTextRenderer")
struct LabelTextRendererTests {
    @Test("Renders emoji text and encodes to printer width")
    func rendersEmojiText() throws {
        let renderer = LabelTextRenderer()
        let image = try renderer.render(text: "Edge-to-edge 😀🚀")

        #expect(image.width <= 384 * Int(renderer.renderScale))
        #expect(image.height > 0)

        let encoder = LabelImageEncoder()
        let payload = try encoder.encodePayload(image: image, autoRotate: false)

        #expect(payload.pixelWidth == 384)
        #expect(payload.pixelHeight == payload.originalPixelHeight + LabelImageEncoder.leadInRows + 1)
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
        #expect(bytesPerPixel >= 3)

        guard
            let dataProvider = image.dataProvider,
            let buffer = CFDataGetBytePtr(dataProvider.data)
        else {
            Issue.record("Failed to access rendered pixel buffer")
            return
        }

        var weightedSum: Double = 0
        var totalWeight: Double = 0

        for y in 0..<image.height {
            var rowWeight = 0
            let rowOffset = y * bytesPerRow

            for x in stride(from: 0, to: image.width, by: max(1, image.width / 64)) {
                let offset = rowOffset + x * bytesPerPixel
                if buffer[offset] <= 220 {
                    rowWeight += 1
                }
            }

            if rowWeight > 0 {
                weightedSum += Double(rowWeight * y)
                totalWeight += Double(rowWeight)
            }
        }

        guard totalWeight > 0 else {
            Issue.record("No dark pixels detected when checking orientation.")
            return
        }

        let centroid = weightedSum / totalWeight
        #expect(centroid < Double(image.height) / 2)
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

    @Test("Rendered text is tightly cropped")
    func trimsBlankMargins() throws {
        let renderer = LabelTextRenderer()
        let image = try renderer.render(text: "Trim check")

        guard
            let dataProvider = image.dataProvider,
            let buffer = CFDataGetBytePtr(dataProvider.data)
        else {
            Issue.record("Failed to access rendered pixel buffer")
            return
        }

        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow

        var minX = image.width
        var maxX = -1
        var minY = image.height
        var maxY = -1

        for y in 0..<image.height {
            let rowOffset = y * bytesPerRow
            for x in 0..<image.width {
                let offset = rowOffset + x * bytesPerPixel
                let red = buffer[offset]
                let green = buffer[offset + 1]
                let blue = buffer[offset + 2]

                if red <= 254 || green <= 254 || blue <= 254 {
                    if x < minX {
                        minX = x
                    }
                    if x > maxX {
                        maxX = x
                    }
                    if y < minY {
                        minY = y
                    }
                    if y > maxY {
                        maxY = y
                    }
                }
            }
        }

        func rowContainsInk(_ y: Int) -> Bool {
            let rowOffset = y * bytesPerRow
            for x in 0..<image.width {
                let offset = rowOffset + x * bytesPerPixel
                if buffer[offset] <= 254 || buffer[offset + 1] <= 254 || buffer[offset + 2] <= 254 {
                    return true
                }
            }
            return false
        }

        func columnContainsInk(_ x: Int) -> Bool {
            for y in 0..<image.height {
                let offset = y * bytesPerRow + x * bytesPerPixel
                if buffer[offset] <= 254 || buffer[offset + 1] <= 254 || buffer[offset + 2] <= 254 {
                    return true
                }
            }
            return false
        }

        #expect(minX == 0)
        #expect(minY == 0)
        #expect(maxX == image.width - 1)
        #expect(maxY == image.height - 1)
        #expect(rowContainsInk(0))
        #expect(rowContainsInk(image.height - 1))
        #expect(columnContainsInk(0))
        #expect(columnContainsInk(image.width - 1))
    }

    @Test("Horizontal margin preserves blank columns on both sides")
    func horizontalMarginIsApplied() throws {
        let requestedMargin: CGFloat = 24
        let renderer = LabelTextRenderer(horizontalMargin: requestedMargin)
        let image = try renderer.render(text: "Margin probe")

        guard
            let dataProvider = image.dataProvider,
            let buffer = CFDataGetBytePtr(dataProvider.data)
        else {
            Issue.record("Failed to access rendered pixel buffer")
            return
        }

        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow

        func blankColumnsLeading(from start: Int, step: Int) -> Int {
            var count = 0
            var column = start
            while column >= 0 && column < image.width {
                var hasInk = false
                for y in 0..<image.height {
                    let offset = y * bytesPerRow + column * bytesPerPixel
                    if buffer[offset] <= 250 || buffer[offset + 1] <= 250 || buffer[offset + 2] <= 250 {
                        hasInk = true
                        break
                    }
                }

                if hasInk {
                    break
                }

                count += 1
                column += step
            }
            return count
        }

        let leadingBlank = blankColumnsLeading(from: 0, step: 1)
        let trailingBlank = blankColumnsLeading(from: image.width - 1, step: -1)
        let expectedMargin = Int(round(requestedMargin * renderer.renderScale))

        #expect(leadingBlank >= expectedMargin)
        #expect(trailingBlank >= expectedMargin)
        #expect(abs(leadingBlank - trailingBlank) <= 10)
    }

    @Test("Center alignment keeps symmetric whitespace")
    func centerAlignmentKeepsSymmetry() throws {
        let renderer = LabelTextRenderer(horizontalMargin: 16, alignment: .center)
        let image = try renderer.render(text: "Centered text")

        guard
            let dataProvider = image.dataProvider,
            let buffer = CFDataGetBytePtr(dataProvider.data)
        else {
            Issue.record("Failed to access rendered pixel buffer")
            return
        }

        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow

        func blankColumnsLeading(from start: Int, step: Int) -> Int {
            var count = 0
            var column = start
            while column >= 0 && column < image.width {
                var hasInk = false
                for y in 0..<image.height {
                    let offset = y * bytesPerRow + column * bytesPerPixel
                    if buffer[offset] <= 250 || buffer[offset + 1] <= 250 || buffer[offset + 2] <= 250 {
                        hasInk = true
                        break
                    }
                }

                if hasInk {
                    break
                }

                count += 1
                column += step
            }
            return count
        }

        let leadingBlank = blankColumnsLeading(from: 0, step: 1)
        let trailingBlank = blankColumnsLeading(from: image.width - 1, step: -1)

        #expect(abs(leadingBlank - trailingBlank) <= 3)
    }
}
