import Foundation
import XCTest
@testable import Oko

final class VoiceModelDownloadTests: XCTestCase {
    func testCancellationAndNewTransferResumeTheExactSavedPrefix() async throws {
        let fixture = DownloadFixture()
        defer { fixture.remove() }
        let prefix = Data(repeating: 7, count: 1_048_576), suffix = Data(repeating: 9, count: 16)
        let total = Int64(prefix.count + suffix.count)
        let written = expectation(description: "Prefix written to disk")
        fixture.respond { connection in
            connection.reply(status: 200, headers: ["Content-Length": String(total)], data: prefix, finish: false)
        }
        let first = Task {
            try await VoiceModelDownload.download(fixture.url, to: fixture.file, bytes: total, configuration: fixture.configuration) { count in
                if count == prefix.count { written.fulfill() }
            }
        }
        await fulfillment(of: [written], timeout: 5)
        first.cancel()
        do { _ = try await first.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: fixture.file), prefix)
        // A new object/session models relaunch, not just a retained in-memory task.
        fixture.respond { connection in
            XCTAssertEqual(connection.request.value(forHTTPHeaderField: "Range"), "bytes=\(prefix.count)-")
            connection.reply(status: 206, headers: ["Content-Range": "bytes \(prefix.count)-\(total - 1)/\(total)",
                                                   "Content-Length": String(suffix.count)], data: suffix)
        }
        let result = try await VoiceModelDownload.download(fixture.url, to: fixture.file, bytes: total,
                                                           configuration: fixture.configuration) { _ in }
        XCTAssertEqual(try Data(contentsOf: result), prefix + suffix)
    }

    func testServerIgnoringRangeReplacesRatherThanDuplicatesThePrefix() async throws {
        let fixture = DownloadFixture()
        defer { fixture.remove() }
        try Data("old".utf8).write(to: fixture.file)
        let data = Data("new full file".utf8)
        fixture.respond { connection in
            XCTAssertEqual(connection.request.value(forHTTPHeaderField: "Range"), "bytes=3-")
            connection.reply(status: 200, headers: ["Content-Length": String(data.count)], data: data)
        }
        let result = try await VoiceModelDownload.download(fixture.url, to: fixture.file, bytes: Int64(data.count),
                                                           configuration: fixture.configuration) { _ in }
        XCTAssertEqual(try Data(contentsOf: result), data)
    }

    func testWrongRangeCannotAppendToSavedBytes() async throws {
        let fixture = DownloadFixture()
        defer { fixture.remove() }
        let prefix = Data("old".utf8)
        try prefix.write(to: fixture.file)
        fixture.respond { $0.reply(status: 206, headers: ["Content-Range": "bytes 0-5/6"], data: Data("broken".utf8)) }
        do {
            _ = try await VoiceModelDownload.download(fixture.url, to: fixture.file, bytes: 6,
                                                      configuration: fixture.configuration) { _ in }
            XCTFail("Invalid range was accepted")
        } catch { XCTAssertEqual(error as? VoiceModelError, .download) }
        XCTAssertEqual(try Data(contentsOf: fixture.file), prefix)
    }

    func testInvalidFullResponseDoesNotDiscardThePrefix() async throws {
        let fixture = DownloadFixture()
        defer { fixture.remove() }
        let prefix = Data("old".utf8)
        try prefix.write(to: fixture.file)
        fixture.respond { $0.reply(status: 200, headers: ["Content-Length": "3"], data: Data("bad".utf8)) }
        do {
            _ = try await VoiceModelDownload.download(fixture.url, to: fixture.file, bytes: 6,
                                                      configuration: fixture.configuration) { _ in }
            XCTFail("An invalid full response must not replace saved bytes")
        } catch { XCTAssertEqual(error as? VoiceModelError, .download) }
        XCTAssertEqual(try Data(contentsOf: fixture.file), prefix)
    }

    func testOversizedResponseCannotGrowBeyondPinnedSize() async throws {
        let fixture = DownloadFixture()
        defer { fixture.remove() }
        fixture.respond { $0.reply(status: 200, headers: [:], data: Data(repeating: 1, count: 12)) }
        do {
            _ = try await VoiceModelDownload.download(fixture.url, to: fixture.file, bytes: 6,
                                                      configuration: fixture.configuration) { _ in }
            XCTFail("Oversized transfer was accepted")
        } catch { XCTAssertEqual(error as? VoiceModelError, .integrity) }
        XCTAssertLessThanOrEqual(VoiceModelDownload.savedBytes(at: fixture.file, expected: 6), 6)
    }
}

private struct DownloadFixture {
    let url = URL(string: "https://models.example/" + UUID().uuidString)!
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("OkoRange-" + UUID().uuidString)
    var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DownloadProtocol.self]
        return config
    }
    func respond(_ handler: @escaping @Sendable (DownloadProtocol) -> Void) { DownloadProtocol.set(url, handler) }
    func remove() { DownloadProtocol.set(url, nil); try? FileManager.default.removeItem(at: file) }
}

private final class DownloadProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [URL: @Sendable (DownloadProtocol) -> Void] = [:]
    static func set(_ url: URL, _ handler: (@Sendable (DownloadProtocol) -> Void)?) {
        lock.withLock { handlers[url] = handler }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let handler = Self.lock.withLock { Self.handlers[request.url!] }
        handler?(self)
    }
    override func stopLoading() {}
    func reply(status: Int, headers: [String: String], data: Data, finish: Bool = true) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status,
                                                            httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }
}
