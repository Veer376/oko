import Foundation
import Synchronization
import XCTest
@testable import Oko

final class ConversationStoreTests: XCTestCase {
    private func makeTempRoot() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OkoHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testRoundTripMultiTurnToolsBlocksAndZeroInlineBase64() async throws {
        let root = try makeTempRoot()
        let store = ConversationStore(root: root)
        let id = UUID()
        let threadID = "oko-\(id.uuidString.lowercased())"
        let created = Date(timeIntervalSince1970: 1_763_720_000)

        let fileURL = try await store.ensureThread(meta: ThreadMetaPayload(
            id: id, threadID: threadID, createdAt: created,
            workspace: "/tmp/scratch", model: "gpt-6-luna", effort: "low",
            accountID: "acct-1", appVersion: "1.0"
        ))

        // Turn 1 with both a captured screenshot and a user attachment image
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03, 0x04])
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01])
        let turn1Input: JSONValue = .object([
            "type": .string("message"),
            "role": .string("user"),
            "content": .array([
                .object(["type": .string("input_text"), "text": .string("Check this screenshot")]),
                .object(["type": .string("input_image"), "detail": .string("auto"),
                         "image_url": .string("data:image/jpeg;base64," + fakeJPEG.base64EncodedString())]),
                .object(["type": .string("input_image"), "detail": .string("auto"),
                         "image_url": .string("data:image/png;base64," + fakePNG.base64EncodedString())])
            ])
        ])
        let userRow1 = AgentTimelineItem(
            id: "turn-1:user", turnID: "turn-1", itemID: "user", kind: .user,
            title: "You", text: "Check this screenshot", status: "completed", workspace: "/tmp/scratch"
        )
        try await store.appendTurnStarted(
            TurnStartedPayload(turnID: "turn-1", model: "gpt-6-luna", effort: "low", workspace: "/tmp/scratch", startedAt: created),
            conversationID: id
        )
        try await store.appendUserMessage(
            turnID: "turn-1", itemID: "user", text: "Check this screenshot",
            skills: [], attachments: [], modelInput: turn1Input,
            capturedPartIndices: [1], timelineItem: userRow1, conversationID: id
        )

        // Model calls a tool, then answers with an oko block
        let funcCall: JSONValue = .object([
            "type": .string("function_call"),
            "id": .string("fc_1"),
            "call_id": .string("call_1"),
            "name": .string("exec_command"),
            "arguments": .string("{\"cmd\":\"echo hi\"}")
        ])
        try await store.appendModelItems(turnID: "turn-1", rawItems: [funcCall], timelineItems: [], conversationID: id)

        let toolOut: JSONValue = .object([
            "type": .string("function_call_output"),
            "call_id": .string("call_1"),
            "output": .string("hi\n")
        ])
        let toolRow = AgentTimelineItem(
            id: "turn-1:call_1", turnID: "turn-1", itemID: "call_1", kind: .tool,
            title: "echo hi", text: "hi\n", status: "completed", workspace: "/tmp/scratch",
            tool: AgentToolDetails(family: "commandExecution", cwd: "/tmp/scratch", exitCode: 0, durationMS: 12)
        )
        try await store.appendToolOutput(
            turnID: "turn-1", callID: "call_1", toolName: "exec_command",
            rawOutput: toolOut, timelineItem: toolRow, conversationID: id
        )

        let assistantMsg: JSONValue = .object([
            "type": .string("message"),
            "id": .string("msg_1"),
            "role": .string("assistant"),
            "content": .array([.object(["type": .string("output_text"), "text": .string("Done!")])])
        ])
        let assistantRow = AgentTimelineItem(
            id: "turn-1:msg_1", turnID: "turn-1", itemID: "msg_1", kind: .assistant,
            title: AppBrand.displayName, text: "Done!", status: "completed", workspace: "/tmp/scratch",
            blocks: [OkoBlock(body: "copy_to_clipboard(text: \"copied\")", closed: true)],
            actions: [HostActionOutcome(kind: .copyToClipboard, state: .done, message: "Copied")]
        )
        try await store.appendModelItems(turnID: "turn-1", rawItems: [assistantMsg], timelineItems: [assistantRow], conversationID: id)
        try await store.appendTurnEnded(
            TurnEndedPayload(turnID: "turn-1", status: "completed", finalText: "Done!", error: nil,
                             completedAt: created.addingTimeInterval(2), durationMS: 2000),
            conversationID: id
        )

        // Turn 2 (text-only) so turn 1's captured screenshot becomes an earlier screenshot
        let turn2Input: JSONValue = .object([
            "type": .string("message"),
            "role": .string("user"),
            "content": .array([.object(["type": .string("input_text"), "text": .string("Follow-up")])])
        ])
        let userRow2 = AgentTimelineItem(
            id: "turn-2:user", turnID: "turn-2", itemID: "user", kind: .user,
            title: "You", text: "Follow-up", status: "completed", workspace: "/tmp/scratch"
        )
        try await store.appendTurnStarted(
            TurnStartedPayload(turnID: "turn-2", model: "gpt-6-luna", effort: "low", workspace: "/tmp/scratch", startedAt: created.addingTimeInterval(5)),
            conversationID: id
        )
        try await store.appendUserMessage(
            turnID: "turn-2", itemID: "user", text: "Follow-up",
            skills: [], attachments: [], modelInput: turn2Input,
            capturedPartIndices: [], timelineItem: userRow2, conversationID: id
        )
        try await store.appendTurnEnded(
            TurnEndedPayload(turnID: "turn-2", status: "completed", finalText: "Sure", error: nil,
                             completedAt: created.addingTimeInterval(6), durationMS: 1000),
            conversationID: id
        )

        // Assert zero inline base64 in JSONL file
        let rawText = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(rawText.contains("data:image/"), "JSONL must never contain inline base64 images")
        XCTAssertTrue(rawText.contains(MediaRef.typeTag))

        // Verify POSIX permissions (0o700 on History, 0o600 on JSONL & index.json)
        let indexPath = await store.indexURL.path
        let dirMode = (try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? NSNumber)?.intValue
        let fileMode = (try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? NSNumber)?.intValue
        let indexMode = (try FileManager.default.attributesOfItem(atPath: indexPath)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(dirMode, 0o700)
        XCTAssertEqual(fileMode, 0o600)
        XCTAssertEqual(indexMode, 0o600)

        // Reload in a brand-new ConversationStore instance
        let reloadedStore = ConversationStore(root: root)
        let summaries = await reloadedStore.listSummaries()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].id, id)
        XCTAssertEqual(summaries[0].title, "Check this screenshot")
        XCTAssertEqual(summaries[0].turnCount, 2)

        let loaded = try await reloadedStore.load(conversationID: id)
        XCTAssertEqual(loaded.callIDs, ["call_1"])
        XCTAssertEqual(loaded.turns.count, 2)
        XCTAssertEqual(loaded.timeline.count, 4) // user1, tool1, assistant1, user2
        XCTAssertEqual(loaded.timeline[2].blocks.first?.body, "copy_to_clipboard(text: \"copied\")")
        XCTAssertEqual(loaded.timeline[2].actions.first?.message, "Copied")

        // Verify turn 1's captured screenshot was projected to [Earlier screenshot removed], while user attachment PNG survived!
        let reqItems = loaded.history.requestItems
        let turn1Content = reqItems[0]["content"].array
        XCTAssertEqual(turn1Content[1]["type"].string, "input_text")
        XCTAssertEqual(turn1Content[1]["text"].string, "[Earlier screenshot removed]")
        XCTAssertEqual(turn1Content[2]["type"].string, "input_image")
        XCTAssertTrue(turn1Content[2]["image_url"].string?.hasPrefix("data:image/png;base64,") == true)
    }

    func testCrashRecoveryTruncatedTailAndDanglingToolCall() async throws {
        let root = try makeTempRoot()
        let store = ConversationStore(root: root)
        let id = UUID()
        let fileURL = try await store.ensureThread(meta: ThreadMetaPayload(
            id: id, threadID: "oko-\(id.uuidString.lowercased())", createdAt: Date(),
            workspace: "/tmp/scratch", model: "gpt-6-luna", effort: "low"
        ))
        try await store.appendTurnStarted(
            TurnStartedPayload(turnID: "t1", model: "gpt-6-luna", effort: "low", workspace: "/tmp/scratch", startedAt: Date()),
            conversationID: id
        )
        let funcCall: JSONValue = .object([
            "type": .string("function_call"), "id": .string("fc_crash"),
            "call_id": .string("call_dangling"), "name": .string("exec_command"), "arguments": .string("{}")
        ])
        try await store.appendModelItems(turnID: "t1", rawItems: [funcCall], timelineItems: [], conversationID: id)

        // Simulate hard crash mid-write (partial JSON line without trailing newline)
        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.seekToEnd()
        handle.write(Data("{\"v\":1,\"ordinal\":99,\"ts\":\"2026-11-21T00:00:00Z\",\"type\":\"tool_out".utf8))
        try handle.close()

        let reloaded = ConversationStore(root: root)
        let loaded = try await reloaded.load(conversationID: id)
        XCTAssertTrue(loaded.repairedTruncatedTail)
        XCTAssertEqual(loaded.recoveredDanglingCalls, 1)
        XCTAssertTrue(loaded.timeline.contains { $0.kind == .notice && $0.status == "interrupted" })

        // Verify synthetic function_call_output was appended for call_dangling
        let outputs = loaded.history.requestItems.filter { $0["type"].string == "function_call_output" }
        XCTAssertEqual(outputs.count, 1)
        XCTAssertEqual(outputs[0]["call_id"].string, "call_dangling")
        XCTAssertEqual(outputs[0]["output"].string, "Interrupted before completion.")
    }

    func testCorruptLineZeroRecoversUUIDFromFilenameAndRebuildsIndex() async throws {
        let root = try makeTempRoot()
        let id = UUID()
        let sessions = root.appendingPathComponent("sessions/2026/11/21", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appendingPathComponent("thread-2026-11-21T10-00-00-\(id.uuidString.lowercased()).jsonl")
        let corruptFirstLine = "{CORRUPT_META_LINE\n"
        try Data(corruptFirstLine.utf8).write(to: file)

        let store = ConversationStore(root: root)
        let summaries = await store.listSummaries()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].id, id)

        let loaded = try await store.load(conversationID: id)
        XCTAssertEqual(loaded.meta.id, id)
        XCTAssertEqual(loaded.meta.threadID, "oko-\(id.uuidString.lowercased())")
    }

    func testUnknownRecordTypeAdvancesOrdinalStrictly() async throws {
        let root = try makeTempRoot()
        let store = ConversationStore(root: root)
        let id = UUID()
        let fileURL = try await store.ensureThread(meta: ThreadMetaPayload(
            id: id, threadID: "oko-\(id.uuidString.lowercased())", createdAt: Date(),
            workspace: "/tmp/scratch", model: "gpt-6-luna", effort: "low"
        ))

        // Append a future unknown record type with ordinal 42
        let futureLine = "{\"v\":1,\"ordinal\":42,\"ts\":\"2026-11-21T10:00:00Z\",\"type\":\"future_custom_event\",\"payload\":{\"x\":1}}\n"
        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.seekToEnd()
        handle.write(Data(futureLine.utf8))
        try handle.close()

        let reloaded = ConversationStore(root: root)
        let loaded = try await reloaded.load(conversationID: id)
        XCTAssertEqual(loaded.nextOrdinal, 43)

        // Appending a new record must use ordinal 43 (never reuse 42 or 1)
        try await reloaded.appendThreadSettings(ThreadSettingsPayload(model: "gpt-6-sol", effort: "high", title: "Renamed"), conversationID: id)
        let lines = try String(contentsOf: fileURL, encoding: .utf8).split(separator: "\n")
        let lastJSON = try JSONDecoder().decode(JSONValue.self, from: Data(lines.last!.utf8))
        XCTAssertEqual(lastJSON["ordinal"], .integer(43))
    }

    func testSanitizerNulBytesAnd64KiBToolOutputTruncation() async throws {
        let root = try makeTempRoot()
        let store = ConversationStore(root: root)
        let id = UUID()
        _ = try await store.ensureThread(meta: ThreadMetaPayload(
            id: id, threadID: "oko-\(id.uuidString.lowercased())", createdAt: Date(),
            workspace: "/tmp/scratch", model: "gpt-6-luna", effort: "low"
        ))
        let huge = "abc\u{0000}\u{0007}def" + String(repeating: "x", count: 80_000)
        try await store.appendToolOutput(
            turnID: "t1", callID: "c1", toolName: "exec_command",
            rawOutput: .object(["type": .string("function_call_output"), "call_id": .string("c1"), "output": .string(huge)]),
            timelineItem: nil, conversationID: id
        )
        let loaded = try await ConversationStore(root: root).load(conversationID: id)
        let storedOutput = try XCTUnwrap(loaded.history.requestItems.first?["output"].string)
        XCTAssertFalse(storedOutput.contains("\u{0000}"))
        XCTAssertFalse(storedOutput.contains("\u{0007}"))
        XCTAssertTrue(storedOutput.contains("\u{FFFD}"))
        XCTAssertTrue(storedOutput.hasSuffix("\n[Truncated]"))
        XCTAssertLessThanOrEqual(storedOutput.utf8.count, ConversationTextSanitizer.maxToolOutputBytes + 32)
    }

    func testDeleteRemovesThreadAndPrunesUnreferencedMedia() async throws {
        let root = try makeTempRoot()
        let store = ConversationStore(root: root)
        let id = UUID()
        let fileURL = try await store.ensureThread(meta: ThreadMetaPayload(
            id: id, threadID: "oko-\(id.uuidString.lowercased())", createdAt: Date(),
            workspace: "/tmp/scratch", model: "gpt-6-luna", effort: "low"
        ))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x42])
        let input: JSONValue = .object([
            "type": .string("message"), "role": .string("user"),
            "content": .array([.object(["type": .string("input_image"),
                                        "image_url": .string("data:image/png;base64," + png.base64EncodedString())])])
        ])
        let row = AgentTimelineItem(id: "t1:user", turnID: "t1", itemID: "user", kind: .user, text: "img")
        try await store.appendUserMessage(turnID: "t1", itemID: "user", text: "img", skills: [], attachments: [],
                                          modelInput: input, capturedPartIndices: [], timelineItem: row, conversationID: id)
        let mediaDir = root.appendingPathComponent("media", isDirectory: true)
        XCTAssertEqual((try FileManager.default.contentsOfDirectory(atPath: mediaDir.path)).count, 1)

        try await store.delete(conversationID: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        let summaries = await store.listSummaries()
        XCTAssertTrue(summaries.isEmpty)
        XCTAssertEqual((try FileManager.default.contentsOfDirectory(atPath: mediaDir.path)).count, 0)
    }

    @MainActor
    func testIdleConversationSwitchDoesNotRetireWarmHarnessRuntime() async throws {
        let root = try makeTempRoot()
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        let scratch = root.appendingPathComponent("Scratch", isDirectory: true)
        let diagDir = root.appendingPathComponent("Diag", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Harness"), scratch: scratch)
        let diagnostics = DiagnosticStore(directory: diagDir)

        let replies = [
            StubModelProtocol.Reply(body: Self.sseMessage(id: "a1", text: "Reply A1")),
            StubModelProtocol.Reply(body: Self.sseMessage(id: "b1", text: "Reply B1")),
            StubModelProtocol.Reply(body: Self.sseMessage(id: "a2", text: "Reply A2"))
        ]
        let runtime = HarnessTestModel.runtime(replies, commands: .init(settings: settings),
                                               diagnostics: diagnostics,
                                               historyStore: ConversationStore(root: historyRoot))
        let coord = AgentCoordinator(defaults: UserDefaults(suiteName: "switch-\(UUID())")!, settings: settings,
                                     harness: runtime, diagnostics: diagnostics) { _ in }

        let chatA = coord.conversationID
        coord.submit("Turn A1")
        for _ in 0..<200 { if coord.display.phase == .completed || coord.display.phase == .failed { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(coord.display.phase, .completed)

        // Switch to new chat B and run a turn
        coord.newConversation()
        let chatB = coord.conversationID
        XCTAssertNotEqual(chatA, chatB)
        coord.submit("Turn B1")
        for _ in 0..<200 { if coord.display.phase == .completed || coord.display.phase == .failed { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(coord.display.phase, .completed)

        // Switch back to chat A and run Turn A2
        XCTAssertTrue(coord.selectChat(chatA))
        for _ in 0..<200 { if !coord.timeline.isLoading && coord.timeline.items.count >= 2 { break }; try? await Task.sleep(for: .milliseconds(10)) }
        coord.submit("Turn A2")
        for _ in 0..<200 { if coord.display.phase == .completed || coord.display.phase == .failed { break }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(coord.display.phase, .completed)
        XCTAssertEqual(coord.display.answer, "Reply A2")

        await diagnostics.flush()
        let files = (try? FileManager.default.contentsOfDirectory(at: diagDir, includingPropertiesForKeys: nil)) ?? []
        let allLogs = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        XCTAssertFalse(allLogs.contains("\"runtimeRetired\""), "Idle newConversation/selectChat must not retire OkoAgentRuntime or close its warm WebSocket")
        await coord.shutdown()
    }

    private static func sseMessage(id: String, text: String) -> Data {
        ModelStreamParserTests.sse(
            #"{"type":"response.created","response":{"id":"resp_\#(id)"}}"#,
            #"{"type":"response.output_item.added","item":{"id":"\#(id)","type":"message","role":"assistant","phase":"final_answer","content":[]}}"#,
            #"{"type":"response.output_text.delta","item_id":"\#(id)","delta":"\#(text)"}"#,
            #"{"type":"response.output_item.done","item":{"id":"\#(id)","type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"\#(text)"}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_\#(id)","usage":{"input_tokens":100,"input_tokens_details":{"cached_tokens":0},"output_tokens":10,"output_tokens_details":{"reasoning_tokens":0}}}}"#
        )
    }

    @MainActor
    func testOkoAgentRuntimeAndCoordinatorPersistAndResumeAcrossRestart() async throws {
        let root = try makeTempRoot()
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        let scratch = root.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Harness"), scratch: scratch)

        // Session 1: complete turn 1 with a stubbed model reply
        let reply1 = StubModelProtocol.Reply(body: Self.sseMessage(id: "m1", text: "Hello from turn one"))
        let runtime1 = HarnessTestModel.runtime([reply1], commands: .init(settings: settings),
                                                historyStore: ConversationStore(root: historyRoot))
        let coord1 = AgentCoordinator(defaults: UserDefaults(suiteName: "hist-\(UUID())")!, settings: settings, harness: runtime1) { _ in }
        let savedID = coord1.conversationID
        coord1.submit("Remember my favorite color is cobalt")
        for _ in 0..<200 {
            if coord1.display.phase == .completed || coord1.display.phase == .failed { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(coord1.display.phase, .completed, "Turn 1 failed: \(coord1.display.error ?? "none")")
        XCTAssertEqual(coord1.display.answer, "Hello from turn one")
        await coord1.shutdown()

        // Session 2: brand-new runtime + coordinator against same History/ root (simulates app restart)
        let capturedBodies = Mutex<[Data]>([])
        let reply2 = StubModelProtocol.Reply(
            body: Self.sseMessage(id: "m2", text: "Your favorite color is cobalt"),
            inspect: { req in
                if let data = StubModelProtocol.postedBody(req) {
                    capturedBodies.withLock { $0.append(data) }
                }
            }
        )
        let runtime2 = HarnessTestModel.runtime([reply2], commands: .init(settings: settings),
                                                historyStore: ConversationStore(root: historyRoot))
        let coord2 = AgentCoordinator(defaults: UserDefaults(suiteName: "hist-\(UUID())")!, settings: settings, harness: runtime2) { _ in }
        await coord2.refreshHistoryIndex()

        // /history slash command finds the persisted conversation
        let matches = SlashCommand.matching("/history cobalt", chats: coord2.timeline.chats)
        guard case .conversation(let matchedChat) = matches.first else {
            return XCTFail("Expected persisted chat to match /history cobalt, got \(matches)")
        }
        XCTAssertEqual(matchedChat.id, savedID)

        // Select it without sending a turn
        XCTAssertTrue(coord2.selectChat(savedID))
        for _ in 0..<200 {
            if !coord2.timeline.isLoading && coord2.timeline.items.count >= 2 { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(coord2.timeline.items.first(where: { $0.kind == .user })?.text, "Remember my favorite color is cobalt")
        XCTAssertEqual(coord2.timeline.items.first(where: { $0.kind == .assistant })?.text, "Hello from turn one")
        XCTAssertEqual(capturedBodies.withLock(\.count), 0, "Selecting a history chat must never send a turn")

        // Send turn 2 on the resumed conversation and verify prior context + prompt_cache_key survived
        coord2.submit("What is my favorite color?")
        for _ in 0..<200 {
            if coord2.display.phase == .completed || coord2.display.phase == .failed { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(coord2.display.phase, .completed, "Turn 2 failed: \(coord2.display.error ?? "none")")
        XCTAssertEqual(coord2.display.answer, "Your favorite color is cobalt")
        let rawBody = try XCTUnwrap(capturedBodies.withLock { $0.first })
        let body = try JSONDecoder().decode(JSONValue.self, from: rawBody)
        XCTAssertEqual(body["prompt_cache_key"].string, "oko-\(savedID.uuidString.lowercased())")
        let inputJSON = String(decoding: try JSONEncoder().encode(body["input"]), as: UTF8.self)
        XCTAssertTrue(inputJSON.contains("Remember my favorite color is cobalt"))
        XCTAssertTrue(inputJSON.contains("Hello from turn one"))
        XCTAssertTrue(inputJSON.contains("What is my favorite color?"))
        await coord2.shutdown()
    }
}
