import ArgumentParser
import Foundation
import PhomemoCore
import PhomemoService

struct PrintCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "print",
        abstract: "Print an image or text label.",
        discussion: "Goes through the Phomemo Printer service unless --direct is given."
    )

    @OptionGroup var content: ContentOptions
    @OptionGroup var paper: PrintSettingsOptions
    @OptionGroup var selection: SelectionOptions
    @OptionGroup var mode: ModeOptions
    @OptionGroup var output: OutputOptions

    func run() throws {
        let reporter = Reporter(json: output.json)
        let label = try content.resolve()
        let settings = try paper.resolve()
        let receipt: PrintReceipt
        do throws(PrintFailure) {
            if mode.direct {
                receipt = try DirectMode.run(timeout: mode.timeout, reporter: reporter) { printer throws(PrintFailure) in
                    try printer.printLabel(label, settings: settings, to: selection.selector)
                }
            } else {
                receipt = try mode.client.print(label, settings: settings, to: selection.selector)
            }
        } catch {
            throw reporter.fail(error)
        }
        try reporter.report(.printed(receipt)) { receipt.summary }
    }
}

struct ListCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List paired printers that match the selection."
    )

    @OptionGroup var selection: SelectionOptions
    @OptionGroup var mode: ModeOptions
    @OptionGroup var output: OutputOptions

    func run() throws {
        let reporter = Reporter(json: output.json)
        let printers: [PrinterDescriptor]
        do throws(PrintFailure) {
            if mode.direct {
                printers = try DirectMode.run(timeout: mode.timeout, reporter: reporter) { printer throws(PrintFailure) in
                    try printer.pairedPrinters(matching: selection.selector)
                }
            } else {
                printers = try mode.client.pairedPrinters(matching: selection.selector)
            }
        } catch {
            throw reporter.fail(error)
        }
        try reporter.report(.printers(printers)) {
            printers.isEmpty
                ? "No paired printers matched."
                : printers.map { "\($0.name) [\($0.address)]" }.joined(separator: "\n")
        }
    }
}

struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Check that the Phomemo Printer service is running and report its state."
    )

    @Option(help: "Give up after this many seconds.")
    var timeout: Double = 5

    @Option(help: "Service socket path.", completion: .file())
    var socket: String?

    @OptionGroup var output: OutputOptions

    func run() throws {
        let reporter = Reporter(json: output.json)
        let client = ServiceClient(endpoint: socket.map(ServiceEndpoint.init(socketPath:)) ?? .userDefault, timeout: timeout)
        let status: ServiceStatus
        do throws(PrintFailure) {
            status = try client.status()
        } catch {
            throw reporter.fail(error)
        }
        try reporter.report(.status(status)) {
            """
            Service: running, version \(status.version) (protocol \(status.protocolVersion))
            CLI: version \(PhomemoVersion.current)
            Socket: \(status.socketPath)
            Bluetooth permission: \(status.bluetoothAuthorization)
            Pending jobs: \(status.pendingJobs)
            """
        }
    }
}

struct EncodeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "encode",
        abstract: "Write the ESC/POS bytes for a label without printing.",
        discussion: "Writes to stdout unless --output is given."
    )

    @OptionGroup var content: ContentOptions
    @OptionGroup var paper: PrintSettingsOptions

    @Option(name: .shortAndLong, help: "File to write instead of stdout.", completion: .file())
    var output: String?

    func run() throws {
        let label = try content.resolve()
        let settings = try paper.resolve()
        let payload: LabelImageEncoder.Payload
        do throws(PrintFailure) {
            payload = try LabelComposer().compose(label, settings: settings)
        } catch {
            throw Reporter(json: false).fail(error)
        }
        if let output {
            try payload.data.write(to: URL(filePath: output))
        } else {
            try FileHandle.standardOutput.write(contentsOf: payload.data)
        }
    }
}
