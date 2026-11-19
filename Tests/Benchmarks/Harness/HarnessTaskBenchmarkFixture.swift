import Foundation
import Synchronization
@testable import Oko

/// An offline stand-in for OpenAI, so the benchmark's plumbing can run without a model.
/// It asks for one command when the newest message names the test folder, and otherwise answers.
enum TaskBenchmarkFixture {
    static let endpoint = URL(string: "https://benchmark-fixture.invalid/v1/responses")!

    struct Authorizer: ModelAuthorizing {
        func authorization() async throws -> ModelAuthorization { .init(endpoint: endpoint, headers: [:]) }
    }

    static var sessionConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTTP.self]
        return configuration
    }

    static let socketConnector: ModelSocketConnector = { _ in Socket() }

    /// The events OpenAI would stream for this request, as JSON messages.
    static func frames(for request: JSONValue) -> [Data] {
        let input = request["input"].array
        let response = "resp_" + UUID().uuidString.lowercased()
        let images = input.flatMap { $0["content"].array }.filter { $0["type"].string == "input_image" }.count
        let tokens = 400 * input.count + 765 * images
        let usage: [String: Any] = ["input_tokens": tokens, "input_tokens_details": ["cached_tokens": input.count > 1 ? tokens / 2 : 0],
                                    "output_tokens": 12, "output_tokens_details": ["reasoning_tokens": 0]]
        let newest = input.last ?? .null
        let asked = newest["content"].array.compactMap { $0["text"].string }.joined()
        let item: [String: Any]
        if newest["role"].string == "user", asked.contains("benchmark-files") {
            item = ["type": "function_call", "id": "fc_" + response, "call_id": "call_" + response, "name": "exec_command",
                    "arguments": #"{"cmd":"ls benchmark-files"}"#, "status": "completed"]
        } else {
            item = ["type": "message", "id": "msg_" + response, "role": "assistant", "phase": "final_answer", "status": "completed",
                    "content": [["type": "output_text", "text": "Fixture answer."]]]
        }
        var events: [[String: Any]] = [["type": "response.created", "response": ["id": response, "status": "in_progress"]]]
        if item["type"] as? String == "message" {
            var added = item; added["content"] = []; added["status"] = "in_progress"
            events += [["type": "response.output_item.added", "output_index": 0, "item": added],
                       ["type": "response.output_text.delta", "output_index": 0, "content_index": 0, "item_id": item["id"]!, "delta": "Fixture answer."]]
        }
        events += [["type": "response.output_item.done", "output_index": 0, "item": item],
                   ["type": "response.completed", "response": ["id": response, "status": "completed", "output": [item], "usage": usage]]]
        return events.map { try! JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
    }

    final class HTTP: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == endpoint.host }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let body = StubModelProtocol.postedBody(request).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } ?? .null
            let stream = frames(for: body).map { "data: " + String(decoding: $0, as: UTF8.self) + "\n\n" }.joined()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(stream.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    /// Answers each `response.create` on the same connection, as the Responses WebSocket does.
    final class Socket: ModelSocketConnection {
        private struct State {
            var queue: [Data] = []
            var waiter: CheckedContinuation<Data, Error>?
            var closed = false
        }
        private let state = Mutex(State())

        func send(_ message: Data) async throws {
            let request = (try? JSONDecoder().decode(JSONValue.self, from: message)) ?? .null
            try state.withLock { state in
                guard !state.closed else { throw URLError(.networkConnectionLost) }
                for frame in frames(for: request) {
                    if let waiter = state.waiter { state.waiter = nil; waiter.resume(returning: frame) } else { state.queue.append(frame) }
                }
            }
        }

        func receive() async throws -> Data {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                    state.withLock { state in
                        if state.closed { continuation.resume(throwing: URLError(.networkConnectionLost)) }
                        else if !state.queue.isEmpty { continuation.resume(returning: state.queue.removeFirst()) }
                        else { state.waiter = continuation }
                    }
                }
            } onCancel: { close() }
        }

        func ping() async throws {
            guard !state.withLock({ $0.closed }) else { throw URLError(.networkConnectionLost) }
        }

        func close() {
            let waiter = state.withLock { state -> CheckedContinuation<Data, Error>? in
                state.closed = true; defer { state.waiter = nil }; return state.waiter
            }
            waiter?.resume(throwing: URLError(.networkConnectionLost))
        }
    }
}
