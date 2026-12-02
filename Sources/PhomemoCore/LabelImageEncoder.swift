import CoreGraphics
import Foundation
import ImageIO

public struct LabelImageEncoder: Sendable {
    public enum Error: Swift.Error {
        case unsupportedImage
        case imageLoadFailed(URL)
        case imageDecodeFailed
        case imageConversionFailed
        case bitmapContextCreationFailed
        case dataGenerationFailed
    }

    public let targetWidth: Int
    public let zoomToFit: Bool
    /// Feed, darkness and halftone.
    public let settings: PrintSettings
    private let maxBlockLines = 256
    /// Blank rows before the content. The M02 prints a job's first row faintly or not at
    /// all (measured on 2026-12-01), which shaved the tops off glyphs cropped to their ink.
    public static let leadInRows = 2

    public init(targetWidth: Int = 384, zoomToFit: Bool = false, settings: PrintSettings = PrintSettings(feed: PaperFeed(dots: 0))) {
        precondition(targetWidth % 8 == 0, "Target width must be a multiple of 8")
        self.targetWidth = targetWidth
        self.zoomToFit = zoomToFit
        self.settings = settings
    }

    public struct Payload: Sendable {
        public let data: Data
        public let pixelWidth: Int
        public let pixelHeight: Int
        public let originalPixelHeight: Int
        public let blockCount: Int

        public init(
            data: Data,
            pixelWidth: Int,
            pixelHeight: Int,
            originalPixelHeight: Int,
            blockCount: Int
        ) {
            self.data = data
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.originalPixelHeight = originalPixelHeight
            self.blockCount = blockCount
        }
    }

    /// Converts the provided image into ESC/POS raster bytes ready for transmission.
    public func encode(imageAt url: URL) throws -> Data {
        try encodePayload(imageAt: url).data
    }

    /// Returns ESC/POS bytes along with useful metadata (height, block count).
    public func encodePayload(imageAt url: URL) throws -> Payload {
        let sourceImage = try loadImage(at: url)
        return try encodePayload(normalisedImage: sourceImage, autoRotate: true)
    }

    /// Returns ESC/POS bytes plus metadata for encoded image file contents (PNG, JPEG, …).
    public func encodePayload(imageData: Data) throws -> Payload {
        guard
            let source = CGImageSourceCreateWithData(imageData as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw Error.imageDecodeFailed
        }
        return try encodePayload(normalisedImage: try normalised(image: image), autoRotate: true)
    }

    /// Converts an in-memory CGImage into ESC/POS bytes.
    public func encode(image: CGImage, autoRotate: Bool = true) throws -> Data {
        try encodePayload(image: image, autoRotate: autoRotate).data
    }

    /// Returns ESC/POS bytes plus metadata for an in-memory CGImage.
    public func encodePayload(image: CGImage, autoRotate: Bool = true) throws -> Payload {
        let normalisedImage = try normalised(image: image)
        return try encodePayload(normalisedImage: normalisedImage, autoRotate: autoRotate)
    }

    // MARK: - Image Loading & Normalisation

    private func loadImage(at url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw Error.imageLoadFailed(url)
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Error.imageLoadFailed(url)
        }
        return try normalised(image: image)
    }

    private func normalised(image: CGImage) throws -> CGImage {
        guard
            let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        else {
            throw Error.bitmapContextCreationFailed
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let normalised = context.makeImage() else {
            throw Error.imageConversionFailed
        }
        return normalised
    }

    private func encodePayload(normalisedImage image: CGImage, autoRotate: Bool) throws -> Payload {
        let portraitImage: CGImage
        if autoRotate {
            portraitImage = try rotateToPortraitIfNeeded(image: image)
        } else {
            portraitImage = image
        }

        let scaledImage = try scale(image: portraitImage, toWidth: targetWidth)
        let grayscale = try grayscaleBytes(from: scaledImage)
        let width = scaledImage.width
        let originalHeight = scaledImage.height
        let dithered = switch settings.halftone {
        case .dither: floydSteinbergDither(grayscale, width: width, height: originalHeight)
        case .threshold: grayscale.map { $0 < 128 ? UInt8(0) : UInt8(255) }
        }
        let flushed = appendTrailingBlankRow(to: dithered, width: width, height: originalHeight)
        let padded = (
            pixels: Array(repeating: UInt8(255), count: width * Self.leadInRows)
                + flushed.pixels
                + repeatElement(UInt8(255), count: width * settings.feed.dots),
            height: Self.leadInRows + flushed.height + settings.feed.dots
        )
        let rasterBytes = packBits(from: padded.pixels, width: width, height: padded.height)
        let data = assembleEscPosPayload(from: rasterBytes, width: width, height: padded.height)
        let blocks = Int(ceil(Double(padded.height) / Double(maxBlockLines)))
        return Payload(
            data: data,
            pixelWidth: width,
            pixelHeight: padded.height,
            originalPixelHeight: originalHeight,
            blockCount: blocks
        )
    }

    private func rotateToPortraitIfNeeded(image: CGImage) throws -> CGImage {
        guard image.width > targetWidth, image.height <= targetWidth else {
            return image
        }

        guard
            let context = CGContext(
                data: nil,
                width: image.height,
                height: image.width,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        else {
            throw Error.bitmapContextCreationFailed
        }

        context.translateBy(x: CGFloat(image.height) / 2, y: CGFloat(image.width) / 2)
        context.rotate(by: -.pi / 2)
        context.translateBy(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        guard let rotated = context.makeImage() else {
            throw Error.imageConversionFailed
        }
        return rotated
    }

    private func scale(image: CGImage, toWidth width: Int) throws -> CGImage {
        let currentWidth = image.width
        let shouldScaleDown = currentWidth > width
        let shouldScaleUp = zoomToFit && currentWidth < width
        let scaleFactor: Double

        if shouldScaleDown || shouldScaleUp {
            scaleFactor = Double(width) / Double(currentWidth)
        } else {
            scaleFactor = 1.0
        }

        let scaledWidth = max(1, Int(round(Double(currentWidth) * scaleFactor)))
        let scaledHeight = max(1, Int(round(Double(image.height) * scaleFactor)))
        let paddedWidth = max(8, ((scaledWidth + 7) / 8) * 8)

        guard
            let context = CGContext(
                data: nil,
                width: paddedWidth,
                height: scaledHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        else {
            throw Error.bitmapContextCreationFailed
        }

        context.interpolationQuality = scaleFactor == 1 ? .none : .high
        context.setFillColor(CGColor(gray: 1.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: paddedWidth, height: scaledHeight))
        context.draw(image, in: CGRect(x: 0, y: 0, width: scaledWidth, height: scaledHeight))
        guard let scaled = context.makeImage() else {
            throw Error.imageConversionFailed
        }
        return scaled
    }

    private func grayscaleBytes(from image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        guard
            let dataProvider = image.dataProvider,
            let data = dataProvider.data,
            let pointer = CFDataGetBytePtr(data)
        else {
            throw Error.dataGenerationFailed
        }

        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow
        let hasAlpha = image.alphaInfo != .none && image.alphaInfo != .noneSkipLast && image.alphaInfo != .noneSkipFirst

        var grayscale = [UInt8](repeating: 0, count: width * height)

        for y in 0..<height {
            let rowStart = pointer.advanced(by: y * bytesPerRow)
            for x in 0..<width {
                let pixel = rowStart.advanced(by: x * bytesPerPixel)
                let red = Double(pixel.pointee)
                let green = Double(pixel.advanced(by: 1).pointee)
                let blue = Double(pixel.advanced(by: 2).pointee)
                let alpha = hasAlpha ? Double(pixel.advanced(by: 3).pointee) : 255.0
                let normalization = alpha > 0 ? (255.0 / alpha) : 0
                let r = red * normalization
                let g = green * normalization
                let b = blue * normalization
                let luminance = 0.299 * r + 0.587 * g + 0.114 * b
                let clamped = max(0, min(255, Int(luminance.rounded())))
                grayscale[y * width + x] = UInt8(clamped)
            }
        }

        return grayscale
    }

    // MARK: - Dithering & Packing

    private func floydSteinbergDither(_ grayscale: [UInt8], width: Int, height: Int) -> [UInt8] {
        var buffer = grayscale.map { Double($0) }
        var output = [UInt8](repeating: 0, count: grayscale.count)

        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let oldPixel = buffer[index]
                let newPixel: Double = oldPixel < 128 ? 0 : 255
                output[index] = newPixel == 0 ? 0 : 255
                let error = oldPixel - newPixel

                if x + 1 < width {
                    buffer[index + 1] = clamp(buffer[index + 1] + error * (7.0 / 16.0))
                }
                if y + 1 < height {
                    if x > 0 {
                        buffer[index + width - 1] = clamp(buffer[index + width - 1] + error * (3.0 / 16.0))
                    }
                    buffer[index + width] = clamp(buffer[index + width] + error * (5.0 / 16.0))
                    if x + 1 < width {
                        buffer[index + width + 1] = clamp(buffer[index + width + 1] + error * (1.0 / 16.0))
                    }
                }
            }
        }

        return output
    }

    private func appendTrailingBlankRow(to pixels: [UInt8], width: Int, height: Int) -> (pixels: [UInt8], height: Int) {
        guard width > 0 else { return (pixels, height) }
        var padded = pixels
        padded.append(contentsOf: repeatElement(UInt8(255), count: width))
        return (padded, height + 1)
    }

    private func clamp(_ value: Double) -> Double {
        return min(255, max(0, value))
    }

    private func packBits(from pixels: [UInt8], width: Int, height: Int) -> [UInt8] {
        precondition(width % 8 == 0, "Scaled width must be a multiple of 8")

        let bytesPerLine = width / 8
        var packed = [UInt8](repeating: 0, count: bytesPerLine * height)

        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let byteIndex = y * bytesPerLine + x / 8
                let bitPosition = 7 - (x % 8)
                if pixels[index] == 0 {
                    packed[byteIndex] |= UInt8(1 << bitPosition)
                }
            }
        }

        return packed.map { $0 == 0x0A ? 0x14 : $0 }
    }

    // MARK: - ESC/POS Assembly

    private func assembleEscPosPayload(from rasterBytes: [UInt8], width: Int, height: Int) -> Data {
        var data = Data()
        data.append(contentsOf: Self.header(darkness: settings.darkness))

        let bytesPerLine = width / 8
        var currentLine = 0

        while currentLine < height {
            let linesInBlock = min(maxBlockLines, height - currentLine)

            data.append(contentsOf: Self.blockPrefix(bytesPerLine: bytesPerLine))
            let lineCount = UInt16(linesInBlock - 1).littleEndian
            withUnsafeBytes(of: lineCount) { data.append(contentsOf: $0) }

            for line in 0..<linesInBlock {
                let offset = (currentLine + line) * bytesPerLine
                let slice = rasterBytes[offset..<(offset + bytesPerLine)]
                data.append(contentsOf: slice)
            }

            currentLine += linesInBlock
        }

        data.append(contentsOf: Self.footer)
        return data
    }

    /// ESC @ (initialise), ESC a 1 (centre), then the darkness level.
    private static func header(darkness: PrintSettings.Darkness) -> [UInt8] {
        [0x1b, 0x40, 0x1b, 0x61, 0x01, 0x1f, 0x11, 0x02, darkness.level]
    }

    private static func blockPrefix(bytesPerLine: Int) -> [UInt8] {
        let xL = UInt8(bytesPerLine & 0xff)
        let xH = UInt8((bytesPerLine >> 8) & 0xff)
        return [0x1d, 0x76, 0x30, 0x00, xL, xH]
    }

    private static let footer: [UInt8] = [
        0x1f, 0x11, 0x08,
        0x1f, 0x11, 0x0e,
        0x1f, 0x11, 0x07,
        0x1f, 0x11, 0x09
    ]
}
