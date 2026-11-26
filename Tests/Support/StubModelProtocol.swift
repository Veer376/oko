import Foundation
import Synchronization

final class StubModelProtocol: URLProtocol, @unchecked Sendable {
    struct Handle: Sendable {
        fileprivate let owner: StubModelProtocol
        func send(_ data: Data) { owner.send(data) }
        func finish() { owner.finish() }
        func fail(with code: URLError.Code) { owner.fail(with: code) }
    }

    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var sendHeaders = true
        var networkError: URLError.Code?
        var keepOpen = false
        var inspect: (@Sendable (URLRequest) -> Void)? = nil
        var onStart: (@Sendable (Handle) -> Void)? = nil
        var onStop: (@Sendable () -> Void)? = nil
    }

    private static let replies = Mutex<[URL: Reply]>([:])
    private let stopped = Mutex<(@Sendable () -> Void)?>(nil)

    static func postedBody(_ request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data(), bytes = [UInt8](repeating: 0, count: 2048)
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            guard count > 0 else { return count == 0 ? data : nil }
            data.append(contentsOf: bytes.prefix(count))
        }
    }

    static func register(_ reply: Reply) -> URL {
        let url = URL(string: "https://model.invalid/\(UUID())")!
        replies.withLock { $0[url] = reply }
        return url
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "model.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let reply = Self.replies.withLock({ $0.removeValue(forKey: url) }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        stopped.withLock { $0 = reply.onStop }
        reply.inspect?(request)
        reply.onStart?(Handle(owner: self))
        if let code = reply.networkError {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        if reply.sendHeaders {
            let headers = ["Content-Type": reply.status == 200 ? "text/event-stream; charset=utf-8" : "application/json"]
                .merging(reply.headers) { _, provided in provided }
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        if !reply.body.isEmpty { client?.urlProtocol(self, didLoad: reply.body) }
        if !reply.keepOpen { client?.urlProtocolDidFinishLoading(self) }
    }

    func send(_ data: Data) { client?.urlProtocol(self, didLoad: data) }
    func finish() { client?.urlProtocolDidFinishLoading(self) }
    func fail(with code: URLError.Code) { client?.urlProtocol(self, didFailWithError: URLError(code)) }

    override func stopLoading() {
        let callback = stopped.withLock { value in let callback = value; value = nil; return callback }
        callback?()
    }
}
