import Foundation

enum NativeDiagnosticLevel: Int, Codable, CaseIterable, Sendable, Comparable {
    case trace, debug, info, warning, error

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var name: String {
        switch self {
        case .trace: "TRACE"
        case .debug: "DEBUG"
        case .info: "INFO"
        case .warning: "WARN"
        case .error: "ERROR"
        }
    }

    static func threshold(debugBuild: Bool, verbose: Bool) -> Self {
        verbose ? .trace : debugBuild ? .debug : .info
    }
}

/// JSON values are explicit so actor callers cannot pass non-Sendable objects or
/// accidentally defer an object's description until after the redaction boundary.
indirect enum NativeDiagnosticValue: Sendable, Equatable, Codable {
    case string(String), integer(Int64), decimal(Double), boolean(Bool)
    case object([String: NativeDiagnosticValue]), array([NativeDiagnosticValue]), null

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let decoded = try? value.decode(Bool.self) { self = .boolean(decoded) }
        else if let decoded = try? value.decode(Int64.self) { self = .integer(decoded) }
        else if let decoded = try? value.decode(Double.self) { self = .decimal(decoded) }
        else if let decoded = try? value.decode(String.self) { self = .string(decoded) }
        else if let decoded = try? value.decode([NativeDiagnosticValue].self) { self = .array(decoded) }
        else { self = .object(try value.decode([String: NativeDiagnosticValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let item): try value.encode(item)
        case .integer(let item): try value.encode(item)
        case .decimal(let item):
            if item.isFinite { try value.encode(item) } else { try value.encode(String(item)) }
        case .boolean(let item): try value.encode(item)
        case .object(let items): try value.encode(items)
        case .array(let items): try value.encode(items)
        case .null: try value.encodeNil()
        }
    }
}

extension NativeDiagnosticValue: ExpressibleByStringLiteral {
    init(stringLiteral value: String) { self = .string(value) }
}

struct NativeDiagnosticEntry: Identifiable, Codable, Equatable, Sendable {
    var version = 1
    let id: UUID
    let timestamp: Date
    let level: NativeDiagnosticLevel
    let source: String
    let event: String
    let attributes: [String: NativeDiagnosticValue]
    let error: String?
    let stack: [String]

    var text: String {
        var result = "\(timestamp.ISO8601Format()) \(level.name) \(source): \(event)"
        if !attributes.isEmpty, let data = try? Self.encoder().encode(attributes),
           let attributes = String(data: data, encoding: .utf8) { result += "\n" + attributes }
        if let error { result += "\n" + error }
        if !stack.isEmpty { result += "\n" + stack.joined(separator: "\n") }
        return result
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

struct NativeDiagnosticFile: Identifiable, Equatable, Sendable {
    let id: String
    let createdAt: Date
    let byteCount: Int64
    let isCurrent: Bool
}

struct NativeDiagnosticPage: Sendable {
    let entries: [NativeDiagnosticEntry]
    let startOffset: UInt64
    let endOffset: UInt64
    var entryOffsets: [UUID: UInt64] = [:]
    var hasEarlier: Bool { startOffset > 0 }
}

struct NativeDiagnosticSnapshot: Sendable {
    let entries: [NativeDiagnosticEntry]
    let persistenceFailed: Bool
}

enum NativeDiagnosticsError: Error, Sendable { case storage, invalidFile }
