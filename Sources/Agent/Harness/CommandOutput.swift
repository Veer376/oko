import Foundation

struct CommandOutput: Sendable {
    let head: Data
    let tail: Data
    let totalBytes: UInt64
    var droppedBytes: UInt64 { totalBytes - UInt64(head.count + tail.count) }
    var text: String {
        if droppedBytes == 0 { return String(decoding: head + tail, as: UTF8.self) }
        return String(decoding: head, as: UTF8.self) + "\n[\(droppedBytes) bytes omitted]\n" + String(decoding: tail, as: UTF8.self)
    }
}

/// Fixed head plus a circular tail; allocation is bounded even during an unending flood.
struct CommandOutputBuffer {
    private let headLimit: Int
    private var head = Data()
    private var tail: [UInt8]
    private var tailCount = 0
    private var next = 0
    private var total: UInt64 = 0

    init(capacity: Int) {
        headLimit = capacity / 2 + capacity % 2
        tail = [UInt8](repeating: 0, count: capacity / 2)
    }

    mutating func append(_ bytes: UnsafeRawBufferPointer) {
        total += UInt64(bytes.count)
        let prefix = min(headLimit - head.count, bytes.count)
        head.append(contentsOf: bytes.prefix(prefix))
        guard !tail.isEmpty else { return }
        for byte in bytes.dropFirst(prefix) {
            tail[next] = byte
            next = (next + 1) % tail.count
            tailCount = min(tailCount + 1, tail.count)
        }
    }

    var output: CommandOutput {
        let ordered = tailCount == tail.count ? Array(tail[next...] + tail[..<next]) : Array(tail.prefix(tailCount))
        return .init(head: head, tail: Data(ordered), totalBytes: total)
    }
}
