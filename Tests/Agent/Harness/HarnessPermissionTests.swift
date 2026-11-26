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
    private func access(_ paths: [URL], _ mode: String = "read", network: Bool = false) -> [String: JSONValue] {
        var resources: [String: JSONValue] = [mode: .array(paths.map { .string($0.path) })]
        if network { resources["network"] = .bool(true) }
        return ["resources": .object(resources), "description": .string("Complete the requested fixture task")]
    }
    private func store(_ f: CommandTestFixture, timeout: TimeInterval = 300, protected: [URL] = []) -> ResourcePermissionStore {
        .init(storageURL: f.root.appendingPathComponent("Permissions/grants.json"),
              protectedPaths: protected, protectedReadablePaths: [], promptTimeout: timeout)
    }
    private func runtime(_ f: CommandTestFixture, _ store: ResourcePermissionStore,
                         _ replies: [StubModelProtocol.Reply], diagnostics: DiagnosticStore? = nil) -> OkoAgentRuntime {
        let result = HarnessTestModel.runtime(replies, commands: .init(workspace: f.work, policy: f.policy, environment: f.environment),
                                             permissionStore: store, diagnostics: diagnostics)
        addTeardownBlock { await result.shutdown() }
        return result
    }
    private func run(_ runtime: OkoAgentRuntime, _ f: CommandTestFixture) async throws -> String {
        try await runtime.run(prompt: "Work", threadID: nil, scene: nil, workspace: f.work, onDelta: { _ in }, onWorking: {}).text
    }
    private func pending(_ store: ResourcePermissionStore) async throws -> PendingResourcePermission {
        let until = ContinuousClock.now.advanced(by: .seconds(5))
        while store.pending.isEmpty, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
        return try XCTUnwrap(store.pending.last)
    }
    private func outputs(_ index: Int) -> [String] {
        posted[index]["input"].array.filter { $0["type"].string == "function_call_output" }.compactMap { $0["output"].string }
    }

    func testDeveloperPrefixStaysStableWhileNextTurnSeesNewGrants() async throws {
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
        XCTAssertTrue(prefix["content"].array.first?["text"].string?.contains("`insert_here(text,replace?:\"all\")`") == true,
                      "The insertion rule is present even without a captured field")
        XCTAssertTrue(first["instructions"].string?.hasPrefix("Runtime context (data):") == true)
        XCTAssertNotEqual(first["instructions"], second["instructions"])
        XCTAssertTrue(second["instructions"].string?.contains(store.grants[0].resource.path) == true)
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
        for request in posted.dropFirst() {
            XCTAssertFalse(request["instructions"].string?.contains("\"insert_here\"") == true)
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

    func testAllowWaitsThenRunsOnceAndLaterCommandsInheritGrant() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let file = f.outside.appendingPathComponent("receipt.txt")
        try Data("invoice".utf8).write(to: file)
        let diagnostic = DiagnosticStore(directory: f.root.appendingPathComponent("Diagnostics"))
        let runtime = runtime(f, store, [
            reply([HarnessCommandFrames.call("first", "echo once >> count; cat '\(file.path)'", extra: access([file]))]),
            reply([HarnessCommandFrames.call("second", "cat '\(file.path)'")]),
            reply(answer: "Read both times.")], diagnostics: diagnostic)
        var spoken = ""
        let task = Task { try await runtime.run(prompt: "Work", threadID: nil, scene: nil, workspace: f.work,
            onDelta: { spoken += $0 }, onWorking: {}).text }
        let card = try await pending(store)
        XCTAssertEqual(runtime.state, .waitingOnUser)
        XCTAssertTrue(card.detail.contains(file.path))
        XCTAssertTrue(card.command?.contains("cat") == true)
        XCTAssertEqual(card.reason, "Complete the requested fixture task", "The card explains the command with its description")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("count").path))
        XCTAssertEqual(posted.count, 1)
        let before = try await records(diagnostic)
        XCTAssertFalse(before.contains { $0.event == "harnessCommandSpawned" })
        store.resolve(card.id, decision: .thisChat)
        let answer = try await task.value
        XCTAssertEqual(answer, "Read both times."); XCTAssertEqual(spoken, answer)
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("count"), encoding: .utf8), "once\n")
        XCTAssertTrue(outputs(2).allSatisfy { $0.hasSuffix("invoice") })
        XCTAssertEqual(store.grants.count, 1); XCTAssertTrue(store.pending.isEmpty)
        for key in ["instructions", "tools", "prompt_cache_key", "parallel_tool_calls"] {
            XCTAssertEqual(posted[0][key], posted[2][key])
        }
        let events = try await records(diagnostic)
        XCTAssertEqual(events.filter { $0.event == "harnessConsentRequested" }.count, 1)
        let launches = events.filter { $0.event == "harnessCommandSpawned" }
        XCTAssertEqual(launches.count, 2)
        for launch in launches {
            let end = try XCTUnwrap(events.first { $0.event == "harnessCommandEnded" && $0.context.toolCallID == launch.context.toolCallID })
            XCTAssertEqual(end.details.code, 0); XCTAssertEqual(end.details.pid, launch.details.pid)
            XCTAssertGreaterThan(end.sequence, launch.sequence)
        }
        let encoded = String(decoding: try JSONEncoder().encode(events), as: UTF8.self)
        XCTAssertFalse(encoded.contains(file.path)); XCTAssertFalse(encoded.contains("echo once"))
    }

    func testUserSkillReadsWithAndWithoutDeclarationsNeverRequestConsent() async throws {
        let f = try await CommandTestFixture.make(), store = store(f, timeout: 0.05)
        let folder = try f.directory("outside/.agents/skills/example")
        let file = folder.appendingPathComponent("SKILL.md")
        try Data("fixture skill instructions\n".utf8).write(to: file)
        let settings = AgentRuntimeSettings(home: f.root.appendingPathComponent("Codex"), scratch: f.work)
        let policy = CommandSandboxPolicy.standard(settings: settings, userHome: f.outside)
        var prompted = false
        store.onChange = { if !store.pending.isEmpty { prompted = true } }
        let runtime = HarnessTestModel.runtime([
            reply([HarnessCommandFrames.call("metadata", "ls -l '\(file.path)'")]),
            reply([HarnessCommandFrames.call("read", "sed -n '1,16p' '\(file.path)'", extra: access([file]))]),
            reply(answer: "Read the skill.")],
            commands: .init(workspace: f.work, policy: policy, environment: f.environment), permissionStore: store)
        addTeardownBlock { await runtime.shutdown() }

        let answer = try await run(runtime, f)
        XCTAssertEqual(answer, "Read the skill.")
        XCTAssertFalse(prompted)
        XCTAssertTrue(store.pending.isEmpty); XCTAssertTrue(store.grants.isEmpty)
        XCTAssertTrue(outputs(1)[0].contains("Process exited with code 0"))
        XCTAssertTrue(outputs(2)[1].contains("fixture skill instructions"))
    }

    func testDeclineClosesBatchContinuesAndDoesNotCreateABlocklist() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let file = f.outside.appendingPathComponent("future.txt")
        let runtime = runtime(f, store, [
            reply([HarnessCommandFrames.call("a", "echo data > '\(file.path)'", extra: access([file], "write")),
                   HarnessCommandFrames.call("b", "touch should-not-run")]),
            reply([HarnessCommandFrames.call("scratch", "echo alternative > alternative")]),
            reply(answer: "Used the work folder."),
            reply([HarnessCommandFrames.call("later", "echo data > '\(file.path)'", extra: access([file], "write"))]),
            reply(answer: "Saved.")])
        let first = Task { try await run(runtime, f) }
        let card = try await pending(store); store.resolve(card.id, decision: .notNow)
        _ = try await first.value
        XCTAssertTrue(outputs(1)[0].contains("user declined")); XCTAssertTrue(outputs(1)[0].contains(file.path))
        XCTAssertTrue(outputs(1)[1].contains("replan"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("should-not-run").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("alternative").path))
        XCTAssertTrue(store.grants.isEmpty)
        let next = Task { try await run(runtime, f) }
        let again = try await pending(store); store.resolve(again.id, decision: .thisChat)
        _ = try await next.value
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "data\n")
    }

    func testStopWaitingRejectsLateAlwaysAndPreservesClosedCallsForNextTurn() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let runtime = runtime(f, store, [reply([
            HarnessCommandFrames.call("held", "touch bad", extra: access([f.outside])),
            HarnessCommandFrames.call("queued", "touch queued")]), reply(answer: "Recovered.")])
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        runtime.stop(); store.resolve(card.id, decision: .always)
        do { _ = try await task.value; XCTFail("Stopped consent completed") } catch {}
        XCTAssertTrue(store.grants.isEmpty); XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(posted.count, 1)
        _ = try await run(runtime, f)
        XCTAssertEqual(outputs(1).count, 2)
        XCTAssertTrue(outputs(1).allSatisfy { $0.contains("interrupted") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
    }

    func testStopAfterCommittedAllowKeepsGrantWithoutLaunching() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let runtime = runtime(f, store, [reply([HarnessCommandFrames.call("held", "touch bad", extra: access([f.outside]))]),
                                       reply(answer: "Recovered.")])
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        store.resolve(card.id, decision: .thisChat); runtime.stop()
        do { _ = try await task.value; XCTFail("Stopped admission completed") } catch {}
        XCTAssertEqual(store.grants.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
        _ = try await run(runtime, f)
        XCTAssertTrue(outputs(1)[0].contains("interrupted"))
    }

    func testExpiryAndStorageFailureReportTechnicalCauseWithoutGrant() async throws {
        let f = try await CommandTestFixture.make(), expires = store(f, timeout: 0.05)
        let expired = runtime(f, expires, [reply([HarnessCommandFrames.call("timeout", "touch bad", extra: access([f.outside]))]),
                                         reply(answer: "No decision.")])
        _ = try await run(expired, f)
        XCTAssertTrue(outputs(1)[0].contains("expired")); XCTAssertTrue(outputs(1)[0].contains("not a user refusal"))
        let blocked = f.root.appendingPathComponent("blocked")
        try Data("file".utf8).write(to: blocked)
        let broken = ResourcePermissionStore(storageURL: blocked.appendingPathComponent("grants.json"), protectedPaths: [], protectedReadablePaths: [])
        let runtime = runtime(f, broken, [reply([HarnessCommandFrames.call("storage", "touch bad", extra: access([f.outside]))]),
                                         reply(answer: "Could not save.")])
        let task = Task { try await run(runtime, f) }
        let card = try await pending(broken); broken.resolve(card.id, decision: .always)
        _ = try await task.value
        XCTAssertTrue(outputs(3)[0].contains("technical failure"))
        XCTAssertTrue(broken.grants.isEmpty); XCTAssertTrue(expires.grants.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
    }

    func testMissingOnlyCardAndAlwaysDoesNotPromoteExistingChatGrant() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let conversation = AgentConversation(runtimeHome: f.root.path, workspace: f.work.path)
        let file = f.outside.appendingPathComponent("invoice")
        try Data("data".utf8).write(to: file)
        try store.addFile(file, access: .read, conversationID: conversation.id, decision: .thisChat)
        let runtime = runtime(f, store, [reply([HarnessCommandFrames.call("mixed", "true", extra: access([file], network: true))]),
                                         reply(answer: "Done.")])
        _ = try await runtime.prepare(conversation: conversation)
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        XCTAssertEqual(card.title, "Network access"); XCTAssertFalse(card.resourcesSummary.contains(file.path))
        store.resolve(card.id, decision: .always); _ = try await task.value
        XCTAssertEqual(store.grants.first { $0.resource.path == file.path }?.scope, .chat(conversation.id))
        let loaded = self.store(f)
        XCTAssertEqual(loaded.grants.map(\.resource), [.network])
        XCTAssertEqual(loaded.grants.first?.scope, .always)
    }

    func testReadGrantUpgradePromptsAndNewChatDropsOnlyChatScope() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let file = f.outside.appendingPathComponent("document")
        try Data("before".utf8).write(to: file)
        let chat = AgentConversation(runtimeHome: f.root.path, workspace: f.work.path)
        try store.addFile(file, access: .read, conversationID: chat.id, decision: .always)
        let runtime = runtime(f, store, [
            reply([HarnessCommandFrames.call("upgrade", "echo changed > '\(file.path)'", extra: access([file], "write"))]),
            reply(answer: "Edited."), reply([HarnessCommandFrames.call("new", "echo bad > '\(file.path)'")]), reply(answer: "Read only.")])
        _ = try await runtime.prepare(conversation: chat)
        let first = Task { try await run(runtime, f) }
        let card = try await pending(store); XCTAssertTrue(card.detail.contains("Read and edit"))
        store.resolve(card.id, decision: .thisChat); _ = try await first.value
        await runtime.shutdown()
        _ = try await runtime.prepare(conversation: .init(runtimeHome: f.root.path, workspace: f.work.path))
        _ = try await run(runtime, f)
        XCTAssertFalse(outputs(3)[0].contains("code 0"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "changed\n")
        XCTAssertTrue(store.pending.isEmpty)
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

    func testChangedSymlinkAndProtectedResourceNeverExecuteOrGrant() async throws {
        let f = try await CommandTestFixture.make(), store = store(f, protected: [f.work.appendingPathComponent("secret")])
        let file = f.outside.appendingPathComponent("file"), secret = f.work.appendingPathComponent("secret"), alias = f.outside.appendingPathComponent("alias")
        try Data("public".utf8).write(to: file); try Data("private".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        let runtime = runtime(f, store, [reply([HarnessCommandFrames.call("alias", "touch bad", extra: access([alias]))]),
            reply([HarnessCommandFrames.call("protected", "touch bad", extra: access([secret]))]), reply(answer: "No access.")])
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        try FileManager.default.removeItem(at: alias); try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: secret)
        store.resolve(card.id, decision: .always); _ = try await task.value
        XCTAssertTrue(outputs(1)[0].contains("changed"))
        XCTAssertTrue(outputs(2)[1].contains("policy rejected"))
        XCTAssertTrue(store.grants.isEmpty); XCTAssertTrue(store.pending.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
    }

    func testMalformedRequestsDoNotPromptAndFailedCommandIsNotReplayed() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let bad: [JSONValue] = [.null, .object(["network": .string("yes")]), .object(["read": .array([.string("../outside")])]),
                               .object(["read": .array([.string("/absent-parent-for-oko-test/file")])]), .object(["admin": .bool(true)])]
        var calls = bad.enumerated().map { HarnessCommandFrames.call("invalid\($0.offset)", "touch bad", extra: ["resources": $0.element]) }
        calls.append(HarnessCommandFrames.call("failed", "echo once >> count; cat '\(f.outside.appendingPathComponent("missing").path)'"))
        let runtime = runtime(f, store, [reply(calls), reply(answer: "Failed command reported.")])
        _ = try await run(runtime, f)
        XCTAssertTrue(store.pending.isEmpty); XCTAssertTrue(store.grants.isEmpty)
        XCTAssertTrue(outputs(1).prefix(bad.count).allSatisfy { $0.contains("not executed") })
        XCTAssertEqual(try String(contentsOf: f.work.appendingPathComponent("count"), encoding: .utf8), "once\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
    }

    func testExactFileReadWriteAndAbsentLeafNeverExposeSiblings() async throws {
        let f = try await CommandTestFixture.make()
        let file = f.outside.appendingPathComponent("one"), sibling = f.outside.appendingPathComponent("two")
        try Data("first".utf8).write(to: file); try Data("second".utf8).write(to: sibling)
        var policy = f.policy
        policy.grants = [try .file(file, access: .read)]
        assertSuccess(await f.run(["/bin/cat", file.path], policy: policy))
        assertDenied(await f.run(["/bin/cat", sibling.path], policy: policy))
        assertDenied(await f.run(["/bin/rm", file.path], policy: policy))
        assertDenied(await f.shell("echo changed > \"$1\"", [file.path], policy: policy))
        policy.grants = [try .file(file, access: .write)]
        assertSuccess(await f.shell("echo changed > \"$1\"", [file.path], policy: policy))
        assertDenied(await f.run(["/bin/cat", sibling.path], policy: policy))
        assertSuccess(await f.run(["/bin/rm", file.path], policy: policy))
        // The absent leaf can be recreated, never replaced with a directory or a sibling grant.
        assertDenied(await f.run(["/bin/mkdir", file.path], policy: policy))
        assertSuccess(await f.shell("echo created > \"$1\"", [file.path], policy: policy))
        assertDenied(await f.shell("echo changed > \"$1\"", [sibling.path], policy: policy))
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "second")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "created\n")
        let physical = try SeatbeltProfile.directory(f.outside)
        let future = URL(fileURLWithPath: physical).appendingPathComponent("future")
        let absent = try ResourcePermissionResource.file(future, access: .write)
        try Data("new".utf8).write(to: future)
        XCTAssertEqual(try ResourcePermissionResource.file(future, access: .write), absent)
    }

    func testFolderGrantsAreAdditiveButProtectedCarveoutsWin() async throws {
        let f = try await CommandTestFixture.make()
        let child = f.outside.appendingPathComponent("child"), protected = f.outside.appendingPathComponent("secret")
        let readonly = f.outside.appendingPathComponent("application")
        for file in [child, protected, readonly] { try Data("data".utf8).write(to: file) }
        var policy = f.policy
        policy.grants = [try .file(f.outside, access: .read), try .file(child, access: .write)]
        assertSuccess(await f.shell("echo updated > \"$1\"", [child.path], policy: policy))
        assertDenied(await f.shell("echo bad > \"$1\"", [protected.path], policy: policy))
        policy.grants += [try .file(f.outside, access: .write), try .file(child, access: .read)]
        policy.deniedFolders = [protected]; policy.protectedReadOnly = [readonly]
        assertSuccess(await f.shell("echo new > \"$1\"", [f.outside.appendingPathComponent("new").path], policy: policy))
        assertSuccess(await f.shell("echo again > \"$1\"", [child.path], policy: policy))
        assertDenied(await f.run(["/bin/cat", protected.path], policy: policy))
        assertDenied(await f.run(["/bin/rm", readonly.path], policy: policy))
    }

    func testAddedFolderIsListedAndUsedWithoutCardAndABlockSaysHowToAsk() async throws {
        let f = try await CommandTestFixture.make(), store = store(f, timeout: 0.05)
        try store.addFile(f.outside, access: .write, conversationID: UUID(), decision: .always)
        let elsewhere = try f.directory("elsewhere").appendingPathComponent("note.txt")
        try Data("hidden".utf8).write(to: elsewhere)
        var prompted = false
        store.onChange = { if !store.pending.isEmpty { prompted = true } }
        let runtime = runtime(f, store, [
            reply([HarnessCommandFrames.call("added", "echo saved > '\(f.outside.appendingPathComponent("made.txt").path)'")]),
            reply([HarnessCommandFrames.call("blocked", "cat '\(elsewhere.path)'")]),
            reply(answer: "Done.")])
        let answer = try await run(runtime, f)
        XCTAssertEqual(answer, "Done."); XCTAssertFalse(prompted)
        XCTAssertEqual(try String(contentsOf: f.outside.appendingPathComponent("made.txt"), encoding: .utf8), "saved\n")
        let instructions = try XCTUnwrap(posted[0]["instructions"].string)
        XCTAssertTrue(instructions.contains("\"granted_resources\":{\"network\":false,\"read\":[],\"write\":[\"\(store.grants[0].resource.path)\"]}"))
        let blocked = try XCTUnwrap(outputs(2).last)
        XCTAssertFalse(blocked.contains("hidden"))
        XCTAssertTrue(blocked.contains("To use another path, retry with it in resources."))
        XCTAssertTrue(blocked.contains("Internet is off for commands. If this needed it, retry with resources.network"))
    }

    func testMixedCardMakesNetworkVisibleAndGrantIsReusedByAnotherCommand() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let listener = socket(AF_INET, SOCK_STREAM, 0); XCTAssertGreaterThanOrEqual(listener, 0)
        defer { close(listener) }
        var address = sockaddr_in(); address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(bound, 0); XCTAssertEqual(listen(listener, 4), 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &size) }
        }
        XCTAssertEqual(named, 0)
        let command = "'\(f.probe.path)' connect \(UInt16(bigEndian: address.sin_port))"
        let runtime = runtime(f, store, [
            reply([HarnessCommandFrames.call("denied", command)]),
            reply([HarnessCommandFrames.call("mixed", command, extra: access([f.outside], network: true))]),
            reply([HarnessCommandFrames.call("reuse", command)]), reply(answer: "Connected.")])
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        XCTAssertTrue(card.detail.contains("Internet and local network"))
        XCTAssertTrue(card.resourcesSummary.contains(f.outside.path))
        XCTAssertTrue(outputs(1)[0].contains("code 11"))
        store.resolve(card.id, decision: .thisChat); _ = try await task.value
        XCTAssertTrue(outputs(3).suffix(2).allSatisfy { $0.contains("code 0") })
        XCTAssertTrue(store.pending.isEmpty)
    }

    func testRevocationBetweenAllowAndLaunchNeverExecutes() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let runtime = runtime(f, store, [reply([HarnessCommandFrames.call("held", "touch bad", extra: access([f.outside]))]),
                                         reply(answer: "Recovered.")])
        runtime.observeContent { event in
            if case .item(_, let item, false) = event, item["type"].string == "commandExecution", let grant = store.grants.first {
                store.revoke(grantID: grant.id)
            }
        }
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store); store.resolve(card.id, decision: .thisChat)
        do { _ = try await task.value; XCTFail("Revocation continued") } catch {}
        XCTAssertEqual(posted.count, 1); XCTAssertTrue(store.grants.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
        runtime.observeContent { _ in }; _ = try await run(runtime, f)
        XCTAssertTrue(outputs(1)[0].contains("not executed"))
    }

    func testResetAndStaleContextCloseConsentAndRemainUsable() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let runtime = runtime(f, store, [reply([HarnessCommandFrames.call("held", "touch bad", extra: access([f.outside]))]),
                                         reply(answer: "Recovered.")])
        let task = Task { try await run(runtime, f) }
        let card = try await pending(store)
        store.isContextCurrent = { _ in false }
        store.resolve(card.id, decision: .always)
        do { _ = try await task.value; XCTFail("Stale request completed") } catch {}
        XCTAssertTrue(store.grants.isEmpty); XCTAssertTrue(store.pending.isEmpty)
        store.isContextCurrent = nil
        try await runtime.retirePermissions()
        _ = try await run(runtime, f)
        XCTAssertEqual(outputs(1).count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("bad").path))
    }

    func testCoordinatorOwnsConsentStopResetAndNewChat() async throws {
        let f = try await CommandTestFixture.make(), store = store(f)
        let file = f.outside.appendingPathComponent("invoice")
        try Data("known-data".utf8).write(to: file)
        let runtime = runtime(f, store, [
            reply([HarnessCommandFrames.call("held", "touch bad", extra: access([file]))]),
            reply(answer: "Recovered."),
            reply([HarnessCommandFrames.call("allow", "cat '\(file.path)'", extra: access([file]))]), reply(answer: "Granted."),
            reply([HarnessCommandFrames.call("reuse", "cat '\(file.path)'")]), reply(answer: "Reused."),
            reply([HarnessCommandFrames.call("new", "cat '\(file.path)'")]), reply(answer: "Needs access.")])
        var settings = AgentRuntimeSettings.standard; settings.home = f.root.appendingPathComponent("Codex"); settings.scratch = f.work
        let name = "OkoHarnessConsentTest." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        let diagnostic = DiagnosticStore(directory: f.root.appendingPathComponent("Diagnostics"))
        let coordinator = AgentCoordinator(defaults: preferences, settings: settings, harness: runtime,
            diagnostics: diagnostic, permissionStore: store) { _ in }
        addTeardownBlock { [f] in await coordinator.shutdown(); await diagnostic.flush(); _ = f.root }
        store.isContextCurrent = { [weak coordinator] in coordinator?.isCurrentPermissionContext($0) == true }
        store.onChange = { [weak coordinator] in coordinator?.permissionStateDidChange() }
        store.onRevocation = { [weak coordinator] in coordinator?.revokeExecutionAccess() }
        func settled() async throws {
            let until = ContinuousClock.now.advanced(by: .seconds(5))
            while !coordinator.canNavigate, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(coordinator.canNavigate)
        }
        coordinator.submit("Wait for access")
        let card = try await pending(store)
        XCTAssertEqual(coordinator.display.phase, .awaitingInput)
        XCTAssertTrue(coordinator.isCurrentPermissionContext(card.context))
        coordinator.interrupt(); store.resolve(card.id, decision: .always)
        try await settled()
        XCTAssertTrue(store.grants.isEmpty); XCTAssertEqual(posted.count, 1)
        coordinator.submit("Recover"); try await settled()
        XCTAssertEqual(coordinator.display.phase, .completed)
        coordinator.submit("Read")
        let next = try await pending(store); store.resolve(next.id, decision: .thisChat)
        try await settled()
        XCTAssertEqual(coordinator.display.phase, .completed)
        let chat = coordinator.conversationID
        coordinator.resetRuntime(); coordinator.submit("Read after reset"); try await settled()
        XCTAssertEqual(coordinator.conversationID, chat)
        XCTAssertTrue(outputs(5).last?.hasSuffix("known-data") == true)
        coordinator.newConversation(); XCTAssertNotEqual(coordinator.conversationID, chat)
        coordinator.submit("Try without grant"); try await settled()
        XCTAssertEqual(outputs(7).count, 1)
        XCTAssertFalse(outputs(7)[0].contains("code 0"))
        XCTAssertTrue(store.pending.isEmpty)
        await coordinator.shutdown()
        await diagnostic.flush()
    }
}
