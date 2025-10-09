import ArgumentParser
import CoreGraphics
import Foundation
import PhomemoCore

@main
struct PhomemoPrinterCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "phomemo-printer",
        abstract: "Encode images for Phomemo M02 printers and output ESC/POS raster bytes."
    )

    enum AlignmentOption: String, ExpressibleByArgument {
        case left
        case center
        case right

        init?(argument: String) {
            self.init(rawValue: argument.lowercased())
        }

        var rendererValue: LabelTextRenderer.TextAlignment {
            switch self {
            case .left:
                return .left
            case .center:
                return .center
            case .right:
                return .right
            }
        }
    }

    @Argument(help: "Path to the image file to encode.", completion: .file())
    var inputPath: String?

    @Option(name: .shortAndLong, help: "Write output to the provided file instead of stdout.")
    var output: String?

    @Option(name: .long, help: "Bluetooth MAC address of the target printer.")
    var deviceMac: String?

    @Option(name: .long, help: "Case-insensitive substring of the printer's Bluetooth name.")
    var deviceName: String?

    @Option(name: .long, help: "Override the status wait timeout in seconds (defaults to a size-based heuristic).")
    var statusTimeout: Double?

    @Option(name: .long, help: "Inline text to render and print (supports escaped newlines, e.g. \\n).")
    var text: String?

    @Option(
        name: .customLong("text-file"),
        help: "Path to a UTF-8 text file to render and print.",
        completion: .file()
    )
    var textFile: String?

    @Option(
        name: .customLong("text-margin"),
        help: "Symmetrical left/right margin in printer dots (203 dpi ≈0.125 mm per dot). Default 10."
    )
    var textMargin: Double = 10

    @Option(
        name: .customLong("text-align"),
        help: "Alignment for multi-line text (left, center, right). Default center."
    )
    var textAlign: AlignmentOption = .center

    @Flag(name: [.short, .customLong("list")], help: "List paired Phomemo printers and exit.")
    var listPrinters = false

    @Flag(name: .long, help: "Send the encoded data to the selected Bluetooth printer.")
    var send = false

    @Flag(name: .long, help: "Scale smaller images up to the printer width.")
    var zoomToFit = false

    @Flag(
        name: [.customLong("wait-for-status")],
        inversion: .prefixedNo,
        help: "Wait for printer status bytes after sending (recommended). Pass --no-wait-for-status to skip."
    )
    var waitForStatus = true

    func run() throws {
        let transport = BluetoothTransport()
        let filter = BluetoothTransport.DiscoveryFilter(
            nameSubstring: deviceName,
            address: deviceMac
        )

        if listPrinters {
            try listPairedPrinters(using: transport, filter: filter)
            return
        }

        let content = try resolveContent()
        let encoder = LabelImageEncoder(zoomToFit: zoomToFit)
        let payload = try encode(content: content, using: encoder)
        let data = payload.data

        if send {
            let shouldWaitForStatus = waitForStatus || statusTimeout != nil
            try send(
                payload: payload,
                using: transport,
                filter: filter,
                waitForStatus: shouldWaitForStatus
            )
            if let outputPath = output {
                try data.write(to: URL(fileURLWithPath: outputPath))
            }
        } else {
            try write(data)
        }
    }

    private func resolveContent() throws -> InputContent {
        let suppliedCount = [inputPath, text, textFile].compactMap { $0 }.count
        if suppliedCount > 1 {
            throw ValidationError("Provide only one of: image path, --text, or --text-file.")
        }

        if let inline = text {
            let expanded = expandEscapeSequences(in: inline)
            return .text(expanded)
        }

        if let filePath = textFile {
            let url = URL(fileURLWithPath: filePath)
            do {
                let contents = try String(contentsOf: url, encoding: .utf8)
                return .text(contents)
            } catch {
                throw ValidationError("Failed to load text file at \(filePath): \(error.localizedDescription)")
            }
        }

        if let path = inputPath {
            let url = URL(fileURLWithPath: path)
            return .image(url)
        }

        throw ValidationError("Provide an image path, --text, or --text-file (or pass --list to inspect paired printers).")
    }

    private func encode(content: InputContent, using encoder: LabelImageEncoder) throws -> LabelImageEncoder.Payload {
        switch content {
        case let .image(url):
            return try encoder.encodePayload(imageAt: url)
        case let .text(text):
            if textMargin < 0 {
                throw ValidationError("--text-margin must be zero or positive.")
            }
            let renderer = LabelTextRenderer(
                targetWidth: encoder.targetWidth,
                horizontalMargin: CGFloat(textMargin),
                alignment: textAlign.rendererValue
            )
            do {
                let rendered = try renderer.render(text: text)
                let adjusted = try adjustRenderedTextForPrinter(rendered)
                return try encoder.encodePayload(image: adjusted, autoRotate: false)
            } catch let error as LabelTextRenderer.Error {
                switch error {
                case .emptyText:
                    throw ValidationError("Provided text is empty after trimming whitespace.")
                case .contextCreationFailed:
                    throw ValidationError("Unable to create drawing context for text rendering.")
                }
            } catch {
                throw ValidationError("Failed to render text: \(error.localizedDescription)")
            }
        }
    }

    private func expandEscapeSequences(in text: String) -> String {
        var result = ""
        var iterator = text.makeIterator()
        var isEscaping = false

        while let character = iterator.next() {
            if isEscaping {
                switch character {
                case "n":
                    result.append("\n")
                case "r":
                    result.append("\r")
                case "t":
                    result.append("\t")
                case "\\":
                    result.append("\\")
                default:
                    result.append("\\")
                    result.append(character)
                }
                isEscaping = false
            } else if character == "\\" {
                isEscaping = true
            } else {
                result.append(character)
            }
        }

        if isEscaping {
            result.append("\\")
        }

        return result
    }

    private func listPairedPrinters(using transport: BluetoothTransport, filter: BluetoothTransport.DiscoveryFilter) throws {
        let printers = transport.pairedPrinters(matching: filter)

        guard !printers.isEmpty else {
            throw ValidationError("No paired Phomemo printers were found with the provided criteria.")
        }

        for printer in printers {
            let descriptor = "\(printer.name) [\(printer.address)] (channel \(printer.channelID))"
            print(descriptor)
        }
    }

    private func write(_ data: Data) throws {
        if let outputPath = output {
            try data.write(to: URL(fileURLWithPath: outputPath))
        } else {
            if #available(macOS 10.15.4, *) {
                try FileHandle.standardOutput.write(contentsOf: data)
            } else {
                FileHandle.standardOutput.write(data)
            }
        }
    }

    private func send(
        payload: LabelImageEncoder.Payload,
        using transport: BluetoothTransport,
        filter: BluetoothTransport.DiscoveryFilter,
        waitForStatus: Bool
    ) throws {
        func logToStderr(_ message: String) {
            guard let data = (message + "\n").data(using: .utf8) else { return }
            FileHandle.standardError.write(data)
        }

        let matches = transport.pairedPrinters(matching: filter)
        guard !matches.isEmpty else {
            throw ValidationError("No paired Phomemo printers matched the selection criteria.")
        }

        guard let target = matches.onlyElement else {
            let descriptions = matches.map { "\($0.name) [\($0.address)]" }.joined(separator: ", ")
            throw ValidationError("Multiple printers matched selection criteria: \(descriptions). Refine with --device-mac or --device-name.")
        }

        let connection = try transport.openConnection(to: target)
        defer {
            try? connection.close()
        }

        try connection.send(payload.data)

        let heightDescriptor = "\(payload.pixelHeight) px transmitted (source \(payload.originalPixelHeight) px)"
        let holdTarget = computePostSendHold(for: payload)
        var waitElapsed: TimeInterval = 0

        if waitForStatus {
            let adaptiveTimeout = computeStatusTimeout(for: payload, override: statusTimeout)
            logToStderr(
                String(
                    format: "Waiting up to %.1fs for status (%@ across %d block%@)",
                    adaptiveTimeout,
                    heightDescriptor,
                    payload.blockCount,
                    payload.blockCount == 1 ? "" : "s"
                )
            )

            let waitStart = Date()
            if let statusData = connection.waitForStatusBytes(timeout: adaptiveTimeout) {
                let hex = statusData.map { String(format: "%02X", $0) }.joined(separator: " ")
                waitElapsed = Date().timeIntervalSince(waitStart)
                logToStderr(
                    String(
                        format: "Received %d status byte%@ after %.2fs: %@",
                        statusData.count,
                        statusData.count == 1 ? "" : "s",
                        waitElapsed,
                        hex
                    )
                )
            } else {
                waitElapsed = Date().timeIntervalSince(waitStart)
                logToStderr(
                    String(
                        format: "No status bytes within %.2fs window (elapsed %.2fs, common for M02-series printers).",
                        adaptiveTimeout,
                        waitElapsed
                    )
                )
            }
        } else {
            logToStderr(
                String(
                    format: "Status wait skipped (%@ across %d block%@).",
                    heightDescriptor,
                    payload.blockCount,
                    payload.blockCount == 1 ? "" : "s"
                )
            )
        }

        let holdRemaining = max(0, holdTarget - waitElapsed)
        if holdRemaining > 0 {
            logToStderr(
                String(
                    format: "Holding RFCOMM channel for %.1fs more (target %.1fs).",
                    holdRemaining,
                    holdTarget
                )
            )
            Thread.sleep(forTimeInterval: holdRemaining)
        }

        let summary = "Sent \(payload.data.count) bytes to \(target.name) [\(target.address)]"
        logToStderr(summary)
    }

    private func computeStatusTimeout(for payload: LabelImageEncoder.Payload, override: Double?) -> TimeInterval {
        if let override, override > 0 {
            return override
        }

        let dataBytes = payload.data.count
        let estimatedProcessingRate: Double = 2300 // Approx. bytes per second based on observed jobs.
        let mechanicalSlope: Double = 0.0025 // Seconds per pixel row (heuristic guard for taller labels).
        let baseEstimate = Double(dataBytes) / estimatedProcessingRate
        let heightEstimate = Double(payload.pixelHeight) * mechanicalSlope
        let estimate = baseEstimate + heightEstimate + 2 // Add guard band.
        return max(8, estimate)
    }

    private func computePostSendHold(for payload: LabelImageEncoder.Payload) -> TimeInterval {
        let baseHold: TimeInterval = 2.0
        let estimatedThroughput: Double = 2800 // Bytes per second observed during sustained transfers.
        let dataComponent = Double(payload.data.count) / estimatedThroughput
        let mechanicalSlope: Double = 0.0025 // Seconds per pixel row while the head advances.
        let mechanicalComponent = Double(payload.pixelHeight) * mechanicalSlope

        let estimated = baseHold + max(dataComponent, mechanicalComponent)
        let capped = min(20, estimated) // Avoid excessively long sleeps on pathological payloads.
        return max(baseHold, capped)
    }
}

private extension Array {
    var onlyElement: Element? {
        count == 1 ? first : nil
    }
}

private func adjustRenderedTextForPrinter(_ image: CGImage) throws -> CGImage {
    let mirrored = try mirrorHorizontally(image)
    return try rotate180(mirrored)
}

private func mirrorHorizontally(_ image: CGImage) throws -> CGImage {
    guard let context = makeContext(matching: image) else {
        throw ValidationError("Unable to prepare mirrored context for rendered text.")
    }

    context.translateBy(x: CGFloat(image.width), y: 0)
    context.scaleBy(x: -1, y: 1)
    context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))

    guard let mirrored = context.makeImage() else {
        throw ValidationError("Failed to mirror rendered text image.")
    }

    return mirrored
}

private func rotate180(_ image: CGImage) throws -> CGImage {
    guard let context = makeContext(matching: image) else {
        throw ValidationError("Unable to prepare rotation context for rendered text.")
    }

    context.translateBy(x: CGFloat(image.width), y: CGFloat(image.height))
    context.rotate(by: .pi)
    context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))

    guard let rotated = context.makeImage() else {
        throw ValidationError("Failed to rotate rendered text image.")
    }

    return rotated
}

private func makeContext(matching image: CGImage) -> CGContext? {
    let width = image.width
    let height = image.height
    let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()

    let bitmapInfo: UInt32
    if image.bitmapInfo.contains(.alphaInfoMask) {
        bitmapInfo = image.bitmapInfo.rawValue
    } else {
        bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    }

    return CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: image.bitsPerComponent,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    )
}

private enum InputContent {
    case image(URL)
    case text(String)
}
