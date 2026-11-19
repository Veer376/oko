import Foundation

/// Oko's JSON values, shared only with its JavaScriptCore helper. Driver wire
/// payloads, process/window IDs and capture capabilities never cross this seam.
enum ScriptValue: Codable, Sendable, Equatable {
    case object([String: Self]), array([Self]), string(String), number(Double), bool(Bool), null

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .bool(v) }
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
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    var fields: [String: Self]? { if case .object(let value) = self { value } else { nil } }
    var array: [Self]? { if case .array(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
}

enum ScriptOperation: String, Codable, Sendable, CaseIterable {
    case listApps, listWindows, getApp, screenshot, getAXState, query, zoom, sleep
    case click, doubleClick, rightClick, typeText, pressKey, scroll, drag, setValue, selectText, verify, waitFor
    var isInput: Bool {
        switch self {
        case .click, .doubleClick, .rightClick, .typeText, .pressKey, .scroll, .drag, .setValue, .selectText: true
        default: false
        }
    }
    var mayMutate: Bool { isInput || self == .getApp }
}

struct ScriptHostCall: Codable, Sendable {
    let id: Int
    let method: ScriptOperation
    let arguments: [ScriptValue]
    var handle: String? = nil
}

enum ScriptHostCommand: Codable, Sendable {
    case evaluate(cell: UUID, code: String)
    case reply(cell: UUID, call: Int, value: ScriptValue)
}

enum ScriptHostEvent: Codable, Sendable {
    case call(cell: UUID, request: ScriptHostCall)
    case output(cell: UUID, output: ScriptOutput)
    case sleeping(cell: UUID, call: Int)
    case slept(cell: UUID, call: Int, durationMS: Int)
    case finished(cell: UUID, value: ScriptValue, error: ScriptFailure?)
}

enum ScriptOutput: Codable, Sendable, Equatable {
    case text(String)
    case image(ScriptImage)
}

struct ScriptImage: Codable, Sendable, Equatable {
    let data: String
    let width: Int
    let height: Int
    var mimeType: String = "image/png"
    var value: ScriptValue {
        .object(["type": .string("image"), "mimeType": .string(mimeType), "data": .string(data),
                 "width": .number(Double(width)), "height": .number(Double(height))])
    }
}

struct ScriptFailure: Codable, Sendable, Equatable {
    enum Reason: String, Codable, Sendable {
        case unavailable, busy, stopped, timedOut, helperExited, invalidMessage, outputLimit, unawaitedCall, scriptError, cleanupUnconfirmed
    }
    let reason: Reason
    let message: String
    init(_ reason: Reason, message: String? = nil) {
        self.reason = reason
        self.message = message ?? "Computer-use cell \(reason.rawValue). State was lost; take a fresh look before further input."
    }
}

enum ComputerUseEffect: String, Codable, Sendable {
    case confirmed, partial, unverifiable, suspectedNoop = "suspected_noop", refused, unknown
}

struct ComputerUseActionResult: Codable, Sendable, Equatable {
    enum Dispatch: String, Codable, Sendable { case notDispatched, completed, unknown }
    let effect: ComputerUseEffect
    let dispatch: Dispatch
    var route: String?
    var deliveryMode: String?
    var code: String?
    var hint: String?
    var deliveredCount: Int?
    var value: ScriptValue {
        var fields: [String: ScriptValue] = ["effect": .string(effect.rawValue), "dispatch": .string(dispatch.rawValue)]
        if let route { fields["route"] = .string(route) }
        if let deliveryMode { fields["delivery"] = .object(["mode": .string(deliveryMode)]) }
        if let code { fields["code"] = .string(code) }
        if let hint { fields["hint"] = .string(hint) }
        if let deliveredCount { fields["deliveredCount"] = .number(Double(deliveredCount)) }
        return .object(fields)
    }
    static func refused(_ hint: String) -> Self { .init(effect: .refused, dispatch: .notDispatched, hint: hint) }
}

/// Allowlisted diagnostic fields. No code, arguments, output, window title,
/// accessibility content, capability, or arbitrary error belongs here.
struct ComputerUseCallDiagnostic: Codable, Sendable, Equatable {
    let name: ScriptOperation
    let applicationBundleID: String?
    let effect: ComputerUseEffect
    let durationMS: Int
}

struct ComputerUseCallResult: Sendable {
    let value: ScriptValue
    let diagnostic: ComputerUseCallDiagnostic
    var action: ComputerUseActionResult?
}

struct ScriptCellResult: Codable, Sendable, Equatable {
    var value: ScriptValue = .null
    var outputs: [ScriptOutput] = []
    var actions: [ComputerUseActionResult] = []
    var failure: ScriptFailure?
    var stateLost = false
}
