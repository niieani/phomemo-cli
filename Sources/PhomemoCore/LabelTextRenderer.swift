import AppKit
import CoreText
import Foundation

public struct LabelTextRenderer {
    public enum Error: Swift.Error {
        case emptyText
        case contextCreationFailed
    }

    public let targetWidth: Int
    public let renderScale: CGFloat
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat
    public let baseFontSize: CGFloat
    public let maxFontSize: CGFloat
    public let minFontSize: CGFloat

    public init(
        targetWidth: Int = 384,
        renderScale: CGFloat = 3.0,
        horizontalPadding: CGFloat = 12,
        verticalPadding: CGFloat = 12,
        baseFontSize: CGFloat = 160,
        maxFontSize: CGFloat = 420,
        minFontSize: CGFloat = 12
    ) {
        precondition(targetWidth > 0, "Target width must be positive.")
        precondition(renderScale >= 1.0, "Render scale must be at least 1.")
        precondition(horizontalPadding >= 0 && verticalPadding >= 0, "Padding cannot be negative.")
        precondition(baseFontSize > 0 && maxFontSize >= baseFontSize, "Font sizes must be positive and non-decreasing.")

        self.targetWidth = targetWidth
        self.renderScale = renderScale
        self.horizontalPadding = horizontalPadding * renderScale
        self.verticalPadding = verticalPadding * renderScale
        self.baseFontSize = baseFontSize
        self.maxFontSize = maxFontSize
        self.minFontSize = minFontSize
    }

    /// Renders the provided text into a high-resolution CGImage suitable for encoding.
    public func render(text rawText: String) throws -> CGImage {
        let normalisedText = normaliseNewlines(in: rawText)
        guard normalisedText.contains(where: { !$0.isWhitespace && !$0.isNewline }) else {
            throw Error.emptyText
        }

        let renderWidth = CGFloat(targetWidth) * renderScale
        let availableWidth = max(1, renderWidth - horizontalPadding * 2)

        let fontSize = try computeFontSize(for: normalisedText, availableWidth: availableWidth)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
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
            x: horizontalPadding,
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

        return image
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
}
