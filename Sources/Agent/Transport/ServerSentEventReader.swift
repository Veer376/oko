import Foundation

/// Frames a server-sent event stream byte by byte, so a UTF-8 scalar can span any two chunks.
/// It knows nothing about what a frame means; each wire format's parser interprets the frames.
///
///   "event: a\ndata: {\"x\":1}\n\n"  ->  Frame(name: "a", data: {"x":1})
///   ": heartbeat\n\n"                  ->  nothing (comment)
///   "data: one\ndata: two\n\n"         ->  Frame(name: nil, data: "one\ntwo")
struct ServerSentEventReader {
    struct Frame: Equatable {
        let name: String?
        let data: Data
    }

    private let frameLimit: Int
    private var line = Data()
    private var payload = Data()
    private var eventName: String?
    private var hasData = false
    private var skipLF = false
    private var firstLine = true

    init(frameLimit: Int = 8 * 1024 * 1024) { self.frameLimit = frameLimit }

    /// Returns a frame when `byte` completes one that carries data.
    mutating func append(_ byte: UInt8) throws -> Frame? {
        if skipLF {
            skipLF = false
            if byte == 10 { return nil }
        }
        if byte != 10 && byte != 13 {
            guard line.count < frameLimit - payload.count else { throw ModelError.malformedEvent }
            line.append(byte)
            return nil
        }
        skipLF = byte == 13
        defer { line.removeAll(keepingCapacity: true) }
        let content = firstLine && line.starts(with: [0xEF, 0xBB, 0xBF]) ? line.dropFirst(3) : line[...]
        firstLine = false
        if content.isEmpty { return dispatch() }
        if content.first == 58 { return nil } // SSE comment / heartbeat.
        let colon = content.firstIndex(of: 58) ?? content.endIndex
        var value = content[colon...].dropFirst()
        if value.first == 32 { value = value.dropFirst() }
        switch String(decoding: content[..<colon], as: UTF8.self) {
        case "data":
            if hasData { payload.append(10) }
            payload.append(contentsOf: value)
            hasData = true
        case "event": eventName = String(decoding: value, as: UTF8.self)
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> Frame? {
        defer { payload.removeAll(keepingCapacity: true); eventName = nil; hasData = false }
        guard hasData, !payload.isEmpty else { return nil }
        return Frame(name: eventName, data: payload)
    }
}
