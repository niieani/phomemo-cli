import CoreGraphics
import Foundation

/// Turns `LabelContent` into the ESC/POS payload the printer consumes.
///
/// This is the one place that knows how text and images become raster bytes,
/// used by both direct mode and the print service.
public struct LabelComposer: Sendable {
    public let printHeadWidth: Int

    public init(printHeadWidth: Int = 384) {
        self.printHeadWidth = printHeadWidth
    }

    public func compose(_ content: LabelContent, settings: PrintSettings) throws(PrintFailure) -> LabelImageEncoder.Payload {
        switch content {
        case let .text(label):
            return try composeText(label, settings: settings)
        case let .image(label):
            return try composeImage(label, settings: settings)
        }
    }

    private func composeText(_ label: TextLabel, settings: PrintSettings) throws(PrintFailure) -> LabelImageEncoder.Payload {
        guard label.margin >= 0, label.margin.isFinite else {
            throw PrintFailure(.invalidRequest, "Text margin must be zero or positive.")
        }
        let renderer = LabelTextRenderer(
            targetWidth: printHeadWidth,
            horizontalMargin: CGFloat(label.margin),
            alignment: label.alignment
        )
        let encoder = LabelImageEncoder(targetWidth: printHeadWidth, settings: settings)
        do {
            let rendered = try renderer.render(text: label.text)
            let oriented = try Self.orientRenderedTextForPrintHead(rendered)
            return try encoder.encodePayload(image: oriented, autoRotate: false)
        } catch LabelTextRenderer.Error.emptyText {
            throw PrintFailure(.invalidRequest, "Text is empty after trimming whitespace.")
        } catch {
            throw PrintFailure(.internalError, "Failed to render text: \(error.localizedDescription)")
        }
    }

    private func composeImage(_ label: ImageLabel, settings: PrintSettings) throws(PrintFailure) -> LabelImageEncoder.Payload {
        let encoder = LabelImageEncoder(targetWidth: printHeadWidth, zoomToFit: label.zoomToFit, settings: settings)
        do {
            return try encoder.encodePayload(imageData: label.data)
        } catch LabelImageEncoder.Error.imageDecodeFailed {
            throw PrintFailure(.invalidRequest, "The image could not be decoded (supported: PNG, JPEG and other ImageIO formats).")
        } catch {
            throw PrintFailure(.internalError, "Failed to encode image: \(error.localizedDescription)")
        }
    }

    /// The M02 decodes rendered text rasters upside down and mirrored relative to
    /// `LabelTextRenderer`'s output (see PROGRESS.md). A horizontal mirror followed by a
    /// 180° rotation compensates, which is exactly a vertical flip.
    static func orientRenderedTextForPrintHead(_ image: CGImage) throws -> CGImage {
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: UInt32 = image.bitmapInfo.contains(.alphaInfoMask)
            ? image.bitmapInfo.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard
            let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: image.bitsPerComponent,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        else {
            throw PrintFailure(.internalError, "Unable to create a drawing context to orient rendered text.")
        }
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flipped = context.makeImage() else {
            throw PrintFailure(.internalError, "Failed to orient rendered text.")
        }
        return flipped
    }
}
