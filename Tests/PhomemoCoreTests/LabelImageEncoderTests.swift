import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import PhomemoCore

@Suite("LabelImageEncoder")
struct LabelImageEncoderTests {
    @Test("Encodes sample image to expected raster bytes")
    func exampleImageMatchesReferencePayload() throws {
        let encoder = LabelImageEncoder()

        let imageURL = try #require(
            Bundle.module.url(
                forResource: "example-image",
                withExtension: "png"
            )
        )
        let expectedURL = try #require(
            Bundle.module.url(
                forResource: "example-image",
                withExtension: "bin"
            )
        )

        let actual = try encoder.encode(imageAt: imageURL)
        let expected = try Data(contentsOf: expectedURL)

        #expect(actual == expected)
    }

    @Test("Encodes 1px high line with trailing blank row for flush")
    func onePixelLineIncludesPaddingRow() throws {
        let encoder = LabelImageEncoder()

        let imageURL = try #require(
            Bundle.module.url(
                forResource: "line-1px",
                withExtension: "png"
            )
        )
        let expectedURL = try #require(
            Bundle.module.url(
                forResource: "line-1px",
                withExtension: "bin"
            )
        )

        let payload = try encoder.encodePayload(imageAt: imageURL)
        let expected = try Data(contentsOf: expectedURL)

        #expect(payload.pixelWidth == 384)
        #expect(payload.pixelHeight == LabelImageEncoder.leadInRows + 2)
        #expect(payload.originalPixelHeight == 1)
        #expect(payload.data == expected)
    }

    @Test("Zoom-to-fit upsizes narrow sources")
    func zoomToFitUpsizesNarrowImages() throws {
        let imageURL = try makeTemporaryLine(width: 128, height: 4)
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let defaultEncoder = LabelImageEncoder()
        let zoomEncoder = LabelImageEncoder(zoomToFit: true)

        let defaultPayload = try defaultEncoder.encodePayload(imageAt: imageURL)
        let zoomPayload = try zoomEncoder.encodePayload(imageAt: imageURL)

        #expect(defaultPayload.pixelWidth == 128)
        #expect(defaultPayload.pixelHeight == LabelImageEncoder.leadInRows + 5)
        #expect(defaultPayload.originalPixelHeight == 4)
        #expect(zoomPayload.pixelWidth == 384)
        #expect(zoomPayload.pixelHeight == LabelImageEncoder.leadInRows + 13)
        #expect(zoomPayload.originalPixelHeight == 12)
        #expect(zoomPayload.data.count > defaultPayload.data.count)
    }

    @Test("Composed text keeps ink near the left edge")
    func textEncodingMaintainsLeftEdge() throws {
        let payload = try LabelComposer().compose(.text(TextLabel(text: "LEFT EDGE", alignment: .left, margin: 0)), settings: PrintSettings(feed: PaperFeed(dots: 0)))

        let bytes = [UInt8](payload.data)
        let bytesPerLine = payload.pixelWidth / 8

        var offset = 0
        var firstInkByteIndex: Int?
        var lastInkByteIndex: Int?

        while offset + 7 < bytes.count {
            if bytes[offset] == 0x1d,
               bytes[offset + 1] == 0x76,
               bytes[offset + 2] == 0x30,
               bytes[offset + 3] == 0x00 {
                let xL = Int(bytes[offset + 4])
                let xH = Int(bytes[offset + 5])
                let blockBytesPerLine = xL | (xH << 8)
                let lineCountEncoded = Int(bytes[offset + 6]) | (Int(bytes[offset + 7]) << 8)
                let lineCount = lineCountEncoded + 1
                let blockDataStart = offset + 8
                let blockDataEnd = blockDataStart + blockBytesPerLine * lineCount

                for line in 0..<lineCount {
                    let lineStart = blockDataStart + line * blockBytesPerLine
                    let lineEnd = lineStart + blockBytesPerLine
                    let lineSlice = bytes[lineStart..<lineEnd]

                    if let index = lineSlice.firstIndex(where: { $0 != 0 }) {
                        let position = index - lineSlice.startIndex
                        if firstInkByteIndex == nil || position < firstInkByteIndex! {
                            firstInkByteIndex = position
                        }
                    }

                    if let index = lineSlice.lastIndex(where: { $0 != 0 }) {
                        let position = index - lineSlice.startIndex
                        if let current = lastInkByteIndex {
                            lastInkByteIndex = max(current, position)
                        } else {
                            lastInkByteIndex = position
                        }
                    }
                }

                offset = blockDataEnd
            } else {
                offset += 1
            }
        }

        guard let leftIndex = firstInkByteIndex else {
            Issue.record("No ink detected in encoded payload.")
            return
        }

        #expect(leftIndex < max(1, bytesPerLine / 6))

        if let rightIndex = lastInkByteIndex {
            #expect(rightIndex > bytesPerLine / 3)
        }
    }
}

@Suite("LabelComposer")
struct LabelComposerTests {
    @Test("Text orientation matches the mirror + 180° rotation the printer was tuned with")
    func textOrientationMatchesHardwareTunedTransform() throws {
        let rendered = try LabelTextRenderer(horizontalMargin: 10, alignment: .center).render(text: "Studio\ntest")
        let expected = try LabelImageEncoder().encodePayload(image: try makePrinterReady(rendered), autoRotate: false)

        let composed = try LabelComposer().compose(.text(TextLabel(text: "Studio\ntest", alignment: .center, margin: 10)), settings: PrintSettings(feed: PaperFeed(dots: 0)))

        #expect(composed.data == expected.data)
    }

    @Test("Image data encodes exactly like the same file on disk")
    func imageDataMatchesFileEncoding() throws {
        let url = try #require(Bundle.module.url(forResource: "example-image", withExtension: "png"))
        let fromFile = try LabelImageEncoder().encodePayload(imageAt: url)

        let composed = try LabelComposer().compose(.image(ImageLabel(data: try Data(contentsOf: url))), settings: PrintSettings(feed: PaperFeed(dots: 0)))

        #expect(composed.data == fromFile.data)
    }

    @Test("Undecodable image data is an invalid request")
    func undecodableImage() {
        #expect(throws: PrintFailure.self) {
            try LabelComposer().compose(.image(ImageLabel(data: Data("not an image".utf8))), settings: PrintSettings(feed: PaperFeed(dots: 0)))
        }
        do {
            _ = try LabelComposer().compose(.image(ImageLabel(data: Data([0x00]))), settings: PrintSettings(feed: PaperFeed(dots: 0)))
        } catch {
            #expect(error.code == .invalidRequest)
        }
    }

    @Test("Paper feed is blank raster rows after the content, not printer feed commands")
    func feedIsBlankRows() throws {
        let label = LabelContent.text(TextLabel(text: "Feed"))
        let flush = try LabelComposer().compose(label, settings: PrintSettings(feed: PaperFeed(dots: 0)))
        let fed = try LabelComposer().compose(label, settings: PrintSettings(feed: PaperFeed(dots: 40)))

        #expect(fed.pixelHeight == flush.pixelHeight + 40)
        let escD = Data([0x1b, 0x64])
        #expect(fed.data.range(of: escD) == nil)
        #expect(flush.data.range(of: escD) == nil)
    }

    @Test("Darkness is the 1F 11 02 level in the header", arguments: [
        (PrintSettings.Darkness.light, UInt8(1)), (.medium, 2), (.dark, 4),
    ])
    func darknessHeader(darkness: PrintSettings.Darkness, level: UInt8) throws {
        let payload = try LabelComposer().compose(.text(TextLabel(text: "D")), settings: PrintSettings(darkness: darkness))
        #expect(Array(payload.data.prefix(9)) == [0x1b, 0x40, 0x1b, 0x61, 0x01, 0x1f, 0x11, 0x02, level])
    }

    @Test("Threshold halftone maps grey to solid black or white; dither scatters it")
    func thresholdHalftone() throws {
        func inkFraction(grey: UInt8, _ halftone: PrintSettings.Halftone) throws -> Double {
            let png = try makeGreyPNG(width: 384, height: 16, value: grey)
            let payload = try LabelComposer().compose(.image(ImageLabel(data: png)), settings: PrintSettings(feed: PaperFeed(dots: 0), halftone: halftone))
            let bytesPerLine = 48
            let raster = payload.data.dropFirst(9 + 8).dropFirst(bytesPerLine * LabelImageEncoder.leadInRows).prefix(bytesPerLine * 16)
            let bits = raster.reduce(0) { $0 + $1.nonzeroBitCount }
            return Double(bits) / Double(384 * 16)
        }
        #expect(try inkFraction(grey: 100, .threshold) == 1)
        #expect(try inkFraction(grey: 160, .threshold) == 0)
        let dithered = try inkFraction(grey: 100, .dither)
        #expect(dithered > 0.3 && dithered < 0.9)
    }

    @Test("Every label starts with blank lead-in rows: the M02 prints its first row faintly")
    func leadInRows() throws {
        let payload = try LabelComposer().compose(.text(TextLabel(text: "f9")), settings: PrintSettings(feed: PaperFeed(dots: 0)))
        let bytesPerLine = payload.pixelWidth / 8
        let raster = payload.data.dropFirst(9 + 8)
        let lead = raster.prefix(bytesPerLine * LabelImageEncoder.leadInRows)
        #expect(LabelImageEncoder.leadInRows == 2)
        #expect(lead.allSatisfy { $0 == 0 })
        #expect(raster.dropFirst(bytesPerLine * LabelImageEncoder.leadInRows).prefix(bytesPerLine * 4).contains { $0 != 0 })
    }

    @Test("Paper feed converts from millimetres at 8 dots per mm and rejects nonsense")
    func feedFromMillimetres() throws {
        #expect(try PaperFeed(millimetres: 12.5).dots == 100)
        #expect(throws: PrintFailure.self) { try PaperFeed(millimetres: -1) }
        #expect(throws: PrintFailure.self) { try PaperFeed(millimetres: .nan) }
        #expect(throws: PrintFailure.self) { try PaperFeed(millimetres: 500) }
    }

    @Test("Whitespace-only text is an invalid request")
    func emptyText() {
        do {
            _ = try LabelComposer().compose(.text(TextLabel(text: "  \n ")), settings: PrintSettings(feed: PaperFeed(dots: 0)))
            Issue.record("Expected a failure")
        } catch {
            #expect(error.code == .invalidRequest)
        }
    }
}

private func makeGreyPNG(width: Int, height: Int, value: UInt8) throws -> Data {
    let pixels = [UInt8](repeating: value, count: width * height)
    let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
    let image = try #require(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func makeTemporaryLine(width: Int, height: Int) throws -> URL {
    guard width > 0, height > 0 else {
        throw NSError(domain: "LabelImageEncoderTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid dimensions"])
    }

    guard
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
    else {
        throw NSError(domain: "LabelImageEncoderTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
    }

    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))

    guard let image = context.makeImage() else {
        throw NSError(domain: "LabelImageEncoderTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGImage"])
    }

    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("line-\(width)x\(height)-\(UUID().uuidString).png")

    guard
        let destination = CGImageDestinationCreateWithURL(tempURL as CFURL, UTType.png.identifier as CFString, 1, nil)
    else {
        throw NSError(domain: "LabelImageEncoderTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to create image destination"])
    }

    CGImageDestinationAddImage(destination, image, nil)

    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "LabelImageEncoderTests", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to finalise image"])
    }

    return tempURL
}

private func makePrinterReady(_ image: CGImage) throws -> CGImage {
    try rotate180(mirrorHorizontally(image))
}

private func mirrorHorizontally(_ image: CGImage) throws -> CGImage {
    guard let context = makeContext(matching: image) else {
        throw NSError(domain: "LabelImageEncoderTests", code: 10, userInfo: [NSLocalizedDescriptionKey: "Unable to create horizontal mirror context"])
    }

    context.translateBy(x: CGFloat(image.width), y: 0)
    context.scaleBy(x: -1, y: 1)
    context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))

    guard let mirrored = context.makeImage() else {
        throw NSError(domain: "LabelImageEncoderTests", code: 11, userInfo: [NSLocalizedDescriptionKey: "Failed to mirror image"])
    }

    return mirrored
}

private func rotate180(_ image: CGImage) throws -> CGImage {
    guard let context = makeContext(matching: image) else {
        throw NSError(domain: "LabelImageEncoderTests", code: 12, userInfo: [NSLocalizedDescriptionKey: "Unable to create rotation context"])
    }

    context.translateBy(x: CGFloat(image.width), y: CGFloat(image.height))
    context.rotate(by: .pi)
    context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))

    guard let rotated = context.makeImage() else {
        throw NSError(domain: "LabelImageEncoderTests", code: 13, userInfo: [NSLocalizedDescriptionKey: "Failed to rotate image"])
    }

    return rotated
}

private func makeContext(matching image: CGImage) -> CGContext? {
    let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo: UInt32

    if image.bitmapInfo.contains(.alphaInfoMask) {
        bitmapInfo = image.bitmapInfo.rawValue
    } else {
        bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    }

    return CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: image.bitsPerComponent,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    )
}
