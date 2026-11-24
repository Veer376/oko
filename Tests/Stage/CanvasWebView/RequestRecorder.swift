import Foundation
import Network
import QuartzCore

/// A local HTTP endpoint that answers every request with an empty 200 and keeps its request line.
/// Hostile canvases point every outside URL here, so "made no request" is checked, not assumed.
final class RequestRecorder: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "oko.canvas-proof.recorder")
    private let lock = NSLock()
    private var lines: [String] = []

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening; returns the base URL, `http://127.0.0.1:<port>`.
    func start() async throws -> String {
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return "http://127.0.0.1:\(port)"
    }

    var requests: [String] { lock.withLock { lines } }

    func clear() { lock.withLock { lines = [] } }

    func stop() { listener.cancel() }

    /// The request line, or what arrived instead: nothing, or the first bytes in hex (a TLS hello starts 16 03).
    private static func describe(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "(connected, sent nothing)" }
        if let text = String(data: data, encoding: .utf8), let line = text.split(separator: "\r\n").first, line.contains("HTTP/") { return String(line) }
        return "(\(data.count) bytes, not HTTP: \(data.prefix(24).map { String(format: "%02x", $0) }.joined()))"
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            let line = String(format: "%.3f %@", CACurrentMediaTime(), Self.describe(data))
            self?.lock.withLock { self?.lines.append(line) }
            let response = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// Runs a closure at most once, from any thread.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}
