import ArgumentParser
import Foundation
import PhomemoCore

@main
struct PhomemoPrinterCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "phomemo-printer",
        abstract: "Encode images for Phomemo M02 printers and output ESC/POS raster bytes."
    )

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

        guard let inputPath else {
            throw ValidationError("Provide an image path to encode or pass --list to inspect paired printers.")
        }

        let inputURL = URL(fileURLWithPath: inputPath)
        let encoder = LabelImageEncoder(zoomToFit: zoomToFit)
        let payload = try encoder.encodePayload(imageAt: inputURL)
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
        let minimumHold: TimeInterval = 2.0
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

        let holdRemaining = max(0, minimumHold - waitElapsed)
        if holdRemaining > 0 {
            logToStderr(
                String(
                    format: "Holding RFCOMM channel for %.1fs before closing.",
                    holdRemaining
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
}

private extension Array {
    var onlyElement: Element? {
        count == 1 ? first : nil
    }
}
