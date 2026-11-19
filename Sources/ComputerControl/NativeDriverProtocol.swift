import CryptoKit
import Foundation

/// Wire values stay at the driver boundary; features translate them to Oko types.
enum NativeDriverValue: Codable, Sendable, Equatable {
    case object([String: Self]), array([Self]), string(String)
    case integer(Int), number(Double), bool(Bool), null

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .bool(v) }
        else if let v = try? value.decode(Int.self) { self = .integer(v) }
        else if let v = try? value.decode(Double.self) { self = .number(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode([Self].self) { self = .array(v) }
        else { self = .object(try value.decode([String: Self].self)) }
    }
    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .string(let v): try value.encode(v)
        case .integer(let v): try value.encode(v)
        case .number(let v): try value.encode(v)
        case .bool(let v): try value.encode(v)
        case .null: try value.encodeNil()
        }
    }
    subscript(_ key: String) -> Self {
        guard case .object(let fields) = self else { return .null }
        return fields[key] ?? .null
    }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var array: [Self] { if case .array(let value) = self { value } else { [] } }
    var int: Int? { if case .integer(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    var script: ScriptValue {
        switch self {
        case .object(let v): .object(v.mapValues(\.script))
        case .array(let v): .array(v.map(\.script))
        case .string(let v): .string(v)
        case .integer(let v): .number(Double(v))
        case .number(let v): .number(v)
        case .bool(let v): .bool(v)
        case .null: .null
        }
    }

    /// The pinned driver may put lifecycle receipts in structuredContent or a
    /// JSON text block. Ordinary text is never treated as a lifecycle receipt.
    var toolData: Self {
        if case .object = self["structuredContent"] { return self["structuredContent"] }
        for item in self["content"].array where item["type"] == .string("text") {
            if let text = item["text"].string,
               let parsed = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
               case .object = parsed { return parsed }
        }
        return .null
    }
}

struct NativeDriverFailure: Error, Equatable, Sendable, LocalizedError {
    enum Reason: String, Sendable { case unavailable, invalidRequest, invalidResponse, remoteError, timedOut, cancelled, sessionEnded, cleanupUnconfirmed }
    enum Delivery: String, Sendable { case notDispatched, unknown }
    let reason: Reason
    let delivery: Delivery
    var errorDescription: String? {
        "Computer use: \(reason.rawValue); input \(delivery.rawValue). Take a fresh look before further input."
    }
}

/// A session token also identifies the process generation of every capture.
struct NativeDriverSession: Equatable, Sendable {
    let id: UUID
}

struct NativeDriverConfiguration: Sendable {
    let executable: URL
    var arguments = ["mcp", "--direct"]
    var environment: [String: String]
    var requestTimeout: Duration = .seconds(40)
    var exitTimeout: Duration = .seconds(2)

    init(executable: URL, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.executable = executable
        self.environment = environment.filter { ["HOME", "PATH"].contains($0.key) }
        self.environment["DO_NOT_TRACK"] = "1"
        self.environment["CUA_DRIVER_RS_TELEMETRY_ENABLED"] = "0"
        self.environment["CUA_DRIVER_RS_UPDATE_CHECK"] = "false"
    }

    /// Resolves only Oko's own helper, with the packaging attestation. Never
    /// searches PATH, /Applications, a profile, or a downloaded installation.
    static func bundled(in bundle: URL = Bundle.main.bundleURL) throws -> Self {
        let bundle = bundle.resolvingSymlinksInPath()
        let executable = bundle.appendingPathComponent("Contents/Helpers/cua-driver")
        let record = bundle.appendingPathComponent("Contents/Resources/CuaDriver/manifest.json")
        guard executable.resolvingSymlinksInPath() == executable.standardizedFileURL,
              FileManager.default.isExecutableFile(atPath: executable.path),
              let data = try? Data(contentsOf: record),
              let manifest = try? JSONDecoder().decode(NativeDriverValue.self, from: data),
              manifest["source"]["repository"] == .string("https://github.com/Veer376/cua"),
              let expected = manifest["bundled_binary_sha256"].string,
              let bytes = try? Data(contentsOf: executable, options: .mappedIfSafe),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == expected else {
            throw NativeDriverFailure(reason: .unavailable, delivery: .notDispatched)
        }
        return .init(executable: executable)
    }
}
