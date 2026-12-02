import Foundation
import PhomemoCore

/// Version of the JSON wire protocol spoken over the service socket.
public let serviceProtocolVersion = 2

/// One request per connection: the client writes a single JSON line, the service
/// answers with a single JSON line and closes.
public struct ServiceRequest: Codable, Equatable, Sendable {
    public enum Command: Equatable, Sendable {
        case print(content: LabelContent, settings: PrintSettings, selector: PrinterSelector)
        case listPrinters(selector: PrinterSelector)
        case status
    }

    public var protocolVersion: Int
    /// Seconds the client will wait. The service answers before then, even if the job still runs.
    public var deadline: TimeInterval
    public var command: Command

    public init(command: Command, deadline: TimeInterval, protocolVersion: Int = serviceProtocolVersion) {
        self.protocolVersion = protocolVersion
        self.deadline = deadline
        self.command = command
    }
}

public enum ServiceResponse: Equatable, Sendable {
    case printed(PrintReceipt)
    case printers([PrinterDescriptor])
    case status(ServiceStatus)
    case failed(PrintFailure)
}

public struct ServiceStatus: Codable, Equatable, Sendable {
    public var version: String
    public var protocolVersion: Int
    public var bluetoothAuthorization: String
    public var pendingJobs: Int
    public var socketPath: String

    public init(version: String, protocolVersion: Int = serviceProtocolVersion, bluetoothAuthorization: String, pendingJobs: Int, socketPath: String) {
        self.version = version
        self.protocolVersion = protocolVersion
        self.bluetoothAuthorization = bluetoothAuthorization
        self.pendingJobs = pendingJobs
        self.socketPath = socketPath
    }
}

// MARK: - Codable with a `type` discriminator

extension ServiceRequest.Command: Codable {
    private enum CodingKeys: String, CodingKey { case type, content, settings, selector }
    private enum Kind: String, Codable { case print, listPrinters = "list_printers", status }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .print:
            self = .print(
                content: try container.decode(LabelContent.self, forKey: .content),
                settings: try container.decode(PrintSettings.self, forKey: .settings),
                selector: try container.decodeIfPresent(PrinterSelector.self, forKey: .selector) ?? .any
            )
        case .listPrinters:
            self = .listPrinters(selector: try container.decodeIfPresent(PrinterSelector.self, forKey: .selector) ?? .any)
        case .status:
            self = .status
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .print(content, settings, selector):
            try container.encode(Kind.print, forKey: .type)
            try container.encode(content, forKey: .content)
            try container.encode(settings, forKey: .settings)
            try container.encode(selector, forKey: .selector)
        case let .listPrinters(selector):
            try container.encode(Kind.listPrinters, forKey: .type)
            try container.encode(selector, forKey: .selector)
        case .status:
            try container.encode(Kind.status, forKey: .type)
        }
    }
}

extension ServiceResponse: Codable {
    private enum CodingKeys: String, CodingKey { case ok, receipt, printers, status, error }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(Bool.self, forKey: .ok) == false {
            self = .failed(try container.decode(PrintFailure.self, forKey: .error))
        } else if let receipt = try container.decodeIfPresent(PrintReceipt.self, forKey: .receipt) {
            self = .printed(receipt)
        } else if let printers = try container.decodeIfPresent([PrinterDescriptor].self, forKey: .printers) {
            self = .printers(printers)
        } else {
            self = .status(try container.decode(ServiceStatus.self, forKey: .status))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .printed(receipt):
            try container.encode(true, forKey: .ok)
            try container.encode(receipt, forKey: .receipt)
        case let .printers(printers):
            try container.encode(true, forKey: .ok)
            try container.encode(printers, forKey: .printers)
        case let .status(status):
            try container.encode(true, forKey: .ok)
            try container.encode(status, forKey: .status)
        case let .failed(failure):
            try container.encode(false, forKey: .ok)
            try container.encode(failure, forKey: .error)
        }
    }
}

enum WireCoding {
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

public extension ServiceResponse {
    /// The response as one JSON line, the same shape the service sends over its socket.
    func jsonLine() throws -> Data {
        try WireCoding.encode(self)
    }
}
