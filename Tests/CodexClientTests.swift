import Foundation
import AppKit
import XCTest
@testable import Oko

private actor CodexTestEvents {
    var texts: [String] = []
    var threads: [String] = []
    var activities: [String] = []
    var events: [CodexClientEvent] = []
    func record(_ event: CodexClientEvent) {
        events.append(event)
        switch event {
        case .text(let value): texts.append(value)
        case .thread(let value): threads.append(value)
        case .activity(let value): activities.append(value)
        default: break
        }
    }
}

private actor CodexToolGate {
    var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    func hold() async { started = true; await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}

final class CodexClientTests: XCTestCase {
    func testAccountReadDistinguishesRevokedSignInFromTransientFailure() async throws {
        for (mode, expected) in [
            ("revoked-account", CodexAgentError.signInRequired),
            ("account-read-unavailable", .turnFailed("Your access token could not be refreshed. Network unavailable."))
        ] {
            var config = settings()
            config.arguments.append(mode)
            let client = CodexClient(settings: config)
            do {
                _ = try await client.accountIdentity()
                XCTFail("Expected account/read to fail")
            } catch {
                XCTAssertEqual(error as? CodexAgentError, expected)
            }
            await client.close()
        }
    }

    @MainActor
    func testCodexAccountReadsQuotaUsageAndSignsOutOnlyItsOwnRuntime() async throws {
        let client = CodexClient(settings: settings())
        let identity = try await client.accountIdentity()
        XCTAssertTrue(identity.connected)
        XCTAssertEqual(identity.email, "fixture@example.test")
        XCTAssertNil(identity.primary, "Identity read must not wait for quota data")
        let connected = try await client.accountSnapshot()
        XCTAssertTrue(connected.connected)
        XCTAssertEqual(connected.email, "fixture@example.test")
        XCTAssertEqual(connected.plan, "plus")
        XCTAssertEqual(connected.primary?.title, "5-hour window")
        XCTAssertEqual(connected.secondary?.title, "7-day window")
        XCTAssertEqual(connected.lifetimeTokens, 123_456)
        XCTAssertEqual(connected.dailyBucketCount, 0)
        try await client.logout()
        let signedOut = try await client.accountSnapshot()
        XCTAssertFalse(signedOut.connected)
        XCTAssertNil(signedOut.primary)
        await client.close()
    }
    func testQuestionRequestsUseNativeRPCForBothBlockingModes() async throws {
        for prompt in ["question", "question-optional"] {
            let conversation = UUID()
            let client = CodexClient(settings: settings(), questionRequest: { params, context in
                XCTAssertEqual(context.conversationID, conversation)
                XCTAssertEqual(params["isBlocking"], .bool(prompt == "question"))
                return .object(["answers": .object(["destination": .object(["answers": .array([.string("Local")])])])])
            })
            let result = try await client.run(prompt: prompt, threadID: nil, conversationID: conversation) { _ in }
            XCTAssertTrue(result.0.contains("Local"))
            await client.close()
        }
    }

    @MainActor
    func testThreeQuestionsHoldOriginalRPCInBothModesAndNeverSendAnotherInput() async throws {
        for prompt in ["question-three", "question-three-blocking"] {
            let store = InteractionRequestStore()
            let client = CodexClient(settings: settings(), questionRequest: { params, context in
                await store.request(params, context: context)
            })
            var returned = false
            let run = Task {
                let result = try await client.run(prompt: prompt, threadID: nil, conversationID: UUID()) { _ in }
                returned = true
                return result
            }
            defer { run.cancel() }
            for _ in 0..<1000 {
                if store.latest != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let request = try XCTUnwrap(store.latest)
            XCTAssertEqual(request.questions.map(\.id), ["first", "second", "third"])
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertFalse(returned)
            XCTAssertTrue(store.hasBlocking)
            for question in request.questions { store.update(request.id, question: question.id, answer: "Reply " + question.id) }
            XCTAssertFalse(returned)
            store.submit(request.id)
            let result = try await run.value
            let response = try JSONDecoder().decode(CodexJSON.self, from: Data(result.0.utf8))
            for question in request.questions {
                XCTAssertEqual(response["answers"][question.id]["answers"], .array([.string("Reply " + question.id)]))
            }
            let requests = try await client.configuration()["requests"].array
            XCTAssertEqual(requests.filter { $0["method"].string == "turn/start" }.count, 1)
            XCTAssertFalse(requests.contains { $0["method"].string == "turn/steer" })
            XCTAssertTrue(store.pending.isEmpty)
            await client.close()
        }
    }

    @MainActor
    func testClosingClientRetiresPendingNativeQuestionAndRejectsLateInput() async throws {
        let store = InteractionRequestStore()
        let client = CodexClient(settings: settings(), questionRequest: { params, context in
            await store.request(params, context: context)
        })
        let run = Task { try await client.run(prompt: "question-three", threadID: nil, conversationID: UUID()) { _ in } }
        defer { run.cancel() }
        for _ in 0..<1000 {
            if store.latest != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let id = try XCTUnwrap(store.latest?.id)
        await client.close()
        do { _ = try await run.value; XCTFail("Closing cannot finish a pending question successfully") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        for _ in 0..<1000 { if store.pending.isEmpty { break }; await Task.yield() }
        XCTAssertTrue(store.pending.isEmpty)
        store.update(id, question: "first", answer: "Late")
        store.submit(id)
        XCTAssertTrue(store.pending.isEmpty)
    }

    func testPreAcknowledgementCommentaryReachesNarrationWithoutEnteringFinalAnswer() async throws {
        let client = CodexClient(settings: settings()), events = CodexTestEvents()
        let result = try await client.run(prompt: "early-commentary", threadID: nil) { await events.record($0) }
        XCTAssertEqual(result.0, "Your file is open.")
        let received = await events.events
        var narration = CodexNarrationAccumulator()
        var spoken: [CodexNarrationMessage] = []
        for event in received { spoken += narration.receive(event) }
        spoken += narration.finish()
        XCTAssertEqual(spoken.map(\.delta).joined(), "Opening the file.Your file is open.")
        XCTAssertEqual(spoken.filter(\.completed).map(\.itemID).first, "progress")
        let text = await events.texts
        XCTAssertFalse(text.joined().contains("Opening the file."))
        await client.close()
    }
    func testRefreshedCatalogRejectsRemovedReasoningBeforeInputDispatch() async throws {
        var config = settings(); config.arguments += ["catalog-paged", "catalog-removes-effort"]
        config.openAIModel = "gpt-6-sol"; config.effort = .ultra
        let client = CodexClient(settings: config)
        let first = try await client.run(prompt: "one", threadID: nil) { _ in }
        let refreshed = try await client.listModels(refresh: true)
        XCTAssertEqual(refreshed.first { $0.id == "gpt-6-sol" }?.efforts, [.low])
        let rejected = CodexTestEvents()
        do {
            _ = try await client.run(prompt: "two", threadID: first.1) { await rejected.record($0) }
            XCTFail("A warm connection cannot reuse an effort removed by Refresh")
        } catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("reasoning") == true) }
        let events = await rejected.events
        XCTAssertFalse(events.contains { if case .inputSent = $0 { return true }; return false })
        await client.close()
    }
    func testClosingDuringCatalogDiscoveryRejectsLateResultsAndReconnects() async throws {
        var config = settings(); config.arguments.append("hold-catalog")
        let root = config.home.deletingLastPathComponent()
        let client = CodexClient(settings: config)
        let loading = Task { try await client.listModels() }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("catalog-waiting").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("catalog-waiting").path))
        await client.close()
        do { _ = try await loading.value; XCTFail("Closed generation cannot publish a catalog") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        try Data().write(to: root.appendingPathComponent("release-catalog"))
        let models = try await client.listModels()
        XCTAssertEqual(models.map(\.id), ["gpt-6-luna"])
        await client.close()
    }
    func testModelDiscoveryPagesCoalescesAndDoesNotRequireSignInOrCreateThread() async throws {
        var config = settings(); config.arguments += ["catalog-paged", "signed-out"]
        let client = CodexClient(settings: config)
        async let a = client.listModels()
        async let b = client.listModels()
        let (first, second) = try await (a, b)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.filter { !$0.hidden }.map(\.id), ["gpt-6-luna", "gpt-6-sol"])
        XCTAssertTrue(first[1].efforts.contains(.ultra))
        XCTAssertTrue(first[1].efforts.contains(.init(rawValue: "future-level")))
        var requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "model/list" }.count, 2)
        XCTAssertFalse(requests.contains { ["account/read", "thread/start", "turn/start"].contains($0["method"].string ?? "") })
        _ = try await client.listModels(refresh: true)
        requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "model/list" }.count, 4)
        await client.close()
    }

    func testNativeModelAndReasoningAreExplicitOnEveryTurn() async throws {
        var config = settings(); config.arguments.append("catalog-paged")
        config.openAIModel = "gpt-6-sol"; config.effort = .ultra
        let client = CodexClient(settings: config)
        let first = try await client.run(prompt: "one", threadID: nil) { _ in }
        _ = try await client.run(prompt: "two", threadID: first.1, effort: .high) { _ in }
        let requests = try await client.configuration()["requests"].array
        let turns = requests.filter { $0["method"].string == "turn/start" }
        XCTAssertEqual(turns.map { $0["params"]["model"].string }, ["gpt-6-sol", "gpt-6-sol"])
        XCTAssertEqual(turns.map { $0["params"]["effort"].string }, ["ultra", "high"])
        XCTAssertTrue(config.launchArguments.contains("model_provider=\"openai\""))
        XCTAssertTrue(config.launchArguments.contains("model=\"gpt-6-sol\""))
        let rejected = CodexTestEvents()
        do { _ = try await client.run(prompt: "invalid", threadID: first.1, effort: .medium) { await rejected.record($0) }; XCTFail("Unsupported effort must fail") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("reasoning") == true) }
        let events = await rejected.events
        XCTAssertFalse(events.contains { if case .inputSent = $0 { return true }; return false })
        await client.close()
    }

    func testModelCatalogCursorLoopFailsCleanly() async throws {
        var config = settings(); config.arguments.append("catalog-loop")
        let client = CodexClient(settings: config)
        do { _ = try await client.listModels(); XCTFail("Cursor loop must fail") }
        catch { XCTAssertEqual(error as? CodexAgentError, .invalidResponse) }
        await client.close()
        _ = try? FileManager.default.removeItem(at: config.home.deletingLastPathComponent())
    }

    func testNonVisionNativeModelRejectsImageFilesAndContextScreenshotsWithoutDispatch() async throws {
        var config = settings(); config.arguments += ["catalog-paged", "text-only-native"]
        let client = CodexClient(settings: config)
        let image = CodexAttachment(id: UUID(), name: "image.png", path: "/tmp/no-image.png", kind: .image, createdAt: .now)
        var packet = WindowContextPacket(source: nil, invokedAt: .now)
        packet.screenshotPath = "/tmp/window.png"; packet.screenshotStatus = "captured"
        packet.imageWidth = 10; packet.imageHeight = 10
        let context = CodexAttachment(id: UUID(), name: "Context", path: "/tmp/snapshot.json", kind: .file, createdAt: .now, context: packet)
        for attachment in [image, context] {
            do {
                _ = try await client.run(prompt: "image", threadID: nil, attachments: [attachment]) { _ in }
                XCTFail("Image input must not be discarded")
            } catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("images") == true) }
            let requests = try await client.configuration()["requests"].array
            XCTAssertFalse(requests.contains { $0["method"].string == "turn/start" })
        }
        await client.close()
    }
    func testSharedDeveloperInstructionsAndPerInputVoiceResetReuseThePreparedThread() async throws {
        let config = settings(), client = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        let thread = try await client.prepare(conversation: conversation)
        let prepared = try await client.configuration()["requests"].array
        XCTAssertFalse(prepared.contains { $0["method"].string == "turn/start" })
        let voice = ResponseStyleContext(responseMode: .voiceAssistant)
        _ = try await client.run(prompt: "Voice question", threadID: thread, conversationID: conversation.id, instructions: voice) { _ in }
        _ = try await client.run(prompt: "Typed question", threadID: thread, conversationID: conversation.id) { _ in }
        let requests = try await client.configuration()["requests"].array
        let starts = requests.filter { $0["method"].string == "thread/start" }
        XCTAssertEqual(starts.count, 1)
        XCTAssertEqual(starts.first?["params"]["developerInstructions"].string, try AgentInstructions.general)
        let turns = requests.filter { $0["method"].string == "turn/start" }
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[0]["params"]["input"].array[1], try AgentInstructions.responseInput(for: voice))
        XCTAssertEqual(turns[1]["params"]["input"].array[1], try AgentInstructions.responseInput(for: .init()))
        let history = try await client.readHistory(threadID: thread)
        XCTAssertEqual(history.filter { $0.kind == .user }.map(\.text), ["Voice question", "Typed question"])
        await client.close()
    }

    func testResumedThreadGetsSharedRulesAndSteeringCarriesResponseContextAndScreenshot() async throws {
        let client = CodexClient(settings: settings()), events = CodexTestEvents(), runID = UUID()
        let voice = ResponseStyleContext(responseMode: .voiceAssistant)
        var screenshot = WindowContextPacket(source: nil, invokedAt: .now)
        screenshot.screenshotStatus = "captured"; screenshot.screenshotPath = "/tmp/steer-window.png"
        screenshot.imageWidth = 4; screenshot.imageHeight = 4
        let attachment = CodexAttachment(id: UUID(), name: "Context", path: "/tmp/snapshot.json", kind: .file,
                                         createdAt: .now, context: screenshot)
        let running = Task { try await client.run(prompt: "hold", threadID: "existing", runID: runID, instructions: voice) { await events.record($0) } }
        for _ in 0..<200 { if await events.threads.count == 1 { break }; try await Task.sleep(for: .milliseconds(10)) }
        try await client.steer(runID: runID, expectedTurnID: "turn-1", inputID: UUID(), prompt: "inspect-steer",
                               scene: nil, additionalScenes: [], attachments: [attachment], skills: [], workspace: settings().scratch) {}
        _ = try await running.value
        let requests = try await client.configuration()["requests"].array
        let resume = try XCTUnwrap(requests.first { $0["method"].string == "thread/resume" })
        XCTAssertEqual(resume["params"]["developerInstructions"].string, try AgentInstructions.general)
        let steer = try XCTUnwrap(requests.first { $0["method"].string == "turn/steer" })
        XCTAssertEqual(steer["params"]["input"].array[1], try AgentInstructions.responseInput(for: .init()))
        XCTAssertEqual(steer["params"]["input"].array.last, .object(["type": .string("localImage"), "path": .string("/tmp/steer-window.png")]))
        XCTAssertEqual(requests.filter { $0["method"].string == "turn/start" }.count, 1)
        await client.close()
    }

    func testSteeringUsesExpectedTurnAndDoesNotStartAnotherTurn() async throws {
        let client = CodexClient(settings: settings()), events = CodexTestEvents(), runID = UUID(), inputID = UUID()
        let running = Task { try await client.run(prompt: "hold", threadID: nil, runID: runID) { await events.record($0) } }
        for _ in 0..<200 { if await events.threads.count == 1 { break }; try await Task.sleep(for: .milliseconds(10)) }
        try await client.steer(runID: runID, expectedTurnID: "turn-1", inputID: inputID, prompt: "inspect-steer",
                               scene: nil, additionalScenes: [], attachments: [], skills: [], workspace: settings().scratch) {}
        _ = try await running.value
        let requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "turn/start" }.count, 1)
        let steer = try XCTUnwrap(requests.first { $0["method"].string == "turn/steer" })["params"]
        XCTAssertEqual(steer["expectedTurnId"].string, "turn-1")
        XCTAssertEqual(steer["clientUserMessageId"].string, inputID.uuidString)
        XCTAssertEqual(steer["input"].array.first?["text"].string, "inspect-steer")
        await client.close()
    }
    func testRejectedSteeringLeavesTheOriginalRunUsable() async throws {
        let client = CodexClient(settings: settings()), events = CodexTestEvents(), runID = UUID()
        let running = Task { try await client.run(prompt: "hold", threadID: nil, runID: runID) { await events.record($0) } }
        for _ in 0..<200 { if await events.threads.count == 1 { break }; try await Task.sleep(for: .milliseconds(10)) }
        do {
            try await client.steer(runID: runID, expectedTurnID: "turn-1", inputID: UUID(), prompt: "reject-steer",
                                   scene: nil, additionalScenes: [], attachments: [], skills: [], workspace: settings().scratch) {}
            XCTFail("Expected rejected direction")
        } catch { XCTAssertNotNil(error as? CodexAgentError) }
        try await client.steer(runID: runID, expectedTurnID: "turn-1", inputID: UUID(), prompt: "recover",
                               scene: nil, additionalScenes: [], attachments: [], skills: [], workspace: settings().scratch) {}
        let result = try await running.value
        XCTAssertTrue(result.0.contains("recover")); await client.close()
    }
    func testPreparationCoalescesWithRunAndHistoryAndReusesReadiness() async throws {
        let config = settings()
        // Use one set of paths for every waiter.
        let runtime = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        async let first = runtime.prepare(conversation: conversation)
        async let second = runtime.prepare(conversation: conversation)
        async let answer = runtime.run(prompt: "one", threadID: nil, conversationID: conversation.id) { _ in }
        async let history = runtime.readHistory(threadID: "fixture-thread")
        let (a, b, result, _) = try await (first, second, answer, history)
        XCTAssertEqual(a, b); XCTAssertEqual(result.1, a)
        _ = try await runtime.run(prompt: "two", threadID: a, conversationID: conversation.id) { _ in }
        let requests = try await runtime.configuration()["requests"].array
        for method in ["initialize", "account/read", "model/list", "thread/start"] {
            XCTAssertEqual(requests.filter { $0["method"].string == method }.count, 1, method)
        }
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/resume" }.count, 0)
        for request in requests.filter({ $0["method"].string == "turn/start" }) {
            XCTAssertEqual(request["params"]["model"].string, "gpt-6-luna")
            XCTAssertEqual(request["params"]["effort"].string, "low")
            XCTAssertEqual(request["params"]["serviceTierForTurn"].string, "default")
        }
        await runtime.close()
    }

    func testPreparationIsMetadataOnlyAndAuthChangeInvalidatesReadiness() async throws {
        let config = settings()
        let runtime = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        let thread = try await runtime.prepare(conversation: conversation)
        let initial = try await runtime.configuration()["requests"].array
        XCTAssertFalse(initial.contains { $0["method"].string == "turn/start" })
        _ = try await runtime.run(prompt: "invalidate-auth", threadID: thread, conversationID: conversation.id) { _ in }
        _ = try await runtime.run(prompt: "after", threadID: thread, conversationID: conversation.id) { _ in }
        let requests = try await runtime.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "account/read" }.count, 2)
        XCTAssertEqual(requests.filter { $0["method"].string == "model/list" }.count, 2)
        await runtime.close()
    }

    func testStartupAccountNotificationRecoversOneMetadataPreparationWithoutReplayingTools() async throws {
        var config = settings(); config.arguments.append("notify-account-during-read-once")
        let runtime = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        let thread = try await runtime.prepare(conversation: conversation)
        XCTAssertEqual(thread, "fixture-thread")
        let requests = try await runtime.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "account/read" }.count, 2)
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/start" }.count, 1)
        XCTAssertEqual(requests.filter { $0["method"].string == "turn/start" }.count, 0)
        await runtime.close()
    }

    func testRepeatedAccountNotificationsDoNotCauseUnboundedPreparationRetries() async throws {
        var config = settings(); config.arguments.append("notify-account-during-read-always")
        let runtime = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        do { _ = try await runtime.prepare(conversation: conversation); XCTFail("Repeated invalidations unexpectedly succeeded") }
        catch { }
        let requests = try await runtime.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "account/read" }.count, 2)
        XCTAssertEqual(requests.filter { $0["method"].string == "turn/start" }.count, 0)
        await runtime.close()
    }

    func testUnloadedThreadIsResumedWithoutRepeatingAuthenticationOrModelList() async throws {
        let client = CodexClient(settings: settings())
        let first = try await client.run(prompt: "unload-thread", threadID: nil) { _ in }
        _ = try await client.run(prompt: "after", threadID: first.1) { _ in }
        let requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/resume" }.count, 1)
        XCTAssertEqual(requests.filter { $0["method"].string == "account/read" }.count, 1)
        XCTAssertEqual(requests.filter { $0["method"].string == "model/list" }.count, 1)
        await client.close()
    }

    func testCancellingOnePreparationWaiterDoesNotCancelSharedPreparation() async throws {
        var config = settings(); config.arguments.append("hold-initialize")
        let client = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        let a = Task { try await client.prepare(conversation: conversation) }
        let root = config.home.deletingLastPathComponent()
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("initialize-waiting").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let b = Task { try await client.prepare(conversation: conversation) }
        a.cancel()
        try Data().write(to: root.appendingPathComponent("release-initialize"))
        do { _ = try await a.value; XCTFail("Cancelled waiter returned") } catch { }
        let thread = try await b.value
        XCTAssertEqual(thread, "fixture-thread")
        let requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "initialize" }.count, 1)
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/start" }.count, 1)
        await client.close()
    }

    func testAuthenticationFailureInvalidatesReadinessWithoutReplayingTurn() async throws {
        let client = CodexClient(settings: settings())
        do { _ = try await client.run(prompt: "auth-error", threadID: nil) { _ in }; XCTFail("Expected failed turn") } catch { }
        _ = try await client.run(prompt: "after", threadID: "fixture-thread") { _ in }
        let requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "turn/start" }.count, 2)
        XCTAssertEqual(requests.filter { $0["method"].string == "account/read" }.count, 2)
        await client.close()
    }

    func testEarlyWrongTurnCannotClaimFirstAnswerTiming() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), run = UUID()
        let client = CodexClient(settings: settings(), diagnostics: store)
        _ = try await client.run(prompt: "early-wrong-turn", threadID: nil, runID: run, diagnosticContext: store.context()) { _ in }
        await client.close(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.filter { $0.context.runID == run }
        let answers = records.filter { $0.event == "firstAnswerReceived" }
        let ack = try XCTUnwrap(records.first { $0.event == "turnAcknowledged" })
        XCTAssertEqual(answers.count, 1)
        let answer = try XCTUnwrap(answers.first)
        XCTAssertEqual(answer.context.turnAlias, ack.context.turnAlias)
        XCTAssertNotNil(answer.details.observedElapsedMS)
        XCTAssertLessThanOrEqual(try XCTUnwrap(answer.details.observedElapsedMS), ack.elapsedMilliseconds)
    }

    func testLatencyMilestonesAreOncePerRunAndExcludeCommentary() async throws {
        let config = settings(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), run = UUID()
        let client = CodexClient(settings: config, diagnostics: store)
        _ = try await client.run(prompt: "reasoning", threadID: nil, runID: run, diagnosticContext: store.context()) { _ in }
        await client.close(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.filter { $0.context.runID == run }.sorted { $0.sequence < $1.sequence }
        for event in ["clientRunStarted", "preparationReady", "inputDispatched", "turnAcknowledged", "firstReasoningEvent", "firstAnswerReceived"] {
            XCTAssertEqual(records.filter { $0.event == event }.count, 1, event)
        }
        let reasoning = try XCTUnwrap(records.first { $0.event == "firstReasoningEvent" })
        let answer = try XCTUnwrap(records.first { $0.event == "firstAnswerReceived" })
        XCTAssertLessThan(reasoning.sequence, answer.sequence)
        XCTAssertEqual(answer.details.codex?.effort, .low)
        XCTAssertNotNil(answer.context.connectionID)
    }

    /// Every diagnostic record a client wrote for one run, in order.
    private func records(in root: URL, run: UUID) throws -> [DiagnosticRecord] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.filter { $0.context.runID == run }.sorted { $0.sequence < $1.sequence }
    }

    func testTurnSummaryCountsTokensToolsSignalsAndInput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), run = UUID()
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        try Data(repeating: 7, count: 1_234).write(to: picture)
        defer { try? FileManager.default.removeItem(at: picture) }
        let image = CodexAttachment(id: UUID(), name: "image.png", path: picture.path, kind: .image, createdAt: Date())
        let client = CodexClient(settings: settings(), diagnostics: store)
        _ = try await client.run(prompt: "usage", threadID: nil, attachments: [image], runID: run,
                                 diagnosticContext: store.context()) { _ in }
        await client.close(); await store.flush()
        let all = try records(in: root, run: run)
        let summaries = all.filter { $0.event == "turnSummary" }
        XCTAssertEqual(summaries.count, 1)
        let summary = try XCTUnwrap(summaries.first), turn = try XCTUnwrap(summary.details.turn)
        XCTAssertEqual(summary.details.outcome, .completed)
        XCTAssertNotNil(summary.details.durationMS)
        XCTAssertEqual(summary.details.codex?.effort, .low)
        XCTAssertNotNil(summary.context.turnAlias)

        // The thread held 1,000 input and 100 output tokens before this turn.
        XCTAssertEqual(turn.tokens, .init(input: 4_600, cachedInput: 3_500, output: 100, reasoningOutput: 5, total: 4_700))
        XCTAssertEqual(turn.lastRequest, .init(input: 2_600, cachedInput: 2_000, output: 60, reasoningOutput: 5, total: 2_660))
        XCTAssertEqual(turn.largestRequestInput, 2_600)
        XCTAssertEqual(turn.threadTotal, 5_800)
        XCTAssertEqual(turn.contextWindow, 400_000)
        XCTAssertEqual(turn.usageUpdates, 2)

        XCTAssertEqual(turn.tools, .init(total: 2, command: 1, mcp: 1))
        XCTAssertEqual(turn.input.messages, 1)
        XCTAssertEqual(turn.input.images, 1)
        XCTAssertEqual(turn.input.imageBytes, 1_234)
        XCTAssertGreaterThan(turn.input.textBytes, "usage".utf8.count)

        XCTAssertEqual(turn.errors, 1)
        XCTAssertEqual(turn.retries, 1)
        XCTAssertEqual(turn.warnings, 1)
        XCTAssertEqual(turn.reroutes, 1)
        // One compaction, reported as an item and again by the older notice.
        XCTAssertEqual(turn.compactions, 1)
        XCTAssertNil(turn.failure)
        XCTAssertNotNil(turn.preparationMS)
        XCTAssertNotNil(turn.firstAnswerMS)

        let signals = all.filter { $0.event == "codexSignal" }.compactMap(\.details.signal)
        XCTAssertEqual(signals.map(\.kind), [.warning, .error, .modelRerouted, .contextCompacted])
        let error = try XCTUnwrap(signals.first { $0.kind == .error })
        XCTAssertEqual(error.failure, .responseStreamDisconnected)
        XCTAssertEqual(error.httpStatus, 502)
        XCTAssertEqual(error.willRetry, true)
        // A retried error is an observation, not a failure.
        XCTAssertNil(all.first { $0.details.signal?.kind == .error }?.details.outcome)

        // Metadata never carries the message text, model names or the image path.
        let written = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" && $0.lastPathComponent.hasPrefix("events-") }
            .map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        for secret in ["fixture warning text", "fixture stream text", "fixture-a", "fixture-b", picture.lastPathComponent] {
            XCTAssertFalse(written.contains(secret), secret)
        }
    }

    func testTurnSummaryNamesTheFailureOfAFailedTurn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), run = UUID()
        let client = CodexClient(settings: settings(), diagnostics: store)
        do {
            _ = try await client.run(prompt: "usage-failed", threadID: nil, runID: run, diagnosticContext: store.context()) { _ in }
            XCTFail("Expected failed turn")
        } catch { }
        await client.close(); await store.flush()
        let all = try records(in: root, run: run)
        let summaries = all.filter { $0.event == "turnSummary" }
        XCTAssertEqual(summaries.count, 1)
        let summary = try XCTUnwrap(summaries.first), turn = try XCTUnwrap(summary.details.turn)
        XCTAssertEqual(summary.details.outcome, .failed)
        XCTAssertEqual(turn.failure, .usageLimitExceeded)
        XCTAssertEqual(turn.errors, 1)
        XCTAssertEqual(turn.retries, 0)
        XCTAssertNil(turn.tokens)
        XCTAssertEqual(all.first { $0.event == "codexSignal" }?.details.outcome, .failed)
    }

    func testTurnSummaryIsWrittenOnceWhenTheRunIsStoppedOrRejected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), stopped = UUID(), rejected = UUID()
        let client = CodexClient(settings: settings(), diagnostics: store)
        let events = CodexTestEvents()
        let running = Task { try await client.run(prompt: "hold", threadID: nil, runID: stopped, diagnosticContext: store.context()) { await events.record($0) } }
        for _ in 0..<200 { if await events.threads.count == 1 { break }; try await Task.sleep(for: .milliseconds(10)) }
        await client.close()
        do { _ = try await running.value; XCTFail("Expected interruption") } catch { }
        // A client whose run was closed mid-turn refuses the next one, so use another.
        let other = CodexClient(settings: settings(), diagnostics: store)
        do {
            _ = try await other.run(prompt: "reject", threadID: nil, runID: rejected, diagnosticContext: store.context()) { _ in }
            XCTFail("Expected rejection")
        } catch { }
        await other.close(); await store.flush()
        let first = try records(in: root, run: stopped).filter { $0.event == "turnSummary" }
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.details.outcome, .cancelled)
        XCTAssertNil(first.first?.details.turn?.failure)
        XCTAssertEqual(first.first?.details.turn?.input.messages, 1)
        let second = try records(in: root, run: rejected).filter { $0.event == "turnSummary" }
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.first?.details.outcome, .failed)
        XCTAssertEqual(second.first?.details.turn?.failure, .clientRequestRejected)
    }

    func testFailureCategoriesReadCodexErrorShapes() {
        XCTAssertNil(CodexFailureCategory.classify(.null))
        XCTAssertEqual(CodexFailureCategory.classify(.object(["message": .string("x")]))?.category, .uncategorized)
        XCTAssertEqual(CodexFailureCategory.classify(.object(["codexErrorInfo": .string("contextWindowExceeded")]))?.category, .contextWindowExceeded)
        // A client label is never accepted from the server, and new server values stay visible.
        XCTAssertEqual(CodexFailureCategory.classify(.object(["codexErrorInfo": .string("clientTimedOut")]))?.category, .unrecognized)
        XCTAssertEqual(CodexFailureCategory.classify(.object(["codexErrorInfo": .object(["futureKind": .object([:])])]))?.category, .unrecognized)
        let nested = CodexFailureCategory.classify(.object(["codexErrorInfo": .object([
            "responseTooManyFailedAttempts": .object(["httpStatusCode": .integer(429)])])]))
        XCTAssertEqual(nested?.category, .responseTooManyFailedAttempts)
        XCTAssertEqual(nested?.httpStatus, 429)
        XCTAssertNil(CodexFailureCategory.client(CodexAgentError.interrupted))
        XCTAssertEqual(CodexFailureCategory.client(CodexAgentError.timedOut), .clientTimedOut)
    }

    func testUnsupportedEffortAndSignedOutPreparationNeverDispatchInput() async throws {
        for mode in ["unsupported-effort", "signed-out"] {
            var config = settings(); config.arguments.append(mode)
            let client = CodexClient(settings: config)
            do {
                _ = try await client.prepare(conversation: .init(runtimeHome: config.home.path, workspace: config.scratch.path))
                XCTFail("Expected failure: " + mode)
            } catch { XCTAssertTrue(error is CodexAgentError) }
            let requests = try await client.configuration()["requests"].array
            XCTAssertFalse(requests.contains { $0["method"].string == "turn/start" })
            await client.close()
        }
    }

    func testCanonicalHomePathDoesNotDependOnDirectoryURLHint() async throws {
        var config = settings()
        config.home = URL(fileURLWithPath: config.home.path, isDirectory: false)
        let client = CodexClient(settings: config)
        _ = try await client.prepare(conversation: .init(runtimeHome: config.home.path, workspace: config.scratch.path))
        await client.close()
        config.arguments.append("wrong-home")
        let wrong = CodexClient(settings: config)
        do {
            _ = try await wrong.prepare(conversation: .init(runtimeHome: config.home.path, workspace: config.scratch.path))
            XCTFail("A genuinely different home must be rejected")
        } catch { XCTAssertTrue(error is CodexAgentError) }
        await wrong.close()
    }

    func testRetiringPendingPreparationCannotPublishIntoNewConnection() async throws {
        var config = settings(); config.arguments.append("hold-initialize")
        let client = CodexClient(settings: config)
        let conversation = CodexConversation(runtimeHome: config.home.path, workspace: config.scratch.path)
        let pending = Task { try await client.prepare(conversation: conversation) }
        let root = config.home.deletingLastPathComponent()
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("initialize-waiting").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("initialize-waiting").path))
        await client.close()
        do { _ = try await pending.value; XCTFail("Retired preparation returned") } catch { }
        try Data().write(to: root.appendingPathComponent("release-initialize"))
        let thread = try await client.prepare(conversation: conversation)
        XCTAssertEqual(thread, "fixture-thread")
        let requests = try await client.configuration()["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "initialize" }.count, 1)
        XCTAssertFalse(requests.contains { $0["method"].string == "turn/start" })
        await client.close()
    }

    func testTurnCarriesActualLocalImageAndOriginalSceneMetadata() async throws {
        let client = CodexClient(settings: settings())
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10),
            bundleID: "test.app", application: "Editor", windowID: 12, title: "Original",
            bounds: CGRect(x: -800, y: 100, width: 800, height: 600))
        let scene = SceneSnapshot(id: UUID(), invokedAt: Date(), capturedAt: Date(), target: target,
            imageWidth: 1600, imageHeight: 1200, imagePath: "/private/tmp/original-scene.png")
        let result = try await client.run(prompt: "inspect-input", threadID: nil, scene: .captured(scene)) { _ in }
        let input = try JSONDecoder().decode([CodexJSON].self, from: Data(result.0.utf8))
        XCTAssertEqual(input.count, 4)
        XCTAssertEqual(input[0]["text"].string, "inspect-input")
        XCTAssertEqual(input[1], try AgentInstructions.responseInput(for: .init()))
        XCTAssertTrue(input[2]["text"].string?.contains(scene.id.uuidString) == true)
        XCTAssertEqual(input[3]["type"].string, "localImage")
        XCTAssertEqual(input[3]["path"].string, scene.imagePath)
        await client.close()
    }
    func testTurnFreezesTwoScenePairsAlongsideImageAndFileInputs() async throws {
        let client = CodexClient(settings: settings())
        let first = sceneEvidence(application: "Editor", title: "Explicit", path: "/private/tmp/explicit-window.png", time: 100)
        let second = sceneEvidence(application: "Browser", title: "Voice", path: "/private/tmp/voice-window.png", time: 200)
        let image = CodexAttachment(id: UUID(), name: "photo.png", path: "/private/tmp/photo.png", kind: .image, createdAt: Date())
        let file = CodexAttachment(id: UUID(), name: "resume.pdf", path: "/private/tmp/resume.pdf", kind: .file, createdAt: Date())
        let result = try await client.run(prompt: "inspect-input", threadID: nil, scene: first,
            additionalScenes: [second], attachments: [image, file]) { _ in }
        let inputs = try JSONDecoder().decode([CodexJSON].self, from: Data(result.0.utf8))
        XCTAssertEqual(inputs, [.object(["type": .string("text"), "text": .string("inspect-input")])] +
            [try AgentInstructions.responseInput(for: .init())] + CodexAttachment.inputItems([image, file]) + first.inputItems + second.inputItems)
        XCTAssertEqual(inputs.filter { $0["type"].string == "localImage" }.compactMap { $0["path"].string },
            [image.path, "/private/tmp/explicit-window.png", "/private/tmp/voice-window.png"])
        let rows = try await client.readHistory(threadID: result.1)
        let user = try XCTUnwrap(rows.first { $0.kind == .user })
        XCTAssertEqual(user.attachments.map(\.path), [image.path, file.path, "/private/tmp/explicit-window.png", "/private/tmp/voice-window.png"])
        XCTAssertTrue(user.attachments[2].name.contains("Editor · Explicit"))
        XCTAssertTrue(user.attachments[3].name.contains("Browser · Voice"))
        await client.close()
    }

    func testCancelledSceneSubmissionCannotLeakInputsIntoNextRun() async throws {
        let config = settings(), client = CodexClient(settings: config), stopped = UUID()
        let first = sceneEvidence(application: "Editor", title: "Cancelled", path: "/private/tmp/cancelled.png", time: 100)
        let second = SceneEvidence.unavailable(id: UUID(), invokedAt: Date(timeIntervalSince1970: 200), target: nil, reason: .cancelled)
        await client.interrupt(runID: stopped)
        do {
            _ = try await client.run(prompt: "inspect-input", threadID: nil, scene: first, additionalScenes: [second], runID: stopped) { _ in }
            XCTFail("Expected cancellation before submission")
        } catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.home.path))
        let result = try await client.run(prompt: "inspect-input", threadID: nil) { _ in }
        let inputs = try JSONDecoder().decode([CodexJSON].self, from: Data(result.0.utf8))
        XCTAssertEqual(inputs, [.object(["type": .string("text"), "text": .string("inspect-input")]), try AgentInstructions.responseInput(for: .init())])
        await client.close()
    }

    private func sceneEvidence(application: String, title: String, path: String, time: TimeInterval) -> SceneEvidence {
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10),
            bundleID: "test.app", application: application, windowID: 12, title: title,
            bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        return .captured(.init(id: UUID(), invokedAt: Date(timeIntervalSince1970: time),
            capturedAt: Date(timeIntervalSince1970: time + 1), target: target,
            imageWidth: 1600, imageHeight: 1200, imagePath: path))
    }

    func testEarlyObsoleteItemEventsNeverReachTimelineObserver() async throws {
        let events = CodexTestEvents(), client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "early-wrong-turn", threadID: nil) { await events.record($0) }
        XCTAssertEqual(result.0, "Current early result")
        let received = await events.events
        XCTAssertFalse(received.contains {
            if case .item(let turn, _, _) = $0 { return turn == "obsolete" }
            if case .turnEnded(let turn, _) = $0 { return turn == "obsolete" }
            return false
        })
        XCTAssertTrue(received.contains { if case .item(let turn, _, _) = $0 { return turn == "turn-1" }; return false })
        await client.close()
    }

    func testReadHistoryDoesNotStartAStoredTurn() async throws {
        let client = CodexClient(settings: settings())
        let rows = try await client.readHistory(threadID: "fixture-thread")
        XCTAssertEqual(rows.map(\.text), ["Earlier question", "Earlier answer"])
        XCTAssertEqual(rows.map(\.kind), [.user, .assistant])
        let config = try await client.configuration()
        XCTAssertEqual(config["activeTurn"], .null)
        await client.close()
    }

    func testHistoryUsesPagedTurnsAndItemsWithoutLiftingFrameBound() async throws {
        let client = CodexClient(settings: settings())
        let rows = try await client.readHistory(threadID: "large-history")
        XCTAssertEqual(rows.count, 18)
        XCTAssertEqual(rows.first?.turnID, "history-0")
        XCTAssertEqual(rows.last?.turnID, "history-2")
        XCTAssertTrue(rows.allSatisfy { $0.text.count == 300_000 && $0.workspace == "/fixture" })
        let config = try await client.configuration(), requests = config["requests"].array
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/read" }.first?["params"]["includeTurns"], .bool(false))
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/turns/list" }.count, 3)
        XCTAssertEqual(requests.filter { $0["method"].string == "thread/items/list" }.count, 9)
        XCTAssertFalse(requests.contains { $0["method"].string == "turn/start" || $0["method"].string == "thread/resume" })
        await client.close()
    }

    func testLargeStoredThreadResumeDoesNotHydrateHistory() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "resumed", threadID: "large-history") { _ in }
        XCTAssertEqual(result.0, "answer resumed")
        let requests = try await client.configuration()["requests"].array
        let resume = try XCTUnwrap(requests.first { $0["method"].string == "thread/resume" })
        XCTAssertEqual(resume["params"]["excludeTurns"], .bool(true))
        XCTAssertFalse(requests.contains { $0["method"].string == "thread/read" })
        await client.close()
    }

    func testHistoryRejectsCursorCyclesAndWrongTurnOwnership() async throws {
        for thread in ["cycling-history", "wrong-history-turn"] {
            let client = CodexClient(settings: settings())
            do { _ = try await client.readHistory(threadID: thread); XCTFail("Expected invalid history") }
            catch { XCTAssertEqual(error as? CodexAgentError, .invalidResponse) }
            await client.close()
        }
    }

    func testCancelledHistoryDoesNotPublishOrStartATurn() async throws {
        let config = settings(), client = CodexClient(settings: config)
        let task = Task { try await client.readHistory(threadID: "stall-history") }
        let waiting = config.home.deletingLastPathComponent().appendingPathComponent("history-waiting")
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: waiting.path) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: waiting.path))
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch {}
        let result = try await client.configuration()
        XCTAssertEqual(result["activeTurn"], .null)
        await client.close()
    }

    func testInputArrayCarriesImagesAndFileReferencesWithoutVideoVariant() async throws {
        let client = CodexClient(settings: settings())
        let image = CodexAttachment(id: UUID(), name: "image.png", path: "/private/tmp/image.png", kind: .image, createdAt: Date())
        let file = CodexAttachment(id: UUID(), name: "clip.mp4", path: "/private/tmp/clip.mp4", kind: .file, createdAt: Date())
        let result = try await client.run(prompt: "inspect-input", threadID: nil, attachments: [image, file]) { _ in }
        let inputs = try JSONDecoder().decode([CodexJSON].self, from: Data(result.0.utf8))
        XCTAssertEqual(inputs.count, 4)
        XCTAssertEqual(inputs[3], .object(["type": .string("localImage"), "path": .string(image.path)]))
        let metadata = try XCTUnwrap(inputs[2]["text"].string)
        XCTAssertTrue(metadata.hasPrefix(CodexAttachment.metadataPrefix))
        let decoded = try JSONDecoder().decode([CodexAttachment].self, from: Data(metadata.dropFirst(CodexAttachment.metadataPrefix.count).utf8))
        XCTAssertEqual(decoded, [image, file])
        _ = try await client.run(prompt: "", threadID: result.1, attachments: [file]) { _ in }
        await client.close()
    }

    func testIdentifiedToolAndCommentaryEventsPreserveFinalOnlyText() async throws {
        let events = CodexTestEvents(), client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "timeline", threadID: nil) { await events.record($0) }
        XCTAssertEqual(result.0, "Final reply")
        let textEvents = await events.texts
        XCTAssertEqual(textEvents, ["Partial reply"])
        let received = await events.events
        XCTAssertTrue(received.contains { if case .inputSent = $0 { true } else { false } })
        XCTAssertTrue(received.contains {
            if case .itemDelta(_, let item, let kind, let delta) = $0 { item == "cmd" && kind == "commandExecution" && delta == "/fixt" } else { false }
        })
        let tools = received.compactMap { event -> CodexTimelineItem? in
            if case .item(let turn, let value, let completed) = event { return CodexTimelineProjection.item(value, turnID: turn, completed: completed) }
            return nil
        }
        XCTAssertTrue(tools.contains { $0.kind == .commentary && $0.text == "Checked." })
        XCTAssertTrue(tools.contains { $0.kind == .tool && $0.text == "/fixture\n" && $0.status == "completed" })
        await client.close()
    }

    private static let blockDraft = AgentBlock(kind: "insert_here", options: ["replace": "all"], body: "Hi Priya,\nThanks")

    private struct BlockRun {
        var result = ""
        var events: [CodexClientEvent] = []
        var texts: [String] = []
        var deltas: [String] { events.compactMap { if case .itemDelta(_, _, "agentMessage", let delta) = $0 { delta } else { nil } } }
        var blocks: [AgentBlockEvent] { events.compactMap { if case .block(let event) = $0 { event } else { nil } } }
        /// What speech would receive, in order.
        var spoken: String {
            var narration = CodexNarrationAccumulator()
            return (events.flatMap { narration.receive($0) } + narration.finish()).map(\.delta).joined()
        }
        /// Everything a surface is handed as text: streamed pieces, the compact answer and the result.
        var shown: String { (deltas + texts + [result, spoken]).joined(separator: "\u{1F}") }
    }

    private func blockRun(_ prompt: String) async throws -> BlockRun {
        let events = CodexTestEvents(), client = CodexClient(settings: settings())
        let result = try await client.run(prompt: prompt, threadID: nil) { await events.record($0) }
        let run = BlockRun(result: result.0, events: await events.events, texts: await events.texts)
        await client.close()
        return run
    }

    func testStreamedBlockNeverReachesTextAndIsAnnouncedOnce() async throws {
        let run = try await blockRun("block-stream")
        XCTAssertEqual(run.result, "Here's a draft.\n\n")
        XCTAssertEqual(run.deltas.joined(), "Here's a draft.\n\n")
        XCTAssertEqual(run.texts.joined(), "Here's a draft.\n\n")
        XCTAssertEqual(run.spoken, "Here's a draft.\n\n")
        for fragment in ["`", "oko", "insert", "replace", "Priya", "Thanks"] { XCTAssertFalse(run.shown.contains(fragment), fragment) }
        XCTAssertEqual(run.blocks, [
            .init(turnID: "turn-1", itemID: "answer", position: 0, stage: .opened, source: .answer,
                  block: .init(kind: "insert_here", options: ["replace": "all"], closed: false)),
            .init(turnID: "turn-1", itemID: "answer", position: 0, stage: .finished, source: .answer, block: Self.blockDraft),
        ])
        // The server's item is passed on as sent; the row built from it carries the block as data.
        let rows = run.events.compactMap { event -> CodexTimelineItem? in
            if case .item(let turn, let value, true) = event { return CodexTimelineProjection.item(value, turnID: turn) }
            return nil
        }
        let answer = try XCTUnwrap(rows.first { $0.itemID == "answer" })
        XCTAssertEqual(answer.text, "Here's a draft.\n\n"); XCTAssertEqual(answer.blocks, [Self.blockDraft])
    }

    func testBlockInAMessageThatArrivesWholeIsAnnouncedOnceAndHidden() async throws {
        let run = try await blockRun("block-whole")
        XCTAssertEqual(run.result, "Here's a draft.\n\n\nLet me know.")
        XCTAssertEqual(run.spoken, run.result)
        XCTAssertTrue(run.deltas.isEmpty); XCTAssertTrue(run.texts.isEmpty)
        XCTAssertFalse(run.shown.contains("Priya"))
        XCTAssertEqual(run.blocks, [.init(turnID: "turn-1", itemID: "answer", position: 0, stage: .finished,
                                          source: .answer, block: Self.blockDraft)])
    }

    func testBlockReceivedBeforeTheTurnIsAcknowledgedIsReplayedInOrder() async throws {
        let run = try await blockRun("block-early")
        XCTAssertEqual(run.result, "Here's a draft.\n\n")
        XCTAssertEqual(run.deltas.joined(), run.result); XCTAssertEqual(run.texts, [run.result])
        XCTAssertFalse(run.shown.contains("Priya"))
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(run.blocks.last?.block, Self.blockDraft)
    }

    func testCommentaryBlockIsHiddenAndMarkedAsCommentary() async throws {
        let run = try await blockRun("block-commentary")
        XCTAssertEqual(run.result, "Done.")
        XCTAssertEqual(run.spoken, "Here's a draft.\n\nDone.")
        XCTAssertTrue(run.texts.isEmpty, "Commentary is not part of the compact answer")
        XCTAssertFalse(run.shown.contains("Priya"))
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(run.blocks.map(\.source), [.commentary, .commentary])
        XCTAssertEqual(run.blocks.map(\.itemID), ["progress", "progress"])
    }

    func testFinishedBlockWaitsUntilTheMessageIsKnownToBeAnAnswer() async throws {
        let run = try await blockRun("block-unclassified")
        XCTAssertEqual(run.result, "Here's a draft.\n\nAfter.")
        XCTAssertEqual(run.deltas.joined(), run.result); XCTAssertEqual(run.spoken, run.result)
        XCTAssertFalse(run.shown.contains("Priya"))
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(run.blocks.map(\.source), [.unclassified, .answer])
        let completion = try XCTUnwrap(run.events.firstIndex { if case .item(_, let value, true) = $0 { value["id"].string == "answer" } else { false } })
        let finished = try XCTUnwrap(run.events.firstIndex { if case .block(let event) = $0 { event.stage == .finished } else { false } })
        XCTAssertGreaterThan(finished, completion)
    }

    func testUnterminatedBlockIsAnnouncedUnclosedAndDoesNotSwallowTheNextMessage() async throws {
        let run = try await blockRun("block-unterminated")
        XCTAssertEqual(run.result, "Intro\n\n\nSecond.")
        XCTAssertEqual(run.deltas.joined(), "Intro\nSecond."); XCTAssertEqual(run.spoken, "Intro\nSecond.")
        XCTAssertFalse(run.shown.contains("writing"))
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(run.blocks.last, .init(turnID: "turn-1", itemID: "first", position: 0, stage: .finished, source: .answer,
                                              block: .init(kind: "insert_here", body: "still writing", closed: false)))
    }

    func testTwoBlocksInOneMessageAreAnnouncedInOrder() async throws {
        let run = try await blockRun("block-two")
        XCTAssertEqual(run.result, "Between.\nEnd.")
        XCTAssertEqual(run.deltas.joined(), run.result); XCTAssertEqual(run.texts.joined(), run.result)
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished, .opened, .finished])
        XCTAssertEqual(run.blocks.map(\.position), [0, 0, 1, 1])
        XCTAssertEqual(run.blocks.filter { $0.stage == .finished }.map(\.block),
                       [.init(kind: "insert_here", body: "one"), .init(kind: "actions", body: "[]")])
    }

    func testCompletedTextThatDisagreesDoesNotAnnounceAStreamedBlockAgain() async throws {
        let run = try await blockRun("block-mismatch")
        XCTAssertEqual(run.result, "Final.")
        XCTAssertEqual(run.blocks.map(\.stage), [.opened, .finished])
        XCTAssertEqual(run.blocks.last?.block, .init(kind: "insert_here", body: "streamed"))
    }

    func testLastLineWithoutALineBreakIsNotLostFromTheStream() async throws {
        let run = try await blockRun("fence-tail")
        let whole = "Code:\n```sh\nmake\n```\n```"
        XCTAssertEqual(run.result, whole)
        XCTAssertEqual(run.deltas.joined(), whole); XCTAssertEqual(run.texts.joined(), whole); XCTAssertEqual(run.spoken, whole)
        XCTAssertTrue(run.blocks.isEmpty)
    }

    func testHistoryRowsCarryBlocksAsData() async throws {
        let client = CodexClient(settings: settings())
        let live = try await client.run(prompt: "block-whole", threadID: nil) { _ in }
        // Reading history returns rows. It has no event callback, so nothing in it can act.
        let rows = try await client.readHistory(threadID: live.1)
        let answer = try XCTUnwrap(rows.first { $0.kind == .assistant })
        XCTAssertEqual(answer.text, "Here's a draft.\n\n\nLet me know."); XCTAssertEqual(answer.blocks, [Self.blockDraft])
        await client.close()
    }

    func testUsageLimitPreservesProviderMessageAndURLs() async throws {
        let client = CodexClient(settings: settings())
        do {
            _ = try await client.run(prompt: "usage-limit", threadID: nil) { _ in }
            XCTFail("Expected usage limit")
        } catch {
            XCTAssertEqual(error as? CodexAgentError, .turnFailed("You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/codex/settings/usage to purchase more credits or try again at 3:43 PM."))
        }
        await client.close()
    }

    func testSkillDiscoveryAndNativeNextMessageInput() async throws {
        let config = settings()
        try FileManager.default.createDirectory(at: config.scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config.home.deletingLastPathComponent()) }
        let path = config.scratch.appendingPathComponent("SKILL.md")
        try Data("fixture skill".utf8).write(to: path)
        let client = CodexClient(settings: config)
        let skills = try await client.listSkills(workspace: config.scratch)
        XCTAssertEqual(skills.count, 2)
        XCTAssertFalse(skills[1].enabled)
        let result = try await client.run(prompt: "inspect-input", threadID: nil, skills: [skills[0]], workspace: config.scratch) { _ in }
        let input = try JSONDecoder().decode([CodexJSON].self, from: Data(result.0.utf8))
        XCTAssertEqual(input, [.object(["type": .string("text"), "text": .string("inspect-input")]), try AgentInstructions.responseInput(for: .init()), skills[0].input])
        let followup = try await client.run(prompt: "inspect-input", threadID: result.1) { _ in }
        let next = try JSONDecoder().decode([CodexJSON].self, from: Data(followup.0.utf8))
        XCTAssertEqual(next.count, 2)
        XCTAssertFalse(next.contains { $0["type"].string == "skill" })
        await client.close()
    }

    func testMissingOrDisabledSkillRejectsBeforeSendingInputs() async throws {
        let config = settings(), client = CodexClient(settings: settings())
        let selected = [CodexSkill(name: "fixture-skill", path: config.scratch.appendingPathComponent("SKILL.md").path),
                        CodexSkill(name: "disabled-skill", path: "/disabled/SKILL.md", enabled: false)]
        for skill in selected {
            do {
                _ = try await client.run(prompt: "inspect-input", threadID: nil, skills: [skill]) { _ in }
                XCTFail("Expected selected skill rejection")
            } catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("unavailable or disabled") == true) }
        }
        let state = try await client.configuration()
        XCTAssertFalse(state["requests"].array.contains { $0["method"].string == "turn/start" })
        await client.close()
    }

    func testTurnLifecycleCarriesTimingAndHistoryWorkspace() async throws {
        let events = CodexTestEvents(), client = CodexClient(settings: settings())
        _ = try await client.run(prompt: "timeline", threadID: nil) { await events.record($0) }
        let timing = await events.events.compactMap { event -> CodexTurnInfo? in
            if case .turnInfo(let info) = event { return info }; return nil
        }
        XCTAssertEqual(timing.first?.status, "inProgress")
        XCTAssertEqual(timing.last?.durationMS, 2000)
        XCTAssertEqual(timing.last?.status, "completed")
        let rows = try await client.readHistory(threadID: "fixture-thread")
        XCTAssertTrue(rows.allSatisfy { $0.turn?.durationMS == 2000 && $0.workspace == "/fixture" })
        await client.close()
    }

    func testSavedHistoryIsReadableWhileSignedOut() async throws {
        var config = settings(); config.arguments.append("signed-out")
        let client = CodexClient(settings: config)
        let rows = try await client.readHistory(threadID: "fixture-thread")
        XCTAssertTrue(rows.contains { $0.text == "Earlier question" })
        let requests = try await client.configuration()["requests"].array
        XCTAssertFalse(requests.contains { ["account/read", "thread/start", "thread/resume", "turn/start"].contains($0["method"].string ?? "") })
        await client.close()
    }

    private func settings() -> CodexRuntimeSettings {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("codex-wire-test-\(UUID())")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/codex_app_server.py")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), fixture.path)
        return .init(home: base.appendingPathComponent("Codex"), scratch: base.appendingPathComponent("Scratch"),
                     executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [fixture.path])
    }

    func testBlockedProcessWriteIsObservableAndProcessIsReaped() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("blocked-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root), transport = CodexTransport(diagnostics: store, writeDeadline: 0.05)
        var config = settings(); config.arguments.append("blocked-stdin")
        let generation = UUID()
        let stream = try await transport.open(config, generation: generation, context: store.context())
        _ = stream
        do {
            try await transport.send(.init(id: .integer(1), method: "fixture", params: .object(["fixture": .string(String(repeating: "x", count: 512_000))])), generation: generation)
            XCTFail("Expected blocked write failure")
        } catch { XCTAssertEqual(error as? CodexAgentError, .serverClosed) }
        await transport.close(generation: generation); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        XCTAssertTrue(rows.contains { $0.event == "processWriteBlocked" })
        XCTAssertTrue(rows.contains { $0.event == "processWriteTimedOut" && $0.details.outcome == .timedOut })
        XCTAssertTrue(rows.contains { $0.event == "processReaped" && $0.details.running == false })
    }

    func testRPCDiagnosticsRetainMethodCodeAndLocalCorrelation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rpc-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        let context = store.context(interaction: UUID())
        let client = CodexClient(settings: settings(), diagnostics: store)
        do { _ = try await client.run(prompt: "reject", threadID: nil, diagnosticContext: context) { _ in }; XCTFail("Expected rejection") }
        catch { XCTAssertTrue(error is CodexAgentError) }
        await client.close(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        let rejected = try XCTUnwrap(rows.first { $0.details.outcome == .rejected })
        XCTAssertEqual(rejected.details.method, .turnStart); XCTAssertEqual(rejected.details.code, -32602)
        XCTAssertEqual(rejected.context.interactionID, context.interactionID)
        XCTAssertNotNil(rejected.context.rpcID); XCTAssertNotNil(rejected.context.connectionID)
        XCTAssertNotNil(rejected.context.threadAlias)
        let text = String(decoding: try Data(contentsOf: root.appendingPathComponent("status.json")), as: UTF8.self)
        XCTAssertFalse(text.contains("fixture-thread")); XCTAssertFalse(text.contains("fixture invalid input"))
    }

    func testTimedOutRPCAndMalformedFrameRemainDiagnosable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("timeout-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(directory: root)
        var config = settings(); config.arguments.append("stall-initialize")
        let client = CodexClient(settings: config, diagnostics: store, requestDeadline: 0.05)
        do { _ = try await client.configuration(); XCTFail("Expected timeout") }
        catch { XCTAssertEqual(error as? CodexAgentError, .timedOut) }
        await client.close(); await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }
        XCTAssertTrue(rows.contains { $0.details.method == .initialize && $0.details.outcome == .timedOut })
        let malformed = CodexClient(settings: settings(), diagnostics: store)
        do { _ = try await malformed.run(prompt: "malformed", threadID: nil) { _ in }; XCTFail("Expected parse failure") }
        catch { XCTAssertEqual(error as? CodexAgentError, .invalidResponse) }
        await malformed.close()
    }

    func testPersistentProcessAndAuthoritativeItemsWithCommentary() async throws {
        let config = settings(), client = CodexClient(settings: config), log = CodexTestEvents()
        let firstPID = try await client.configuration()["fixturePID"]
        let first = try await client.run(prompt: "mixed", threadID: nil) { await log.record($0) }
        XCTAssertEqual(first.0, "authoritative final")
        let second = try await client.run(prompt: "second", threadID: first.1) { await log.record($0) }
        XCTAssertEqual(second.0, "answer second")
        let secondPID = try await client.configuration()["fixturePID"]
        XCTAssertEqual(firstPID, secondPID)
        let texts = await log.texts, activities = await log.activities
        XCTAssertFalse(texts.contains("planning"))
        XCTAssertEqual(activities, ["commandExecution"])
        await client.close()
    }

    func testEarlyTerminalBeforeTurnAcknowledgement() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "early", threadID: nil) { _ in }
        XCTAssertEqual(result.0, "नमस्ते early completion")
        await client.close()
    }

    func testInterruptAndFollowUpRemainOnSameThread() async throws {
        let client = CodexClient(settings: settings()), log = CodexTestEvents()
        let beforePID = try await client.configuration()["fixturePID"]
        let running = Task { try await client.run(prompt: "hold", threadID: nil) { await log.record($0) } }
        for _ in 0..<200 {
            if !(await log.texts).isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await client.interrupt()
        do { _ = try await running.value; XCTFail("Expected interruption") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        let next = try await client.run(prompt: "follow-up", threadID: "fixture-thread") { _ in }
        XCTAssertEqual(next.1, "fixture-thread")
        let afterPID = try await client.configuration()["fixturePID"]
        XCTAssertEqual(beforePID, afterPID)
        await client.close()
    }

    func testDynamicHandlerDoesNotBlockOtherResponses() async throws {
        let gate = CodexToolGate()
        let tool = CodexDynamicTool(name: "fixture", description: "Fixture", inputSchema: .object([:])) { argument in
            XCTAssertEqual(argument["value"], .integer(42))
            await gate.hold()
            return .array([.object(["type": .string("inputText"), "text": .string("fixture result")])])
        }
        let client = CodexClient(settings: settings(), tools: [tool]), log = CodexTestEvents()
        let running = Task { try await client.run(prompt: "tool", threadID: nil) { await log.record($0) } }
        for _ in 0..<200 {
            if await gate.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let handlerStarted = await gate.started
        XCTAssertTrue(handlerStarted)
        _ = try await client.configuration()
        await gate.release()
        let finished = try await running.value
        XCTAssertEqual(finished.0, "tool response received")
        await client.close()
    }

    func testUnknownStringIDRequestGetsErrorAndTurnCanFinish() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "unknown", threadID: nil) { _ in }
        XCTAssertEqual(result.0, "tool response received")
        await client.close()
    }

    func testWrongTurnCannotContaminateAnswer() async throws {
        let client = CodexClient(settings: settings())
        let result = try await client.run(prompt: "wrong-turn", threadID: nil) { _ in }
        XCTAssertEqual(result.0, "current text")
        await client.close()
    }

    func testLargeGeneratedImageHistoryAndNextRequestKeepResourceSessionUsable() async throws {
        let client = CodexClient(settings: settings()), events = CodexTestEvents()
        let generated = try await client.run(prompt: "large-image", threadID: nil) { await events.record($0) }
        XCTAssertEqual(generated.0, "Image saved.")
        let received = await events.events
        let rows = received.compactMap { event -> CodexTimelineItem? in
            if case .item(let turn, let item, true) = event { return CodexTimelineProjection.item(item, turnID: turn) }
            return nil
        }
        let image = try XCTUnwrap(rows.first { $0.tool?.family == "imageGeneration" })
        let attachment = try XCTUnwrap(image.attachments.first)
        let preview = try await SidePanelImageData.load(URL(fileURLWithPath: attachment.path), pixelLimit: 800)
        XCTAssertNotNil(NSImage(data: preview))
        XCTAssertEqual(image.tool?.result, .string(attachment.path), "Inline base64 must not become visible tool text")
        let firstPID = try await client.configuration()["fixturePID"]
        let history = try await client.readHistory(threadID: generated.1)
        XCTAssertEqual(history.first { $0.tool?.family == "imageGeneration" }?.attachments.first?.path, attachment.path)
        let next = try await client.run(prompt: "after-image", threadID: generated.1) { _ in }
        XCTAssertEqual(next.0, "answer after-image")
        let nextPID = try await client.configuration()["fixturePID"]
        XCTAssertEqual(nextPID, firstPID)
        try await client.retirePermissions()
        let restarted = try await client.run(prompt: "after-retirement", threadID: generated.1) { _ in }
        XCTAssertEqual(restarted.0, "answer after-retirement")
        try await client.retirePermissions()
    }

    func testImageToolFailureAllowsNextRequestAndConfirmedRetirement() async throws {
        let client = CodexClient(settings: settings())
        do { _ = try await client.run(prompt: "failed-image", threadID: nil) { _ in }; XCTFail("Expected image failure") }
        catch { XCTAssertEqual(error as? CodexAgentError, .turnFailed("The Codex turn failed. Review its history before retrying actions.")) }
        let next = try await client.run(prompt: "after-failure", threadID: "fixture-thread") { _ in }
        XCTAssertEqual(next.0, "answer after-failure")
        try await client.retirePermissions()
        let restarted = try await client.run(prompt: "after-retirement", threadID: "fixture-thread") { _ in }
        XCTAssertEqual(restarted.0, "answer after-retirement")
        try await client.retirePermissions()
    }

    func testEOFUnblocksTurnButUnconfirmedCommandCleanupSurvivesReconnect() async throws {
        let client = CodexClient(settings: settings())
        do { _ = try await client.run(prompt: "eof", threadID: nil) { _ in }; XCTFail("Expected EOF") }
        catch { XCTAssertEqual(error as? CodexAgentError, .serverClosed) }
        do { try await client.retirePermissions(); XCTFail("Losing the owner cannot confirm terminal cleanup") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("cleanup could not be confirmed") == true) }
        // Metadata can reconnect, but cannot erase uncertainty from the old owner.
        _ = try await client.configuration()
        do { try await client.retirePermissions(); XCTFail("A new connection cannot retire the old command session") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("cleanup could not be confirmed") == true) }
        do { _ = try await client.run(prompt: "next", threadID: "fixture-thread") { _ in }; XCTFail("Commands remain blocked") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("cleanup could not be confirmed") == true) }
        let requests = try await client.configuration()["requests"].array
        XCTAssertFalse(requests.contains { $0["method"].string == "turn/start" })
        await client.close()
    }

    func testConfirmedResourceRetirementAllowsFreshConnection() async throws {
        let client = CodexClient(settings: settings())
        let events = CodexTestEvents()
        let running = Task { try await client.run(prompt: "hold", threadID: nil) { await events.record($0) } }
        for _ in 0..<200 {
            if await events.threads.count == 1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let acknowledgedThreads = await events.threads.count
        XCTAssertEqual(acknowledgedThreads, 1)
        let firstPID = try await client.configuration()["fixturePID"]
        try await client.retirePermissions()
        do { _ = try await running.value; XCTFail("Retirement interrupts the active turn") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        let next = try await client.run(prompt: "next", threadID: "fixture-thread") { _ in }
        XCTAssertEqual(next.0, "answer next")
        let nextPID = try await client.configuration()["fixturePID"]
        XCTAssertNotEqual(firstPID, nextPID)
        try await client.retirePermissions()
    }

    func testClosingCompletedResourceSessionDoesNotClaimConfirmedRetirement() async throws {
        let client = CodexClient(settings: settings())
        _ = try await client.run(prompt: "completed", threadID: nil) { _ in }
        await client.close()
        do { try await client.retirePermissions(); XCTFail("Transport shutdown alone cannot confirm terminal cleanup") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("cleanup could not be confirmed") == true) }
    }

    func testFailedTerminalCleanupCannotBeClearedByReconnect() async throws {
        var config = settings(); config.arguments.append("reject-terminal-clean")
        let client = CodexClient(settings: config)
        _ = try await client.run(prompt: "completed", threadID: nil) { _ in }
        do { try await client.retirePermissions(); XCTFail("Failed cleanup must block retirement") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("cleanup could not be confirmed") == true) }
        _ = try await client.configuration()
        do { _ = try await client.run(prompt: "next", threadID: "fixture-thread") { _ in }; XCTFail("Reconnect must not reset failed cleanup") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("cleanup could not be confirmed") == true) }
        let requests = try await client.configuration()["requests"].array
        XCTAssertFalse(requests.contains { $0["method"].string == "turn/start" })
        await client.close()
    }

    func testCancelledPreparationDoesNotLeaveProcessInUse() async throws {
        let client = CodexClient(settings: settings())
        let task = Task { try await client.run(prompt: "hold", threadID: nil) { _ in } }
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch {}
        let next = try await client.run(prompt: "next", threadID: nil) { _ in }
        XCTAssertEqual(next.0, "answer next")
        await client.close()
    }

    func testMissingThreadIsNotSilentlyReplaced() async throws {
        let client = CodexClient(settings: settings())
        do { _ = try await client.run(prompt: "next", threadID: "missing-thread") { _ in }; XCTFail("Expected failure") } catch {}
        await client.close()
    }

    func testRuntimeVersionMismatchIsRejected() async throws {
        var config = settings(); config.expectedVersion = "0.157.01"
        let client = CodexClient(settings: config)
        do { _ = try await client.configuration(); XCTFail("Expected a version failure") }
        catch {
            guard case .localRequestFailed = error as? CodexAgentError else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertFalse((error as? CodexAgentError)?.userMessage.hasPrefix("Codex failed:") ?? true)
        }
        await client.close()
    }

    func testLateStopForFinishedRunCannotInterruptNewRun() async throws {
        let client = CodexClient(settings: settings()), log = CodexTestEvents()
        let oldID = UUID(), newID = UUID()
        _ = try await client.run(prompt: "old", threadID: nil, runID: oldID) { _ in }
        let running = Task { try await client.run(prompt: "hold", threadID: "fixture-thread", runID: newID) { await log.record($0) } }
        for _ in 0..<200 {
            if !(await log.texts).isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await client.interrupt(runID: oldID)
        await client.forceInterrupt(runID: oldID)
        let configuration = try await client.configuration()
        XCTAssertEqual(configuration["activeTurn"].string, "turn-2")
        await client.interrupt(runID: newID)
        do { _ = try await running.value; XCTFail("Expected interruption") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        await client.close()
    }

    func testStopDeliveredBeforeRunDoesNotStartProcess() async throws {
        let config = settings(), client = CodexClient(settings: config)
        let id = UUID()
        await client.interrupt(runID: id)
        do { _ = try await client.run(prompt: "hold", threadID: nil, runID: id) { _ in }; XCTFail("Expected cancellation") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.home.path))
        let next = try await client.run(prompt: "next", threadID: nil) { _ in }
        XCTAssertEqual(next.0, "answer next")
        await client.close()
    }

    func testOwnedConfigurationPreservesExistingContentsAndRejectsUserHome() throws {
        let config = settings()
        try config.prepare()
        let file = config.home.appendingPathComponent("config.toml")
        let generated = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(generated.contains("danger-full-access"))
        XCTAssertFalse(generated.contains("sandbox_mode"))
        try Data("model = \"custom\"\n".utf8).write(to: file)
        try config.prepare()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "model = \"custom\"\n")
        var unsafe = config
        unsafe.home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        XCTAssertThrowsError(try unsafe.prepare())
        XCTAssertNil(config.environment["OPENAI_API_KEY"])
        XCTAssertEqual(config.environment["CODEX_HOME"], config.home.path)
    }

    func testInstalledCodexLoadsOnlyAppOwnedDefaultsWithoutAnAgentTurn() async throws {
        guard let binary = CodexAppServer.executable() else { throw XCTSkip("No installed Codex executable") }
        var config = settings(); config.executable = binary
        config.arguments = ["app-server", "--listen", "stdio://"]
        let client = CodexClient(settings: config)
        do {
            let response = try await client.configuration()
            XCTAssertEqual(response["config"]["model"].string, "gpt-6-luna")
            XCTAssertEqual(response["config"]["approval_policy"], CodexRuntimeSettings.resourceApprovalPolicy)
            XCTAssertEqual(response["config"]["sandbox_mode"], .null)
            XCTAssertEqual(response["config"]["default_permissions"].string, CodexRuntimeSettings.resourceProfileName)
            await client.close()
        } catch { await client.close(); throw error }
        // Configuration only: no account login, model turn, or native tool call.
    }

    func testResourceRequestUsesOwningConversationWithoutCommandApproval() async throws {
        let config = settings(), conversation = UUID(), captured = CodexPermissionEvents()
        let client = CodexClient(settings: config, permissionRequest: { request in
            await captured.record(request)
            return .init(nativeResponse: .object(["permissions": .object(["fileSystem": .object(["read": .array([.string("/tmp/resource-fixture.txt")])])]), "scope": .string("session")]))
        })
        let result = try await client.run(prompt: "resource", threadID: nil, conversationID: conversation) { _ in }
        let requests = await captured.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.context.conversationID, conversation)
        XCTAssertEqual(requests.first?.context.threadID, "fixture-thread")
        XCTAssertEqual(requests.first?.context.turnID, "turn-1")
        XCTAssertTrue(result.0.contains("session"))
        let wire = try await client.configuration()["requests"].array
        let start = try XCTUnwrap(wire.first { $0["method"].string == "thread/start" })["params"]
        let turn = try XCTUnwrap(wire.first { $0["method"].string == "turn/start" })["params"]
        for params in [start, turn] {
            XCTAssertEqual(params["permissions"].string, CodexRuntimeSettings.resourceProfileName)
            XCTAssertEqual(params["approvalPolicy"], CodexRuntimeSettings.resourceApprovalPolicy)
            XCTAssertEqual(params["approvalsReviewer"].string, "user")
        }
        XCTAssertEqual(start["sandbox"], .null); XCTAssertEqual(turn["sandboxPolicy"], .null)
        XCTAssertFalse(wire.contains { $0["method"].string == "thread/inject_items" })
        try await client.retirePermissions()
    }

    func testResourceRequestWithoutOwningConversationIsDenied() async throws {
        let captured = CodexPermissionEvents()
        let client = CodexClient(settings: settings(), permissionRequest: { request in
            await captured.record(request); return .denied(.invalidRequest)
        })
        let result = try await client.run(prompt: "resource", threadID: nil) { _ in }
        XCTAssertTrue(result.0.contains("permissions"))
        let count = await captured.requests.count
        XCTAssertEqual(count, 0)
        await client.close()
    }

    func testDenialFeedbackIsAcknowledgedBeforeNativeDenialWithoutSteering() async throws {
        let client = CodexClient(settings: settings(), permissionRequest: { _ in .denied(.userDeclined) })
        let result = try await client.run(prompt: "resource", threadID: nil, conversationID: UUID()) { _ in }
        XCTAssertTrue(result.0.contains("permissions"))
        let wire = try await client.configuration()["requests"].array
        let feedbackIndex = try XCTUnwrap(wire.firstIndex { $0["method"].string == "thread/inject_items" })
        let responseIndex = try XCTUnwrap(wire.firstIndex { $0["method"].string == "fixture/resourceResponse" })
        XCTAssertLessThan(feedbackIndex, responseIndex)
        let item = try XCTUnwrap(wire[feedbackIndex]["params"]["items"].array.first)
        XCTAssertEqual(item["role"].string, "developer")
        XCTAssertTrue(item["content"].array.first?["text"].string?.contains("userDeclined") == true)
        XCTAssertEqual(wire[responseIndex]["params"], ResourcePermissionRequest.deniedResponse)
        XCTAssertFalse(wire.contains { $0["method"].string == "turn/steer" })
        try await client.retirePermissions()
    }

    func testFeedbackFailureStillDeniesResourceAccess() async throws {
        var config = settings(); config.arguments.append("reject-feedback")
        let client = CodexClient(settings: config, permissionRequest: { _ in .denied(.storageFailure) })
        let result = try await client.run(prompt: "resource", threadID: nil, conversationID: UUID()) { _ in }
        XCTAssertTrue(result.0.contains("permissions"))
        let wire = try await client.configuration()["requests"].array
        XCTAssertEqual(wire.first { $0["method"].string == "fixture/resourceResponse" }?["params"], ResourcePermissionRequest.deniedResponse)
        try await client.retirePermissions()
    }

    func testStopWhileFeedbackIsPendingDiscardsLatePermissionResponse() async throws {
        var config = settings(); config.arguments.append("hold-feedback")
        let client = CodexClient(settings: config, permissionRequest: { _ in .denied(.userDeclined) })
        let run = Task { try await client.run(prompt: "resource", threadID: nil, conversationID: UUID()) { _ in } }
        var feedbackPending = false
        for _ in 0..<100 {
            let wire = try await client.configuration()["requests"].array
            if wire.contains(where: { $0["method"].string == "thread/inject_items" }) { feedbackPending = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(feedbackPending)
        await client.interrupt()
        do { _ = try await run.value; XCTFail("Stopped turn must not complete") } catch {}
        let wire = try await client.configuration()["requests"].array
        XCTAssertFalse(wire.contains { $0["method"].string == "fixture/resourceResponse" })
        try await client.retirePermissions()
    }

    func testPermissionConfigurationFailurePreventsAnyTurnDispatch() async throws {
        var config = settings(); config.arguments.append("reject-permission-config")
        let client = CodexClient(settings: config)
        do { _ = try await client.run(prompt: "one", threadID: nil) { _ in }; XCTFail("Configuration failure must stop execution") }
        catch { XCTAssertNotNil(error as? CodexAgentError) }
        await client.close()
    }

    func testWrongActivePermissionProfilePreventsTurnDispatch() async throws {
        var config = settings(); config.arguments.append("wrong-permission-profile")
        let client = CodexClient(settings: config)
        do { _ = try await client.run(prompt: "one", threadID: nil) { _ in }; XCTFail("Unapplied profile must stop execution") }
        catch { XCTAssertTrue((error as? CodexAgentError)?.userMessage.contains("resource permissions") == true) }
        let wire = try await client.configuration()["requests"].array
        XCTAssertFalse(wire.contains { $0["method"].string == "turn/start" })
        await client.close()
    }

    func testCloseStopsTheOwnedProcessGroupIncludingTermIgnoringChild() async throws {
        var config = settings(); config.arguments.append("group-child")
        let heartbeat = config.home.deletingLastPathComponent().appendingPathComponent("child-heartbeat")
        let client = CodexClient(settings: config)
        _ = try await client.configuration()
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: heartbeat.path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: heartbeat.path))
        await client.close()
        try await Task.sleep(for: .milliseconds(30))
        let stopped = try Data(contentsOf: heartbeat)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(try Data(contentsOf: heartbeat), stopped)
    }
}

private actor CodexPermissionEvents {
    var requests: [ResourcePermissionRequest] = []
    func record(_ request: ResourcePermissionRequest) { requests.append(request) }
}
