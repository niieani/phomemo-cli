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
        #expect(payload.pixelHeight == 2)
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
        #expect(defaultPayload.pixelHeight == 5)
        #expect(defaultPayload.originalPixelHeight == 4)
        #expect(zoomPayload.pixelWidth == 384)
        #expect(zoomPayload.pixelHeight == 13)
        #expect(zoomPayload.originalPixelHeight == 12)
        #expect(zoomPayload.data.count > defaultPayload.data.count)
    }

    @Test("Text rendering keeps left-edge ink at the start of raster bytes")
    func textEncodingMaintainsLeftEdge() throws {
        let renderer = LabelTextRenderer()
        let image = try renderer.render(text: "LEFT EDGE")

        let encoder = LabelImageEncoder()
        let payload = try encoder.encodePayload(image: image, autoRotate: false)

        let bytes = [UInt8](payload.data)
        let bytesPerLine = payload.pixelWidth / 8

        var offset = 0
        var firstInkByteIndex: Int?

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
                        firstInkByteIndex = index - lineSlice.startIndex
                        break
                    }
                }

                if let firstInkByteIndex {
                    break
                }

                offset = blockDataEnd
            } else {
                offset += 1
            }
        }

        guard let inkIndex = firstInkByteIndex else {
            Issue.record("No ink detected in encoded payload.")
            return
        }

        #expect(inkIndex < bytesPerLine / 2)
    }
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
