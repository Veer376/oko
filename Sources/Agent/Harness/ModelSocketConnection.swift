import Foundation
import Synchronization

/// One open Responses WebSocket, as ModelSocket uses it. Only this file touches
/// Foundation's WebSocket API; tests substitute an in-memory connection.
protocol ModelSocketConnection: AnyObject, Sendable {
    func send(_ message: Data) async throws
    /// The next message from the server. Cancelling the caller closes the connection.
    func receive() async throws -> Data
    func ping() async throws
    func close()
}

/// Opens a connection and returns once the server has accepted the upgrade.
typealias ModelSocketConnector = @Sendable (URLRequest) async throws -> any ModelSocketConnection

final class URLSessionModelSocket: ModelSocketConnection, @unchecked Sendable {
    // URLSessionTask is thread-safe; this wrapper adds no mutable state.
    private let task: URLSessionWebSocketTask

    private init(task: URLSessionWebSocketTask) { self.task = task }

    /// One private session per client: no cookies, caches or stored credentials.
    static func connector(configuration: URLSessionConfiguration = .ephemeral) -> ModelSocketConnector {
        let configuration = configuration.copy() as! URLSessionConfiguration
        // ModelSocket bounds opening, idling and each message; keep URLSession from closing a quiet socket first.
        configuration.timeoutIntervalForRequest = 15 * 60
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        return { request in
            let task = session.webSocketTask(with: request)
            task.maximumMessageSize = 64 * 1024 * 1024
            task.resume()
            let socket = URLSessionModelSocket(task: task)
            // The pong proves the upgrade, and with it the sign-in check, succeeded.
            do { try await socket.ping() } catch { socket.close(); throw error }
            return socket
        }
    }

    func send(_ message: Data) async throws {
        let text = String(decoding: message, as: UTF8.self)
        try await withTaskCancellationHandler { try await task.send(.string(text)) } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            switch try await task.receive() {
            case .string(let text): return Data(text.utf8)
            case .data(let data): return data
            @unknown default: throw ModelError.invalidResponse
            }
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func ping() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                // URLSession can call this handler a second time, with an error, when the connection
                // later aborts. Resuming twice would crash, so only the first call counts.
                let first = FirstCall()
                task.sendPing { error in
                    guard first.claim() else { return }
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func close() { task.cancel(with: .normalClosure, reason: nil) }
}

private final class FirstCall: Sendable {
    private let claimed = Mutex(false)
    /// True only for the first caller.
    func claim() -> Bool { claimed.withLock { claimed in defer { claimed = true }; return !claimed } }
}
