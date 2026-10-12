import Foundation

/// Lossless, Sendable protocol values. No untyped Foundation trees cross actors.
enum CodexJSON: Codable, Sendable, Equatable {
    case object([String: CodexJSON]), array([CodexJSON]), string(String)
    case integer(Int), number(Double), bool(Bool), null

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .integer(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([CodexJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: CodexJSON].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .integer(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    subscript(_ key: String) -> CodexJSON {
        guard case .object(let fields) = self else { return .null }
        return fields[key] ?? .null
    }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var array: [CodexJSON] { if case .array(let value) = self { value } else { [] } }
}

enum CodexRequestID: Codable, Hashable, Sendable {
    case integer(Int), string(String)
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { self = .integer(i) }
        else { self = .string(try c.decode(String.self)) }
    }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .integer(let v): try c.encode(v); case .string(let v): try c.encode(v) }
    }
}

/// App Server omits the jsonrpc header. Unknown fields are harmless.
struct CodexPacket: Codable, Sendable {
    var id: CodexRequestID?
    var method: String?
    var params: CodexJSON?
    var result: CodexJSON?
    var error: CodexJSON?

    init(id: CodexRequestID? = nil, method: String? = nil, params: CodexJSON? = nil,
         result: CodexJSON? = nil, error: CodexJSON? = nil) {
        self.id = id; self.method = method; self.params = params; self.result = result; self.error = error
    }
    private enum CodingKeys: String, CodingKey { case id, method, params, result, error, jsonrpc }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.jsonrpc), try c.decode(String.self, forKey: .jsonrpc) != "2.0" {
            throw CodexAgentError.invalidResponse
        }
        id = try c.decodeIfPresent(CodexRequestID.self, forKey: .id)
        method = try c.decodeIfPresent(String.self, forKey: .method)
        params = c.contains(.params) ? try c.decode(CodexJSON.self, forKey: .params) : nil
        result = c.contains(.result) ? try c.decode(CodexJSON.self, forKey: .result) : nil
        error = c.contains(.error) ? try c.decode(CodexJSON.self, forKey: .error) : nil
    }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id); try c.encodeIfPresent(method, forKey: .method)
        try c.encodeIfPresent(params, forKey: .params); try c.encodeIfPresent(result, forKey: .result)
        try c.encodeIfPresent(error, forKey: .error)
    }

    func framed() throws -> Data {
        var data = try JSONEncoder().encode(self)
        data.append(0x0A)
        return data
    }
}
