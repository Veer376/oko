import AppKit
import Foundation
import Synchronization
import XCTest
@testable import Oko

/// Opt-in: does an answer arrive in pieces, and if not, who held it back?
///
///   OpenAI ──► socket or HTTP ──► ModelSocket / ModelClient ──► OkoAgentRuntime ──► onDelta
///                    │                                                               │
///              arrivals (tap)                                                   delivered
///
/// Both rows use one clock, from the moment the request was sent. Text that waits between the two
/// rows was held by Oko; text that is late in the first row was held by OpenAI. Only times, event
/// types, sizes and the provider's own safety flags are written down, never the text.
///
/// `OKO_STREAM_ARRIVAL_PLAN` is a JSON list of `Case`s, so one build can run any mix.
@MainActor
final class StreamArrivalLiveTests: XCTestCase {
    struct Case: Codable {
        var id: String
        var prompt: String
        var model: String
        var effort = "low"
        var http = false
        var repeats = 1
        /// A conversation file to continue from; every run starts from the same point in it.
        var history: String?
    }

    func testLiveArrival() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_STREAM_ARRIVAL_LIVE"] == "1" else { throw XCTSkip("Opt-in live check of streamed arrival times.") }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_STREAM_ARRIVAL_OUTPUT"]), isDirectory: true)
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(env["OKO_STREAM_ARRIVAL_PLAN"]))))
        let seconds = Double(env["OKO_STREAM_ARRIVAL_SECONDS"] ?? "") ?? 600
        let authorization = ChatGPTAuthorization()
        let lanes = Int(env["OKO_STREAM_ARRIVAL_LANES"] ?? "") ?? 6
        let started = ContinuousClock.now
        // Repeats of different cases alternate, so a run that stops early stays balanced.
        var waiting = (1...max(1, cases.map(\.repeats).max() ?? 1)).flatMap { round in
            cases.filter { round <= $0.repeats }.map { (item: $0, round: round) }
        }[...]
        var rows: [JSONValue] = []
        func save() throws {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(rows).write(to: output.appendingPathComponent("results.json"), options: .atomic)
        }
        do {
            let models = try await authorization.models().map(\.id)
            try JSONEncoder().encode(models).write(to: output.appendingPathComponent("models.json"))
            // Each lane has connections of its own and asks one question at a time, as the app does.
            @MainActor func work() async throws {
                let tap = ArrivalTap()
                let socketClient = ModelClient(authorizer: authorization, socket: ModelSocket(connector: tap.connector))
                let httpClient = ModelClient(authorizer: authorization, configuration: tap.httpConfiguration)
                while started.duration(to: .now) < .seconds(seconds), let next = waiting.popFirst() {
                    rows.append(try await Self.ask(next.item, round: next.round, client: next.item.http ? httpClient : socketClient,
                                                   tap: tap, output: output))
                    try save()
                }
                await socketClient.closeConnection()
            }
            let running = (0..<max(1, lanes)).map { _ in Task { try await work() } }
            for lane in running { try await lane.value }
            await authorization.shutdown()
        } catch {
            await authorization.shutdown()
            throw error
        }
        XCTAssertFalse(rows.isEmpty)
    }

    private static func ask(_ item: Case, round: Int, client: ModelClient, tap: ArrivalTap, output: URL) async throws -> JSONValue {
        var settings = AgentRuntimeSettings.standard; settings.scratch = output.appendingPathComponent("Scratch")
        let root = output.appendingPathComponent("History/\(item.id)-\(round)", isDirectory: true)
        let model = ChatGPTModelSelection(slug: item.model, name: item.model, effort: item.effort)
        let runtime = OkoAgentRuntime(client: client, model: item.model, effort: item.effort,
            commands: .init(settings: settings), skills: .standard, historyStore: ConversationStore(root: root),
            configuration: { _, _ in model },
            hostTools: .init(pasteboard: .init(name: .init("oko-stream-arrival")), opener: OpensNothing(), diagnostics: nil),
            memory: .standard)
        var threadID: String?
        if let source = item.history { threadID = try await resume(source, in: root, runtime: runtime, settings: settings) }
        return await measure(item, round: round, runtime: runtime, threadID: threadID, tap: tap, workspace: settings.scratch)
    }

    /// Puts a copy of a saved conversation where the runtime can reopen it.
    private static func resume(_ source: String, in root: URL, runtime: OkoAgentRuntime, settings: AgentRuntimeSettings) async throws -> String {
        let file = URL(fileURLWithPath: source)
        let day = root.appendingPathComponent("sessions/2026/12/22", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: day.appendingPathComponent(file.lastPathComponent))
        let id = try XCTUnwrap(UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.suffix(36))))
        let threadID = "oko-" + id.uuidString.lowercased()
        _ = try await runtime.prepare(conversation: .init(id: id, threadID: threadID, runtimeHome: settings.home.path,
                                                          workspace: settings.scratch.path))
        return threadID
    }

    private static func measure(_ item: Case, round: Int, runtime: OkoAgentRuntime, threadID: String?, tap: ArrivalTap,
                                workspace: URL) async -> JSONValue {
        tap.reset()
        var delivered: [(at: ContinuousClock.Instant, bytes: Int)] = []
        let asked = ContinuousClock.now
        // Words, and each finished statement of a drawing: everything the runtime passes on while it streams.
        runtime.observeContent { event in
            switch event {
            case .itemDelta(_, _, _, let delta): delivered.append((.now, delta.utf8.count))
            case .block(let block): delivered.append((.now, block.block.body.utf8.count))
            default: break
            }
        }
        var failure: String?, text = ""
        do {
            text = try await runtime.run(prompt: item.prompt, threadID: threadID, scene: nil, workspace: workspace,
                onDelta: { _ in }, onWorking: {}).text
        } catch { failure = String(describing: type(of: error)) }
        let seen = tap.snapshot
        // A tool step sends again; times count from the last request, the one that answers.
        let sent = seen.sent.last ?? asked
        func ms(_ at: ContinuousClock.Instant) -> JSONValue {
            let parts = sent.duration(to: at).components
            return .integer(Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000))
        }
        return .object([
            "case": .string(item.id), "round": .integer(round), "model": .string(item.model), "effort": .string(item.effort),
            "http": .bool(item.http), "at": .string(Date().ISO8601Format()), "requests": .integer(seen.sent.count),
            "failure": failure.map(JSONValue.string) ?? .null, "characters": .integer(text.count),
            "askedMS": ms(asked),
            "arrivals": .array(seen.arrivals.filter { $0.at >= sent }.map { .array([ms($0.at), .string($0.type), .integer($0.bytes)]) }),
            "delivered": .array(delivered.map { .array([ms($0.at), .integer($0.bytes)]) }),
            "flags": .array(seen.flags),
        ])
    }
}

/// A question asked here must never open anything on the Mac it runs on.
private struct OpensNothing: Opening {
    func open(_ target: OpenTarget) async -> OpenResult { .failed }
}

/// Notes when each event reaches Oko, before any of Oko's own code reads it.
private final class ArrivalTap: Sendable {
    struct Arrival: Sendable { let at: ContinuousClock.Instant; let type: String; let bytes: Int }
    struct Seen: Sendable { var sent: [ContinuousClock.Instant] = []; var arrivals: [Arrival] = []; var flags: [JSONValue] = [] }
    private let seen = Mutex(Seen())

    var snapshot: Seen { seen.withLock { $0 } }
    func reset() { seen.withLock { $0 = Seen() } }
    func sent() { seen.withLock { $0.sent.append(.now) } }

    func received(_ data: Data, at: ContinuousClock.Instant) {
        let frame = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
        let type = frame["type"].string ?? "?"
        var flags = Self.safety(frame, path: type)
        // The provider can also say it in a frame of its own.
        if type == "response.metadata", let kind = frame["metadata"]["type"].string {
            flags.append(.array([.string("response.metadata.type"), .string(kind)]))
        }
        seen.withLock {
            $0.arrivals.append(.init(at: at, type: type, bytes: data.count))
            // Said on every frame; keep what is new.
            for flag in flags where !$0.flags.contains(flag) { $0.flags.append(flag) }
        }
    }

    func header(_ response: HTTPURLResponse) {
        let fields = response.allHeaderFields.compactMap { key, value -> JSONValue? in
            guard let name = (key as? String)?.lowercased(), name.contains("safety") else { return nil }
            return .array([.string("header " + name), .string(String(describing: value))])
        }
        seen.withLock { $0.flags += fields }
    }

    /// Values under any key that names a safety state. They are the provider's flags, not content.
    private static func safety(_ value: JSONValue, path: String) -> [JSONValue] {
        switch value {
        case .object(let fields):
            fields.sorted { $0.key < $1.key }.flatMap { key, inner -> [JSONValue] in
                if ["instructions", "input", "output", "tools", "text", "item", "part"].contains(key) { return [] }
                if key.lowercased().contains("safety") { return [.array([.string(path + "." + key), inner])] }
                return safety(inner, path: path + "." + key)
            }
        case .array(let items): items.flatMap { safety($0, path: path) }
        default: []
        }
    }

    var connector: ModelSocketConnector {
        let open = URLSessionModelSocket.connector()
        return { [self] request in TappedSocket(base: try await open(request), tap: self) }
    }

    var httpConfiguration: URLSessionConfiguration {
        let name = UUID().uuidString
        TappedHTTP.taps.withLock { $0[name] = self }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = [TappedHTTP.lane: name]
        configuration.protocolClasses = [TappedHTTP.self]
        return configuration
    }
}

private final class TappedSocket: ModelSocketConnection {
    private let base: any ModelSocketConnection
    private let tap: ArrivalTap
    init(base: any ModelSocketConnection, tap: ArrivalTap) { self.base = base; self.tap = tap }

    func send(_ message: Data) async throws { try await base.send(message); tap.sent() }
    func receive() async throws -> Data {
        let data = try await base.receive()
        tap.received(data, at: .now)
        return data
    }
    func ping() async throws { try await base.ping() }
    func close() { base.close() }
}

/// Passes a request on through a session of its own and notes each server-sent event as its bytes come in.
private final class TappedHTTP: URLProtocol, URLSessionDataDelegate, @unchecked Sendable {
    static let taps = Mutex<[String: ArrivalTap]>([:])
    /// Names the lane a request belongs to; taken off before the request leaves the Mac.
    static let lane = "X-Oko-Arrival-Lane"
    private var tap: ArrivalTap?
    private var inner: URLSession?
    private var reader = ServerSentEventReader()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var copy = request
        let name = copy.value(forHTTPHeaderField: Self.lane) ?? ""
        tap = Self.taps.withLock { $0[name] }
        copy.setValue(nil, forHTTPHeaderField: Self.lane)
        if copy.httpBody == nil, let stream = copy.httpBodyStream {
            stream.open(); defer { stream.close() }
            var body = Data(), buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            copy.httpBodyStream = nil; copy.httpBody = body
        }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        inner = session
        tap?.sent()
        session.dataTask(with: copy).resume()
    }
    override func stopLoading() { inner?.invalidateAndCancel(); inner = nil }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        if let http = response as? HTTPURLResponse { tap?.header(http) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        return .allow
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let now = ContinuousClock.now
        for byte in data { if let frame = try? reader.append(byte) { tap?.received(frame.data, at: now) } }
        client?.urlProtocol(self, didLoad: data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { client?.urlProtocol(self, didFailWithError: error) } else { client?.urlProtocolDidFinishLoading(self) }
    }
}
