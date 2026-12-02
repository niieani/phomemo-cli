import Darwin
import Foundation
import PhomemoCore
import Testing

@testable import PhomemoService

/// A `LabelPrinter` that records what it was asked to print.
final class FakePrinter: LabelPrinter, @unchecked Sendable {
    let printers = [PrinterDescriptor(name: "Mr.in_M02", address: "EB:A2:C8:FC:D4:C2")]
    var failure: PrintFailure?
    var delay: TimeInterval = 0

    private let lock = NSLock()
    private var active = 0
    private(set) var maxConcurrent = 0
    private(set) var printedHeights: [Int] = []

    func pairedPrinters() throws(PrintFailure) -> [PrinterDescriptor] { printers }

    func print(_ payload: LabelImageEncoder.Payload, to selector: PrinterSelector) throws(PrintFailure) -> PrintReceipt {
        lock.withLock {
            active += 1
            maxConcurrent = max(maxConcurrent, active)
        }
        defer { lock.withLock { active -= 1 } }
        Thread.sleep(forTimeInterval: delay)
        if let failure { throw failure }
        let printer = try selector.resolve(among: printers)
        lock.withLock { printedHeights.append(payload.pixelHeight) }
        return PrintReceipt(
            printer: printer, bytesSent: payload.data.count, pixelHeight: payload.pixelHeight,
            completionConfirmed: true, statusEvents: [.printComplete], statusBytesHex: "1A 0F 0C",
            batteryPercent: nil, duration: delay
        )
    }
}

/// A running service on a throwaway socket, with the queue on its own thread.
final class ServiceHarness: @unchecked Sendable {
    let endpoint: ServiceEndpoint
    let printer = FakePrinter()
    let queue = PrintJobQueue(idleInterval: 0.05, stallExplanation: { "Test stall." })
    let server: ServiceServer
    private let directory: TestSocketDirectory

    init() throws {
        directory = try TestSocketDirectory()
        endpoint = ServiceEndpoint(socketPath: directory.socketPath())
        let service = PrintService(queue: queue) { [endpoint] in
            ServiceStatus(version: "test", bluetoothAuthorization: "allowed", pendingJobs: 0, socketPath: endpoint.socketPath)
        }
        server = ServiceServer(endpoint: endpoint, handler: service.handler)
        try server.start()
        let thread = Thread { [queue, printer] in queue.run(printer: printer) }
        thread.start()
    }

    func client(timeout: TimeInterval = 10) -> ServiceClient {
        ServiceClient(endpoint: endpoint, timeout: timeout)
    }

    deinit {
        queue.stop()
        server.stop()
        directory.remove()
    }
}

@Suite("Print service", .serialized)
struct ServiceTests {
    @Test("Client mode prints text through the service and gets the receipt back")
    func printText() throws {
        let harness = try ServiceHarness()
        let receipt = try harness.client().print(.text(TextLabel(text: "Studio test")), settings: PrintSettings(), to: .any)
        #expect(receipt.printer.name == "Mr.in_M02")
        #expect(receipt.completionConfirmed)
        #expect(harness.printer.printedHeights.count == 1)
    }

    @Test("Printer failures arrive with their code and message")
    func failurePropagates() throws {
        let harness = try ServiceHarness()
        harness.printer.failure = PrintFailure(.paperOut, "The printer is out of paper.")
        do {
            _ = try harness.client().print(.text(TextLabel(text: "x")), settings: PrintSettings(), to: .any)
            Issue.record("Expected a failure")
        } catch {
            #expect(error == PrintFailure(.paperOut, "The printer is out of paper."))
        }
    }

    @Test("Invalid content fails as invalid_request without reaching the printer")
    func invalidContent() throws {
        let harness = try ServiceHarness()
        do {
            _ = try harness.client().print(.image(ImageLabel(data: Data("nope".utf8))), settings: PrintSettings(), to: .any)
            Issue.record("Expected a failure")
        } catch {
            #expect(error.code == .invalidRequest)
        }
        #expect(harness.printer.printedHeights.isEmpty)
    }

    @Test("Concurrent clients are printed one at a time")
    func serialQueue() async throws {
        let harness = try ServiceHarness()
        harness.printer.delay = 0.2
        let client = harness.client()
        try await withThrowingTaskGroup(of: PrintReceipt.self) { group in
            for index in 0..<3 {
                group.addTask { try client.print(.text(TextLabel(text: "Job \(index)")), settings: PrintSettings(), to: .any) }
            }
            for try await _ in group {}
        }
        #expect(harness.printer.printedHeights.count == 3)
        #expect(harness.printer.maxConcurrent == 1)
    }

    @Test("A job that outlives the deadline returns an error instead of hanging")
    func deadline() throws {
        let harness = try ServiceHarness()
        harness.printer.delay = 6
        let started = Date()
        do {
            _ = try harness.client(timeout: 3).print(.text(TextLabel(text: "slow")), settings: PrintSettings(), to: .any)
            Issue.record("Expected a failure")
        } catch {
            #expect([.bluetoothUnresponsive, .deadlineExceeded].contains(error.code))
            #expect(error.message.contains("Test stall."))
        }
        #expect(Date().timeIntervalSince(started) < 4)
    }

    @Test("Listing and status answer through the socket")
    func listAndStatus() throws {
        let harness = try ServiceHarness()
        #expect(try harness.client().pairedPrinters(matching: .any).map(\.name) == ["Mr.in_M02"])
        #expect(try harness.client().status().version == "test")
    }

    @Test("The socket is only accessible to the owner")
    func socketPermissions() throws {
        let harness = try ServiceHarness()
        var info = stat()
        #expect(stat(harness.endpoint.socketPath, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)
        #expect(stat((harness.endpoint.socketPath as NSString).deletingLastPathComponent, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o700)
    }

    @Test("A second service on the same socket refuses to start")
    func singleInstance() throws {
        let harness = try ServiceHarness()
        let second = ServiceServer(endpoint: harness.endpoint) { _, _ in .status(ServiceStatus(version: "", bluetoothAuthorization: "", pendingJobs: 0, socketPath: "")) }
        #expect(throws: PrintFailure.self) { try second.start() }
    }

    @Test("An unreachable service is an error naming the fix, not a hang")
    func serviceUnavailable() throws {
        let directory = try TestSocketDirectory()
        defer { directory.remove() }
        let client = ServiceClient(endpoint: ServiceEndpoint(socketPath: directory.socketPath("missing")), timeout: 5)
        do {
            _ = try client.status()
            Issue.record("Expected a failure")
        } catch {
            #expect(error.code == .serviceUnavailable)
            #expect(error.message.contains("--direct"))
            #expect(error.message.contains("Login Items"))
        }
    }
}

@Suite("Wire protocol")
struct WireProtocolTests {
    @Test("Requests round-trip, including inline image bytes")
    func requestRoundTrip() throws {
        let requests = [
            ServiceRequest(command: .print(content: .image(ImageLabel(data: Data([0, 1, 2, 255]), zoomToFit: true)), settings: PrintSettings(feed: PaperFeed(dots: 96), darkness: .medium, halftone: .threshold), selector: PrinterSelector(address: "eb-a2-c8-fc-d4-c2")), deadline: 30),
            ServiceRequest(command: .print(content: .text(TextLabel(text: "Hi", alignment: .left, margin: 4)), settings: PrintSettings(feed: PaperFeed(dots: 0), darkness: .medium, halftone: .threshold), selector: .any), deadline: 30),
            ServiceRequest(command: .listPrinters(selector: PrinterSelector(nameSubstring: "M02")), deadline: 5),
            ServiceRequest(command: .status, deadline: 5),
        ]
        for request in requests {
            let line = try WireCoding.encode(request)
            #expect(line.last == 0x0A)
            #expect(!line.dropLast().contains(0x0A))
            #expect(try WireCoding.decode(ServiceRequest.self, from: line.dropLast()) == request)
        }
    }

    @Test("A request from another protocol version gets protocol_error, even when its fields differ")
    func olderClientGetsProtocolError() throws {
        let server = ServiceServer(endpoint: ServiceEndpoint(socketPath: "unused")) { _, _ in
            .status(ServiceStatus(version: "", bluetoothAuthorization: "", pendingJobs: 0, socketPath: ""))
        }
        let v1Print = #"{"protocolVersion":1,"deadline":30,"command":{"type":"print","content":{"kind":"text","text":{"text":"Hi","alignment":"center","margin":10}},"selector":{}}}"#
        guard case let .failed(failure) = server.respond(to: Data(v1Print.utf8)) else {
            Issue.record("Expected a failure")
            return
        }
        #expect(failure.code == .protocolError)
    }

    @Test("Failures encode as ok=false with a stable code")
    func failureShape() throws {
        let line = try WireCoding.encode(ServiceResponse.failed(PrintFailure(.coverOpen, "Close the cover.")))
        let json = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(json["ok"] as? Bool == false)
        #expect((json["error"] as? [String: Any])?["code"] as? String == "cover_open")
    }
}
