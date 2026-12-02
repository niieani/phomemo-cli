import Foundation
import Testing

@testable import PhomemoCore

@Suite("PrinterStatusParser")
struct PrinterStatusParserTests {
    @Test("Decodes the completion frame observed from an M02 over RFCOMM")
    func completionFrame() {
        var parser = PrinterStatusParser()
        #expect(parser.consume([0x1A, 0x0F, 0x0C]) == [.printComplete])
    }

    @Test("Decodes fault and all-clear frames")
    func faultFrames() {
        var parser = PrinterStatusParser()
        let events = parser.consume([
            0x1A, 0x06, 0x88, 0x1A, 0x06, 0x89,
            0x1A, 0x05, 0x99, 0x1A, 0x05, 0x98,
            0x1A, 0x03, 0xA9, 0x1A, 0x03, 0xA8,
        ])
        #expect(events == [
            .paper(present: false), .paper(present: true),
            .cover(open: true), .cover(open: false),
            .printHead(overheated: true), .printHead(overheated: false),
        ])
    }

    @Test("Decodes the reply sequence from the vivier/phomemo-tools capture")
    func referenceCapture() {
        var parser = PrinterStatusParser()
        let serial = Array("Q001E05C0123".utf8)
        let events = parser.consume([0x1A, 0x04, 0x5A, 0x1A, 0x09, 0x0C, 0x1A, 0x07, 0x01, 0x00, 0x00, 0x1A, 0x08] + serial)
        #expect(events == [.battery(percent: 90), .unrecognised(type: 0x09, value: 0x0C), .firmware("1.0.0")])
    }

    @Test("Frames split across chunks are reassembled")
    func splitFrames() {
        var parser = PrinterStatusParser()
        #expect(parser.consume([0x1A]).isEmpty)
        #expect(parser.consume([0x06]).isEmpty)
        #expect(parser.consume([0x88, 0x1A, 0x07, 0x02]).isEmpty == false)
        #expect(parser.consume([0x00, 0x06]) == [.firmware("2.0.6")])
    }

    @Test("A battery level of 26% (0x1A) is a value, not a new frame")
    func markerByteAsValue() {
        var parser = PrinterStatusParser()
        #expect(parser.consume([0x1A, 0x04, 0x1A, 0x1A, 0x0F, 0x0C]) == [.battery(percent: 26), .printComplete])
    }
}

@Suite("PrintStatusMonitor")
struct PrintStatusMonitorTests {
    @Test("Paper out becomes a paper_out failure")
    func paperOut() {
        var monitor = PrintStatusMonitor()
        monitor.consume([0x1A, 0x06, 0x88])
        #expect(monitor.fault?.code == .paperOut)
        #expect(!monitor.isComplete)
    }

    @Test("Cover open becomes a cover_open failure")
    func coverOpen() {
        var monitor = PrintStatusMonitor()
        monitor.consume([0x1A, 0x05, 0x99])
        #expect(monitor.fault?.code == .coverOpen)
    }

    @Test("Overheating becomes an overheated failure")
    func overheated() {
        var monitor = PrintStatusMonitor()
        monitor.consume([0x1A, 0x03, 0xA9])
        #expect(monitor.fault?.code == .overheated)
    }

    @Test("All-clear answers and completion are not faults")
    func healthyJob() {
        var monitor = PrintStatusMonitor()
        monitor.consume([0x1A, 0x06, 0x89, 0x1A, 0x05, 0x98, 0x1A, 0x04, 0x50])
        monitor.consume([0x1A, 0x0F, 0x0C])
        #expect(monitor.fault == nil)
        #expect(monitor.isComplete)
        #expect(monitor.batteryPercent == 80)
        #expect(monitor.rawBytes.count == 12)
    }

    @Test("Preflight queries stay within the opcodes known to be safe")
    func safeQueries() {
        for query in PrinterStatusQuery.allCases {
            #expect(query.command[0...1] == [0x1F, 0x11])
            #expect(query.rawValue <= 0x14)
        }
    }
}

@Suite("PrintTiming")
struct PrintTimingTests {
    @Test("Small jobs still hold the channel at least 2s and wait at least 8s for completion")
    func floors() {
        let payload = LabelImageEncoder.Payload(data: Data(count: 100), pixelWidth: 384, pixelHeight: 10, originalPixelHeight: 9, blockCount: 1)
        let timing = PrintTiming(for: payload)
        #expect(timing.minimumHold == 2.0 + 100.0 / 2800)
        #expect(timing.completionTimeout == 8)
    }

    @Test("Holds are capped at 20s for pathological payloads")
    func cap() {
        let payload = LabelImageEncoder.Payload(data: Data(count: 2_000_000), pixelWidth: 384, pixelHeight: 40_000, originalPixelHeight: 39_999, blockCount: 157)
        #expect(PrintTiming(for: payload).minimumHold == 20)
    }
}

@Suite("PrinterSelector")
struct PrinterSelectorTests {
    let studio = PrinterDescriptor(name: "Mr.in_M02", address: "eb-a2-c8-fc-d4-c2")
    let headphones = PrinterDescriptor(name: "AirPods", address: "00:11:22:33:44:55")

    @Test("Default selector picks the Phomemo-looking printer")
    func defaultSelector() throws {
        #expect(try PrinterSelector.any.resolve(among: [headphones, studio]) == studio)
    }

    @Test("MAC addresses are normalised")
    func macSelector() throws {
        #expect(studio.address == "EB:A2:C8:FC:D4:C2")
        #expect(try PrinterSelector(address: "eb-a2-c8-fc-d4-c2").resolve(among: [studio]) == studio)
    }

    @Test("No match and several matches are distinct failures")
    func failures() {
        do {
            _ = try PrinterSelector(nameSubstring: "Phomemo-M02").resolve(among: [studio])
            Issue.record("Expected a failure")
        } catch {
            #expect(error.code == .printerNotFound)
        }
        let second = PrinterDescriptor(name: "M02 Pro", address: "AA:BB:CC:DD:EE:FF")
        do {
            _ = try PrinterSelector.any.resolve(among: [studio, second])
            Issue.record("Expected a failure")
        } catch {
            #expect(error.code == .printerAmbiguous)
        }
    }
}
