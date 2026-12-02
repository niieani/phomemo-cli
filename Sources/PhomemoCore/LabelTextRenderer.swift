import AppKit
import CoreText
import Foundation

public struct LabelTextRenderer: Sendable {
    public enum Error: Swift.Error {
        case emptyText
        case contextCreationFailed
    }

    public enum TextAlignment: String, Codable, Sendable, CaseIterable {
        case left
        case center
        case right

        fileprivate var paragraphAlignment: NSTextAlignment {
            switch self {
            case .left:
                return .left
            case .center:
                return .center
            case .right:
                return .right
            }
        }

        fileprivate func shouldTrimHorizontally(margin: Int) -> Bool {
            switch self {
            case .left:
                return margin == 0
            case .center, .right:
                return false
            }
        }
    }

    public let targetWidth: Int
    public let renderScale: CGFloat
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat
    public let baseFontSize: CGFloat
    public let maxFontSize: CGFloat
    public let minFontSize: CGFloat
    public let alignment: TextAlignment
    public let horizontalMargin: CGFloat

    private let horizontalMarginPixels: Int

    public init(
        targetWidth: Int = 384,
        renderScale: CGFloat = 3.0,
        horizontalPadding: CGFloat = 12,
        verticalPadding: CGFloat = 12,
        baseFontSize: CGFloat = 160,
        maxFontSize: CGFloat = 420,
        minFontSize: CGFloat = 12,
        horizontalMargin: CGFloat = 0,
        alignment: TextAlignment = .left
    ) {
        precondition(targetWidth > 0, "Target width must be positive.")
        precondition(renderScale >= 1.0, "Render scale must be at least 1.")
        precondition(horizontalPadding >= 0 && verticalPadding >= 0, "Padding cannot be negative.")
        precondition(baseFontSize > 0 && maxFontSize >= baseFontSize, "Font sizes must be positive and non-decreasing.")
        precondition(horizontalMargin >= 0, "Horizontal margin cannot be negative.")

        self.targetWidth = targetWidth
        self.renderScale = renderScale
        self.horizontalPadding = horizontalPadding * renderScale
        self.verticalPadding = verticalPadding * renderScale
        self.baseFontSize = baseFontSize
        self.maxFontSize = maxFontSize
        self.minFontSize = minFontSize
        self.alignment = alignment
        self.horizontalMargin = horizontalMargin

        let scaledMargin = max(0, Int(round(horizontalMargin * renderScale)))
        self.horizontalMarginPixels = scaledMargin
    }

    /// Renders the provided text into a high-resolution CGImage suitable for encoding.
    public func render(text rawText: String) throws -> CGImage {
        let normalisedText = normaliseNewlines(in: rawText)
        guard normalisedText.contains(where: { !$0.isWhitespace && !$0.isNewline }) else {
            throw Error.emptyText
        }

        let renderWidth = CGFloat(targetWidth) * renderScale
        let marginOffset = CGFloat(horizontalMarginPixels) * 2
        let availableWidth = max(1, renderWidth - horizontalPadding * 2 - marginOffset)

        let fontSize = try computeFontSize(for: normalisedText, availableWidth: availableWidth)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment.paragraphAlignment
        paragraphStyle.lineBreakMode = .byWordWrapping

        let attributed = NSMutableAttributedString(string: normalisedText)
        attributed.addAttributes(
            [
                .font: font,
                .foregroundColor: NSColor.black,
                .paragraphStyle: paragraphStyle
            ],
            range: NSRange(location: 0, length: attributed.length)
        )

        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var fitRange = CFRange()
        let constraintSize = CGSize(width: availableWidth, height: .greatestFiniteMagnitude)
        let suggestedSize = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            nil,
            constraintSize,
            &fitRange
        )

        let textHeight = ceil(suggestedSize.height)
        let renderHeight = max(1, Int(ceil(textHeight + verticalPadding * 2)))
        let renderWidthInt = Int(ceil(renderWidth))

        guard
            let context = CGContext(
                data: nil,
                width: renderWidthInt,
                height: renderHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        else {
            throw Error.contextCreationFailed
        }

        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        context.setShouldSmoothFonts(true)
        context.setAllowsFontSubpixelPositioning(true)
        context.setAllowsFontSubpixelQuantization(true)

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: renderWidth, height: CGFloat(renderHeight)))

        context.translateBy(x: 0, y: CGFloat(renderHeight))
        context.scaleBy(x: 1, y: -1)

        let textRect = CGRect(
            x: horizontalPadding + CGFloat(horizontalMarginPixels),
            y: verticalPadding,
            width: availableWidth,
            height: CGFloat(renderHeight) - verticalPadding * 2
        )
        let path = CGMutablePath()
        path.addRect(textRect)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            path,
            nil
        )

        CTFrameDraw(frame, context)

        guard let image = context.makeImage() else {
            throw Error.contextCreationFailed
        }

        let trimmed = trimWhitespace(
            from: image,
            trimHorizontally: alignment.shouldTrimHorizontally(margin: horizontalMarginPixels)
        )
        return trimmed
    }

    // MARK: - Helpers

    private func computeFontSize(for text: String, availableWidth: CGFloat) throws -> CGFloat {
        let measurementFont = NSFont.systemFont(ofSize: baseFontSize, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: measurementFont]
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })

        var widestLine: CGFloat = 0
        for line in lines {
            let width = (String(line) as NSString).size(withAttributes: attributes).width
            widestLine = max(widestLine, width)
        }

        if widestLine == 0 {
            return max(baseFontSize, minFontSize)
        }

        let scale = availableWidth / widestLine
        let scaledFont = baseFontSize * scale
        let clamped = min(max(scaledFont, minFontSize), maxFontSize)
        return clamped
    }

    private func normaliseNewlines(in text: String) -> String {
        var result = text.replacingOccurrences(of: "\r\n", with: "\n")
        result = result.replacingOccurrences(of: "\r", with: "\n")
        return result
    }

    private func trimWhitespace(from image: CGImage, trimHorizontally: Bool) -> CGImage {
        guard
            let provider = image.dataProvider,
            let data = provider.data,
            let buffer = CFDataGetBytePtr(data)
        else {
            return image
        }

        let width = image.width
        let height = image.height
        let bytesPerRow = image.bytesPerRow
        let bytesPerPixel = max(1, image.bitsPerPixel / 8)

        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1

        for y in 0..<height {
            let rowOffset = y * bytesPerRow
            for x in 0..<width {
                let offset = rowOffset + x * bytesPerPixel
                let red = buffer[offset]
                let green = bytesPerPixel > 1 ? buffer[offset + 1] : red
                let blue = bytesPerPixel > 2 ? buffer[offset + 2] : red
                let alpha: UInt8 = bytesPerPixel > 3 ? buffer[offset + 3] : 255

                if alpha == 0 {
                    continue
                }

                if red == 255 && green == 255 && blue == 255 {
                    continue
                }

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

        if maxX < minX || maxY < minY {
            return image
        }

        let cropMinX: Int
        let cropMaxX: Int

        if trimHorizontally {
            cropMinX = minX
            cropMaxX = maxX
        } else {
            let leftBoundary = max(0, Int(floor(horizontalPadding)))
            let rightBoundary = min(width - 1, Int(ceil(CGFloat(width) - horizontalPadding)) - 1)
            cropMinX = min(leftBoundary, rightBoundary)
            cropMaxX = max(leftBoundary, rightBoundary)
        }

        let cropWidth = max(cropMaxX - cropMinX + 1, 1)
        let cropHeight = maxY - minY + 1
        let croppedBytesPerRow = cropWidth * bytesPerPixel

        var croppedData = Data(count: croppedBytesPerRow * cropHeight)
        croppedData.withUnsafeMutableBytes { destBuffer in
            guard let destBase = destBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return
            }

            for row in 0..<cropHeight {
                let sourceY = minY + row
                let sourceOffset = sourceY * bytesPerRow + cropMinX * bytesPerPixel
                let destinationOffset = row * croppedBytesPerRow
                let destination = destBase.advanced(by: destinationOffset)
                let source = buffer.advanced(by: sourceOffset)
                destination.update(from: source, count: croppedBytesPerRow)
            }
        }

        guard let provider = CGDataProvider(data: croppedData as NSData) else {
            return image
        }

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard
            let cropped = CGImage(
                width: cropWidth,
                height: cropHeight,
                bitsPerComponent: image.bitsPerComponent,
                bitsPerPixel: image.bitsPerPixel,
                bytesPerRow: croppedBytesPerRow,
                space: colorSpace,
                bitmapInfo: image.bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        else {
            return image
        }

        return cropped
    }

}
