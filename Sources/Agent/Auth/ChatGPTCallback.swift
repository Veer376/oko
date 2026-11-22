import Foundation
import Network

/// All mutable state, connections and continuations belong to queue. Never log
/// the callback target: it contains a one-use authorization code.
final class ChatGPTCallback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Oko.ChatGPTCallback")
    private let listener: NWListener
    private let expectedState: String
    private let pair = AsyncThrowingStream<[String: String], Error>.makeStream()
    private var ready: CheckedContinuation<URL, Error>?
    private var timer: DispatchSourceTimer?
    private var connections: [UUID: NWConnection] = [:]
    private var stopped = false
    private var accepted = false
    var callbacks: AsyncThrowingStream<[String: String], Error> { pair.stream }

    init(state: String) throws {
        expectedState = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }
    func start() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard !stopped else { continuation.resume(throwing: CancellationError()); return }
                    ready = continuation
                    listener.stateUpdateHandler = { [weak self] state in
                        guard let self, !stopped else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port,
                                  let url = URL(string: "http://127.0.0.1:\(port.rawValue)/auth/callback") else {
                                finish(ChatGPTAuthError.callback); return
                            }
                            ready?.resume(returning: url); ready = nil
                        case .failed: finish(ChatGPTAuthError.callback)
                        default: break
                        }
                    }
                    listener.newConnectionHandler = { [weak self] in self?.accept($0) }
                    let timeout = DispatchSource.makeTimerSource(queue: queue)
                    timeout.schedule(deadline: .now() + 300)
                    timeout.setEventHandler { [weak self] in self?.finish(ChatGPTAuthError.timedOut) }
                    timer = timeout; timeout.resume()
                    listener.start(queue: queue)
                }
            }
        } onCancel: { self.cancel() }
    }
    func cancel() { queue.async { [self] in finish(CancellationError()) } }

    private func accept(_ connection: NWConnection) {
        guard !stopped, !accepted, connections.count < 8 else { connection.cancel(); return }
        let id = UUID()
        connections[id] = connection
        connection.start(queue: queue)
        receive(connection, id: id, bytes: Data())
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.connections.removeValue(forKey: id)?.cancel()
        }
    }
    private func receive(_ connection: NWConnection, id: UUID, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self, !stopped, connections[id] != nil else { connection.cancel(); return }
            let bytes = bytes + (data ?? Data())
            guard bytes.count <= 16_384, error == nil else { connections.removeValue(forKey: id)?.cancel(); return }
            if bytes.range(of: Data("\r\n\r\n".utf8)) == nil {
                if complete { connections.removeValue(forKey: id)?.cancel() }
                else { receive(connection, id: id, bytes: bytes) }
                return
            }
            let fields = listener.port.flatMap { Self.parse(bytes, port: $0.rawValue, state: expectedState) }
            let valid = fields != nil && !accepted
            if valid { accepted = true }
            let body = valid ? "Sign-in received. Return to Oko to check the result." : "Invalid callback. Return to Oko and try signing in again."
            let response = "HTTP/1.1 \(valid ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
                guard let self else { connection.cancel(); return }
                connections.removeValue(forKey: id)?.cancel()
                if valid, let fields, !stopped { pair.continuation.yield(fields); finish(nil) }
            })
        }
    }

    /// Reject duplicate parameters and foreign Host headers before accepting state.
    static func parse(_ data: Data, port: UInt16, state: String) -> [String: String]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let request = (lines.first ?? "").split(separator: " ")
        guard request.count == 3, request[0] == "GET", request[2] == "HTTP/1.1",
              request[1].hasPrefix("/auth/callback?"),
              let url = URLComponents(string: "http://127.0.0.1:\(port)" + request[1]),
              url.path == "/auth/callback", url.fragment == nil else { return nil }
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard hosts.count == 1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(port)" else { return nil }
        var fields = [String: String]()
        for item in url.queryItems ?? [] {
            guard let value = item.value, fields[item.name] == nil else { return nil }
            fields[item.name] = value
        }
        guard fields["state"] == state else { return nil }
        return fields
    }
    private func finish(_ error: Error?) {
        guard !stopped else { return }
        stopped = true
        ready?.resume(throwing: error ?? ChatGPTAuthError.callback); ready = nil
        timer?.cancel(); timer = nil
        listener.stateUpdateHandler = nil; listener.newConnectionHandler = nil; listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        pair.continuation.finish(throwing: error)
    }
}
