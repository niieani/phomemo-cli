import ArgumentParser
import Foundation
import PhomemoCore
import PhomemoService

extension TextLabel.Alignment: ExpressibleByArgument {}

/// What to print: exactly one of an image path, --text or --text-file.
struct ContentOptions: ParsableArguments {
    @Argument(help: "Image file to print (PNG, JPEG, …).", completion: .file())
    var imagePath: String?

    @Option(help: "Text to render (escapes like \\n are expanded).")
    var text: String?

    @Option(help: "UTF-8 text file to render.", completion: .file())
    var textFile: String?

    @Option(help: "Alignment for multi-line text: left, center, right.")
    var textAlign: TextLabel.Alignment = .center

    @Option(help: "Symmetrical left/right text margin in printer dots (203 dpi, ≈0.125 mm per dot).")
    var textMargin: Double = 10

    @Flag(help: "Scale images narrower than the print head up to its full width.")
    var zoomToFit = false

    func resolve() throws -> LabelContent {
        let supplied = [imagePath, text, textFile].compactMap { $0 }
        guard supplied.count == 1 else {
            throw ValidationError("Provide exactly one of: an image path, --text, or --text-file.")
        }
        if let text {
            return .text(TextLabel(text: expandEscapes(text), alignment: textAlign, margin: textMargin))
        }
        if let textFile {
            do {
                let contents = try String(contentsOf: URL(filePath: textFile), encoding: .utf8)
                return .text(TextLabel(text: contents, alignment: textAlign, margin: textMargin))
            } catch {
                throw ValidationError("Could not read text file \(textFile): \(error.localizedDescription)")
            }
        }
        let path = imagePath!
        do {
            return .image(ImageLabel(data: try Data(contentsOf: URL(filePath: path)), zoomToFit: zoomToFit))
        } catch {
            throw ValidationError("Could not read image \(path): \(error.localizedDescription)")
        }
    }
}

extension PrintSettings.Darkness: ExpressibleByArgument {}
extension PrintSettings.Halftone: ExpressibleByArgument {}

/// How the label goes on paper.
struct PrintSettingsOptions: ParsableArguments {
    @Option(help: "Blank paper to feed after the label, in mm, so it clears the tear edge. 0 feeds nothing.")
    var feed: Double = PaperFeed.tearOff.millimetres

    @Option(help: "Print darkness: light, medium or dark.")
    var darkness: PrintSettings.Darkness = .dark

    @Option(help: "Grey handling: dither (photos, illustrations) or threshold (crisp text and line art).")
    var halftone: PrintSettings.Halftone = .dither

    func resolve() throws -> PrintSettings {
        do throws(PrintFailure) {
            return PrintSettings(feed: try PaperFeed(millimetres: feed), darkness: darkness, halftone: halftone)
        } catch {
            throw ValidationError(error.message)
        }
    }
}

/// Which paired printer to use.
struct SelectionOptions: ParsableArguments {
    @Option(help: "Case-insensitive substring of the printer's Bluetooth name, e.g. M02.")
    var deviceName: String?

    @Option(help: "Bluetooth MAC address of the printer, e.g. EB:A2:C8:FC:D4:C2.")
    var deviceMac: String?

    var selector: PrinterSelector {
        PrinterSelector(nameSubstring: deviceName, address: deviceMac)
    }
}

/// Client mode (default) or direct mode, chosen explicitly. There is no fallback between them.
struct ModeOptions: ParsableArguments {
    @Flag(help: "Use Bluetooth from this process instead of the Phomemo Printer service.")
    var direct = false

    @Option(help: "Give up after this many seconds. Never waits longer.")
    var timeout: Double = 90

    @Option(help: "Service socket path (client mode).", completion: .file())
    var socket: String?

    func validate() throws {
        guard timeout > 0 else { throw ValidationError("--timeout must be positive.") }
        if direct, socket != nil {
            throw ValidationError("--socket applies to client mode only; drop it or drop --direct.")
        }
    }

    var client: ServiceClient {
        ServiceClient(endpoint: socket.map(ServiceEndpoint.init(socketPath:)) ?? .userDefault, timeout: timeout)
    }
}

struct OutputOptions: ParsableArguments {
    @Flag(help: "Print the result as one JSON line on stdout (same shape as the service protocol).")
    var json = false
}

private func expandEscapes(_ text: String) -> String {
    var result = ""
    var escaping = false
    for character in text {
        if escaping {
            switch character {
            case "n": result.append("\n")
            case "r": result.append("\r")
            case "t": result.append("\t")
            case "\\": result.append("\\")
            default: result.append("\\"); result.append(character)
            }
            escaping = false
        } else if character == "\\" {
            escaping = true
        } else {
            result.append(character)
        }
    }
    if escaping { result.append("\\") }
    return result
}
