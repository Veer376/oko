import Darwin
import Foundation
import Synchronization
import XCTest
@testable import Oko

@MainActor
final class HarnessPermissionTests: XCTestCase {
    private final class Requests: Sendable { let values = Mutex<[JSONValue]>([]) }
    private let requests = Requests()
    private var posted: [JSONValue] { requests.values.withLock { $0 } }
    private func reply(_ items: [JSONValue] = [], answer: String? = nil) -> StubModelProtocol.Reply {
        .init(body: HarnessCommandFrames.response(items, answer: answer), inspect: { [requests] request in
            let body = try! JSONDecoder().decode(JSONValue.self, from: StubModelProtocol.postedBody(request)!)
            requests.values.withLock { $0.append(body) }
        })
    }
    private func store(_ f: CommandTestFixture, timeout: TimeInterval = 300, protected: [URL] = []) -> ResourcePermissionStore {
        .init(storageURL: f.root.appendingPathComponent("Permissions/grants.json"),
              protectedPaths: protected, protectedReadablePaths: [], promptTimeout: timeout)
    }
    /// Answers from a table keyed by a word in the command, and records what it was shown.
    private final class Reviewer: CommandReviewing {
        let verdicts: [String: CommandVerdict]
        let seen = Mutex<[(words: String, command: String)]>([])
        init(_ verdicts: [String: CommandVerdict]) { self.verdicts = verdicts }
        func review(words: String, command: String, workdir: String, workspace: String, model: String) async -> CommandVerdict {
            seen.withLock { $0.append((words, command)) }
            return verdicts.first { command.contains($0.key) }?.value ?? .run
        }
    }
    private func pending(_ store: ResourcePermissionStore) async throws -> PendingResourcePermission {
        let until = ContinuousClock.now.advanced(by: .seconds(5))
        while store.pending.isEmpty, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
        return try XCTUnwrap(store.pending.last)
    }
    private func runtime(_ f: CommandTestFixture, _ store: ResourcePermissionStore,
                         _ replies: [StubModelProtocol.Reply], diagnostics: DiagnosticStore? = nil,
                         reviewer: (any CommandReviewing)? = nil) -> OkoAgentRuntime {
        let result = HarnessTestModel.runtime(replies, commands: .init(workspace: f.work, environment: f.environment),
                                             permissionStore: store, diagnostics: diagnostics, reviewer: reviewer)
        addTeardownBlock { await result.shutdown() }
        return result
    }
    private func run(_ runtime: OkoAgentRuntime, _ f: CommandTestFixture) async throws -> String {
        try await runtime.run(prompt: "Work", threadID: nil, scene: nil, workspace: f.work, onDelta: { _ in }, onWorking: {}).text
    }
    private func outputs(_ index: Int) -> [String] {
        posted[index]["input"].array.filter { $0["type"].string == "function_call_output" }.compactMap { $0["output"].string }
    }

    func testDeveloperPrefixAndRuntimeContextStayStableAcrossTurns() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let chat = AgentConversation(runtimeHome: f.root.path, workspace: f.work.path)
        let runtime = runtime(f, store, [reply(answer: "First."), reply(answer: "Second.")])
        _ = try await runtime.prepare(conversation: chat)
        _ = try await run(runtime, f)
        try store.addFile(f.outside, access: .read, conversationID: chat.id, decision: .thisChat)
        _ = try await run(runtime, f)
        XCTAssertEqual(posted.count, 2)
        let first = try XCTUnwrap(posted.first), second = try XCTUnwrap(posted.last)
        XCTAssertEqual(first["tools"], .array(HarnessTools.definitions))
        XCTAssertEqual(first["tools"], second["tools"])
        let prefix = try XCTUnwrap(first["input"].array.first)
        XCTAssertEqual(prefix["role"].string, "developer")
        XCTAssertEqual(second["input"].array.first, prefix)
        XCTAssertFalse(prefix["content"].array.first?["text"].string?.contains("insert_here") == true,
                       "The insertion rule is sent only in a turn with a captured field")
        XCTAssertTrue(first["instructions"].string?.hasPrefix("Runtime context (data):") == true)
        XCTAssertEqual(first["instructions"], second["instructions"], "A saved grant is not a runtime fact")
        XCTAssertEqual(second["input"].array.map { $0["role"].string }, ["developer", "user", "assistant", "user"])
        XCTAssertEqual(second["tool_choice"].string, "auto")
        XCTAssertEqual(second["previous_response_id"], .null)
        XCTAssertEqual(second["prompt_cache_options"], .null)
    }

    func testInsertionAvailabilityTracksThisTurnNotHistoricalFocus() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let runtime = runtime(f, store, [reply(answer: "First."), reply(answer: "Second."), reply(answer: "Third.")])
        var context = WindowContextPacket(source: nil, invokedAt: Date())
        context.focusedField = .init(signature: .init(role: "AXTextArea"),
            text: .init(status: "available", text: "Draft", startUTF16: 0),
            selection: .init(status: "caret", startUTF16: 5, lengthUTF16: 0))
        func attachment(_ context: WindowContextPacket) -> AgentAttachment {
            .init(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: context)
        }
        _ = try await runtime.run(prompt: "First", threadID: nil, scene: nil, attachments: [attachment(context)],
            workspace: f.work, onDelta: { _ in }, onWorking: {})
        _ = try await run(runtime, f)
        context.focusedField?.protectedContent = true
        _ = try await runtime.run(prompt: "Third", threadID: nil, scene: nil, attachments: [attachment(context)],
            workspace: f.work, onDelta: { _ in }, onWorking: {})
        XCTAssertTrue(posted[0]["instructions"].string?.contains("\"insert_here\"") == true)
        XCTAssertTrue(posted[0]["instructions"].string?.hasPrefix(try AgentPrompts.focusedField + "\n\nRuntime context (data):") == true,
                      "The field guidance arrives with the field")
        for request in posted.dropFirst() {
            XCTAssertFalse(request["instructions"].string?.contains("insert_here") == true)
            XCTAssertTrue(request["instructions"].string?.hasPrefix("Runtime context (data):") == true)
            XCTAssertEqual(request["input"].array.first, posted[0]["input"].array.first)
        }
    }
    private func records(_ diagnostics: DiagnosticStore) async throws -> [DiagnosticRecord] {
        await diagnostics.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: diagnostics.directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.sorted { $0.sequence < $1.sequence }
    }

    func testCommandsRunAsTheUserWithoutCardsAndResourcesIsNotAnArgument() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let made = f.outside.appendingPathComponent("made")
        let runtime = runtime(f, store, [reply([
            HarnessCommandFrames.call("outside", "printf written > '\(made.path)' && cat '\(made.path)'"),
            // macOS refuses to start set-user-ID programs inside any sandbox, so `ps` shows there is none.
            HarnessCommandFrames.call("ps", "ps -p $$ -o pid= > /dev/null && echo listed"),
            HarnessCommandFrames.call("old", "touch bad", extra: ["resources": .object(["network": .bool(true)])])]),
            reply(answer: "Done.")])
        let text = try await run(runtime, f)
        XCTAssertEqual(text, "Done.")
        XCTAssertTrue(store.pending.isEmpty); XCTAssertTrue(store.grants.isEmpty)
        XCTAssertEqual(try String(contentsOf: made, encoding: .utf8), "written")
        XCTAssertTrue(outputs(1)[0].contains("written")); XCTAssertTrue(outputs(1)[1].contains("listed"))
        XCTAssertTrue(outputs(1)[2].contains("Unsupported exec_command argument"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
        XCTAssertFalse(posted[0]["instructions"].string?.contains("granted_resources") == true)
        let schema = String(decoding: try JSONEncoder().encode(HarnessCommandTool.definition), as: UTF8.self)
        XCTAssertFalse(schema.contains("resources")); XCTAssertFalse(schema.lowercased().contains("sandbox"))
    }

    func testReviewedCommandsRunAskOnceOrAreRefused() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let reviewer = Reviewer(["remove": .ask("Delete the report in Documents?"), "secret": .refuse("It reads a saved login.")])
        let runtime = runtime(f, store, [reply([
            HarnessCommandFrames.call("look", "echo looked > looked"),
            HarnessCommandFrames.call("change", "echo remove > changed"),
            HarnessCommandFrames.call("steal", "echo secret > stolen")]), reply(answer: "Done.")], reviewer: reviewer)
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        XCTAssertEqual(card.question, "Delete the report in Documents?"); XCTAssertEqual(card.title, card.question)
        XCTAssertEqual(card.command, "echo remove > changed"); XCTAssertEqual(card.detail, "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("looked").path), "A read ran without a card")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("changed").path), "A change waits for the answer")
        store.resolve(card.id, decision: .thisChat)
        let text = try await task.value
        XCTAssertEqual(text, "Done.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("changed").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("stolen").path))
        XCTAssertTrue(store.grants.isEmpty, "An answer is for one command; nothing is saved")
        XCTAssertEqual(store.interactions.currentReceipt?.title, "Allowed")
        XCTAssertTrue(outputs(1)[2].contains("refused to run this: It reads a saved login."))
        XCTAssertEqual(reviewer.seen.withLock { $0.map(\.words) }, ["Work", "Work", "Work"], "The reviewer sees the user's words")
        XCTAssertEqual(reviewer.seen.withLock { $0.map(\.command) }.first, "echo looked > looked")
    }

    func testNotNowSkipsTheCommandAndTheRestOfItsBatchAndAGrantNeverAnswersAQuestion() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let reviewer = Reviewer(["remove": .ask("Delete the report in Documents?")])
        let runtime = runtime(f, store, [reply([
            HarnessCommandFrames.call("change", "echo remove > changed"),
            HarnessCommandFrames.call("after", "echo later > after")]), reply(answer: "Left alone.")], reviewer: reviewer)
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        try store.addFile(f.root, access: .write, conversationID: card.context.conversationID, decision: .always)
        XCTAssertEqual(store.pending.map(\.id), [card.id], "A saved folder grant does not answer a question about a command")
        store.resolve(card.id, decision: .notNow)
        let text = try await task.value
        XCTAssertEqual(text, "Left alone.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("changed").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("after").path))
        XCTAssertTrue(outputs(1)[0].contains("said no")); XCTAssertTrue(outputs(1)[1].contains("replan"))
        XCTAssertEqual(store.interactions.currentReceipt?.title, "Not done")
    }

    func testAReplyThatIsNotAVerdictAsksInsteadOfRunning() {
        XCTAssertEqual(ModelCommandReviewer.verdict(#"{"verdict":"run","say":""}"#), .run)
        XCTAssertEqual(ModelCommandReviewer.verdict("Sure.\n{\"verdict\":\"ask\",\"say\":\" Empty the Trash? \"}"), .ask("Empty the Trash?"))
        XCTAssertEqual(ModelCommandReviewer.verdict(#"{"verdict":"ask"}"#), .ask(ModelCommandReviewer.fallback))
        XCTAssertEqual(ModelCommandReviewer.verdict(#"{"verdict":"refuse","say":"It reads a key."}"#), .refuse("It reads a key."))
        for reply in ["", "run", #"{"verdict":"allow"}"#, #"{"say":"ok"}"#, "{not json}"] {
            XCTAssertNil(ModelCommandReviewer.verdict(reply), "No verdict means the caller asks the user")
        }
    }

    func testReviewerThatCannotReachItsModelAsks() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubModelProtocol.self]
        struct Endpoint: ModelAuthorizing {
            let url: URL
            func authorization() throws -> ModelAuthorization { .init(endpoint: url, headers: [:]) }
        }
        func reviewer(_ reply: StubModelProtocol.Reply) -> ModelCommandReviewer {
            .init(client: ModelClient(authorizer: Endpoint(url: StubModelProtocol.register(reply)), configuration: configuration, retry: .disabled))
        }
        func verdict(_ reviewer: ModelCommandReviewer) async -> CommandVerdict {
            await reviewer.review(words: "Tidy up", command: "rm -rf ~/Downloads/old", workdir: "/work", workspace: "/work", model: "fixture")
        }
        let failed = await verdict(reviewer(.init(networkError: .networkConnectionLost)))
        XCTAssertEqual(failed, .ask(ModelCommandReviewer.fallback))
        let posted = Mutex<JSONValue?>(nil)
        let answered = await verdict(reviewer(.init(
            body: HarnessCommandFrames.response(answer: #"{"verdict":"ask","say":"Delete the old folder in Downloads?"}"#),
            inspect: { request in posted.withLock { $0 = try? JSONDecoder().decode(JSONValue.self, from: StubModelProtocol.postedBody(request)!) } })))
        XCTAssertEqual(answered, .ask("Delete the old folder in Downloads?"))
        let body = try XCTUnwrap(posted.withLock { $0 })
        XCTAssertEqual(body["instructions"].string, ModelCommandReviewer.instructions)
        XCTAssertEqual(body["tools"], .null, "The reviewer can only answer")
        let sent = body["input"].array.first?["content"].array.first?["text"].string ?? ""
        XCTAssertTrue(sent.contains("\"request\":\"Tidy up\"")); XCTAssertTrue(sent.contains("rm -rf ~/Downloads/old"))
    }

    func testRevocationDuringExecutionStopsAndKeepsHistoryWithoutContinuation() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let file = f.outside.appendingPathComponent("document")
        try Data("content".utf8).write(to: file)
        let chat = AgentConversation(runtimeHome: f.root.path, workspace: f.work.path)
        try store.addFile(file, access: .read, conversationID: chat.id, decision: .thisChat)
        let diagnostic = DiagnosticStore(directory: f.root.appendingPathComponent("Diagnostics"))
        let runtime = runtime(f, store, [reply([
            HarnessCommandFrames.call("running", "echo started; echo ready > ready; sleep 30; touch bad", extra: ["timeout_ms": .integer(45000)]),
            HarnessCommandFrames.call("queued", "touch queued")]), reply(answer: "Recovered.")], diagnostics: diagnostic)
        _ = try await runtime.prepare(conversation: chat)
        let task = Task { try await run(runtime, f) }
        _ = try await f.waitForFile(f.work.appendingPathComponent("ready"))
        store.revoke(grantID: store.grants[0].id)
        do { _ = try await task.value; XCTFail("Revoked execution continued") } catch {}
        XCTAssertEqual(posted.count, 1); XCTAssertTrue(store.grants.isEmpty)
        _ = try await run(runtime, f)
        XCTAssertTrue(outputs(1)[0].contains("started")); XCTAssertTrue(outputs(1)[0].contains("access changed"))
        XCTAssertTrue(outputs(1)[1].contains("access changed"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
        let events = try await records(diagnostic)
        XCTAssertEqual(events.filter { $0.event == "harnessCommandSpawned" }.count, 1)
        XCTAssertEqual(events.first { $0.event == "harnessCommandEnded" }?.details.outcome, .cancelled)
    }
}
