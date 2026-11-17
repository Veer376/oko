import Foundation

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
    var params: JSONValue?
    var result: JSONValue?
    var error: JSONValue?

    init(id: CodexRequestID? = nil, method: String? = nil, params: JSONValue? = nil,
         result: JSONValue? = nil, error: JSONValue? = nil) {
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
        params = c.contains(.params) ? try c.decode(JSONValue.self, forKey: .params) : nil
        result = c.contains(.result) ? try c.decode(JSONValue.self, forKey: .result) : nil
        error = c.contains(.error) ? try c.decode(JSONValue.self, forKey: .error) : nil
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
