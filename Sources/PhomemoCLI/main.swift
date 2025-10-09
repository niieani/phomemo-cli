import ArgumentParser
import Foundation
import PhomemoCore

@main
struct PhomemoPrinterCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "phomemo-printer",
        abstract: "Encode images for Phomemo M02 printers and output ESC/POS raster bytes."
    )

    @Argument(help: "Path to the image file to encode.")
    var inputPath: String

    @Option(name: .shortAndLong, help: "Write output to the provided file instead of stdout.")
    var output: String?

    @Option(name: .long, help: "Bluetooth MAC address of the target printer.")
    var deviceMac: String?

    @Option(name: .long, help: "Case-insensitive substring of the printer's Bluetooth name.")
    var deviceName: String?

    @Flag(name: .shortAndLong, help: "List paired Phomemo printers and exit.")
    var listPrinters = false

    @Flag(name: .long, help: "Send the encoded data to the selected Bluetooth printer.")
    var send = false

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

        let inputURL = URL(fileURLWithPath: inputPath)
        let encoder = LabelImageEncoder()
        let data = try encoder.encode(imageAt: inputURL)

        if send {
            try send(data, using: transport, filter: filter)
            if let outputPath = output {
                try data.write(to: URL(fileURLWithPath: outputPath))
            }
        } else {
            try write(data)
        }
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

    private func send(_ data: Data, using transport: BluetoothTransport, filter: BluetoothTransport.DiscoveryFilter) throws {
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

        try connection.send(data)
    }
}

private extension Array {
    var onlyElement: Element? {
        count == 1 ? first : nil
    }
}
