import Foundation
import CoreGraphics
import Darwin

/// Shared by the forwarding CLI and the application. No native UI API lives here.
enum ControlValue: Codable, Equatable, Sendable {
    case object([String: ControlValue]), array([ControlValue]), string(String), number(Double), bool(Bool), null
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([ControlValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: ControlValue].self)) }
    }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    subscript(_ key: String) -> ControlValue { if case .object(let v) = self { v[key] ?? .null } else { .null } }
    var text: String? { if case .string(let v) = self { v } else { nil } }
    var double: Double? { if case .number(let v) = self, v.isFinite { v } else { nil } }
    var int: Int? { guard let v = double, v.rounded() == v else { return nil }; return Int(exactly: v) }
    var flag: Bool { if case .bool(let v) = self { v } else { false } }
    var values: [ControlValue] { if case .array(let v) = self { v } else { [] } }
    static func integer(_ n: some BinaryInteger) -> Self { .number(Double(n)) }
}

struct ComputerControlPolicy: Codable, Equatable, Sendable {
    var foregroundAllowed = false
    var experimentalRouting = false
    var experimentalWindowIdentity = false
    /// Coordinates selected by a model stay gated until the signed-app grounding trial is recorded.
    var visualGroundingEnabled = false
}

struct ControlSession: Codable, Sendable {
    let runID: UUID
    let token: String
    let socketPath: String
}

struct ControlRequest: Codable, Equatable, Sendable {
    let session: ControlSession
    let operationID: UUID
    let command: String
    var arguments: ControlValue = .object([:])
    static func == (a: Self, b: Self) -> Bool {
        a.session.runID == b.session.runID && a.session.token == b.session.token && a.session.socketPath == b.session.socketPath &&
        a.operationID == b.operationID && a.command == b.command && a.arguments == b.arguments
    }
}

struct ControlReply: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable { case refused, running, dispatched, verified, indeterminate }
    var outcome: Outcome
    var code: String
    var message: String
    var mechanism: String = "none"
    var dispatchedUnits = 0
    var data: ControlValue = .object([:])
    static func refused(_ code: String, _ message: String) -> Self { .init(outcome: .refused, code: code, message: message) }
}

struct ControlFailure: Error, Sendable {
    let code: String
    let message: String
    let possibleDispatch: Bool
    init(_ code: String, _ message: String, possibleDispatch: Bool = false) {
        self.code = code; self.message = message; self.possibleDispatch = possibleDispatch
    }
}

/// Geometry is relative to the pixels actually delivered, including crops; never assume a Retina factor.
struct ControlImageGeometry: Codable, Equatable, Sendable {
    let windowBounds: CGRect
    let sourcePixelSize: CGSize
    let cropPixels: CGRect
    let deliveredPixelSize: CGSize
    func screenPoint(x: Double, y: Double) throws -> CGPoint {
        guard x.isFinite, y.isFinite, x >= 0, y >= 0,
              x < deliveredPixelSize.width, y < deliveredPixelSize.height,
              sourcePixelSize.width > 0, sourcePixelSize.height > 0,
              deliveredPixelSize.width > 0, deliveredPixelSize.height > 0,
              cropPixels.width > 0, cropPixels.height > 0,
              CGRect(origin: .zero, size: sourcePixelSize).contains(cropPixels) else {
            throw ControlFailure("invalid_coordinates", "Point or crop is outside the delivered image.")
        }
        return CGPoint(x: windowBounds.minX + (cropPixels.minX + x * cropPixels.width / deliveredPixelSize.width) * windowBounds.width / sourcePixelSize.width,
                       y: windowBounds.minY + (cropPixels.minY + y * cropPixels.height / deliveredPixelSize.height) * windowBounds.height / sourcePixelSize.height)
    }
}

enum ControlSocketIO {
    static let requestLimit = 1_048_576
    static let replyLimit = 8_388_608
    static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw ControlFailure("socket_path", "The control socket path is too long.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in buffer.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }
    static func configure(_ fd: Int32) {
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        var interval = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout.size(ofValue: interval)))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &interval, socklen_t(MemoryLayout.size(ofValue: interval)))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
        var value = try address(path)
        return try withUnsafePointer(to: &value) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
    static func read(_ fd: Int32, limit: Int) throws -> Data {
        var result = Data(), bytes = [UInt8](repeating: 0, count: 4096)
        while result.count <= limit {
            let n = Darwin.read(fd, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw ControlFailure("connection_lost", "Control reply unavailable. Query status with the same operation ID; do not repeat the action.") }
            if let newline = bytes[..<n].firstIndex(of: 10) {
                result.append(contentsOf: bytes[..<newline])
                guard result.count <= limit else { break }
                return result
            }
            result.append(contentsOf: bytes[..<n])
        }
        throw ControlFailure("frame_limit", "Control message exceeds its size limit.")
    }
    static func write(_ data: Data, to fd: Int32) throws {
        var framed = data; framed.append(10)
        try framed.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw ControlFailure("connection_lost", "Control result delivery failed; inspect operation status before retrying.") }
                offset += n
            }
        }
    }
}
