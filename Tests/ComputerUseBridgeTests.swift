import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class ComputerUseBridgeTests: XCTestCase {
    private func fixture(_ root: URL, mode: String = "", timeout: Duration = .seconds(3)) throws -> ComputerUseConfiguration {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/computer_use_server.py")
        return .init(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [path.path, mode],
                     environment: ["COMPUTER_USE_FIXTURE_ROOT": root.path], requestTimeout: timeout)
    }
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("computer-use-wire-\(UUID())") }
    private func context(_ run: ComputerUseRun) -> CodexToolContext {
        .init(runID: run.id, threadID: "fixture-thread", turnID: "fixture-turn")
    }
    private func call(_ bridge: ComputerUseBridge, _ run: ComputerUseRun, _ code: String) async throws -> CodexJSON {
        try await bridge.execute("js", arguments: .object(["code": .string(code)]), context: context(run))
    }
    private func waitFor(_ name: String, in root: URL) async throws {
        for _ in 0..<300 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Missing fixture marker: \(name)"); throw ComputerUseFailure.timedOut
    }
    private func codex(_ root: URL) -> CodexRuntimeSettings {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/codex_app_server.py")
        return .init(home: root.appendingPathComponent("Codex"), scratch: root.appendingPathComponent("Scratch"),
                     executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [path.path])
    }

    func testFencedControlStillPermitsTextOnlyTurnRetirement() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "bad-cleanup")), old = ComputerUseRun(id: UUID())
        try await bridge.begin(old, policy: .init())
        do { try await bridge.end(old); XCTFail("Cleanup must fail") } catch { }
        let next = ComputerUseRun(id: UUID())
        try await bridge.register(next, policy: .init())
        do { _ = try await call(bridge, next, "echo"); XCTFail("Fenced native control admitted") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        try await bridge.end(next)
    }

    func testFailedRetirementJoinsConcurrentAttemptsThenReconnectRetriesExactLease() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "retry-cleanup")), old = ComputerUseRun(id: UUID())
        try await bridge.begin(old, policy: .init())
        let a = Task { try await bridge.end(old) }
        try await waitFor("retirement-1", in: root)
        let b = Task { try await bridge.end(old) }
        for task in [a, b] {
            do { try await task.value; XCTFail("First cleanup must fail") }
            catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("retirement-2").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path), "Retry channel must stay open")
        _ = try await bridge.reconnect()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("retirement-2").path))
        let next = ComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init())
        do { _ = try await call(bridge, old, "echo"); XCTFail("Old callback inherited authority") } catch { }
        _ = try await call(bridge, next, "echo")
        // New fixture intentionally fails its first cleanup too.
        do { try await bridge.end(next) } catch { try await bridge.end(next) }
    }

    func testBlockerMetadataIsBoundedAndPreservedForDisplayAndAgentOutput() throws {
        let legacy: CodexJSON = .object(["code": .string("competing_client"), "phase": .string("readiness"), "delivery": .string("not_dispatched"), "cleanup": .string("not_required"), "recovery": .string("wait_for_owner"), "correlationID": .string(UUID().uuidString)])
        XCTAssertNil(try XCTUnwrap(ComputerUseIssue(legacy)).blocker)
        guard case .object(var fields) = legacy else { return XCTFail("fixture") }
        fields["blocker"] = .object(["kind": .string("registered_connection"), "pid": .integer(123), "token": .string("MUST_NOT_FORWARD")])
        let issue = try XCTUnwrap(ComputerUseIssue(.object(fields)))
        XCTAssertEqual(issue.blocker?.pid, 123)
        XCTAssertTrue(issue.localizedDescription.contains("PID 123"))
        XCTAssertTrue(issue.localizedDescription.contains("Disconnect"))
        XCTAssertTrue(issue.localizedDescription.contains("incompatible"))
        XCTAssertFalse(issue.localizedDescription.contains("single-client access"))
        XCTAssertEqual(issue.wireValue["blocker"], .object(["kind": .string("registered_connection"), "pid": .integer(123)]))
        for invalid: CodexJSON in [.null, .object(["kind": .string("unknown")]), .object(["kind": .string("desktop_owner"), "pid": .integer(0)]), .object(["kind": .string("desktop_owner"), "pid": .string("123")])] {
            fields["blocker"] = invalid
            XCTAssertNil(ComputerUseIssue(.object(fields)))
        }
    }

    func testForeignControllerGuidanceDoesNotSuggestLocalStopCanReleaseIt() throws {
        let fields: CodexJSON = .object(["code": .string("competing_client"), "phase": .string("readiness"), "delivery": .string("not_dispatched"), "cleanup": .string("not_required"), "recovery": .string("wait_for_owner"), "correlationID": .string(UUID().uuidString), "blocker": .object(["kind": .string("desktop_owner"), "pid": .integer(123)])])
        let issue = try XCTUnwrap(ComputerUseIssue(fields))
        XCTAssertTrue(issue.localizedDescription.contains("from its own client"))
        XCTAssertFalse(issue.localizedDescription.contains("or use Stop"))
    }

    func testRegisteredClientStartupRefusalDoesNotBecomeAnUncertainLocalSession() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "startup-client"))
        for _ in 0..<2 {
            do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Registered client must refuse") }
            catch let issue as ComputerUseIssue {
                XCTAssertEqual(issue.code, "competing_client")
                XCTAssertEqual(issue.blocker?.kind, "registered_connection")
                XCTAssertEqual(issue.blocker?.pid, 123)
                XCTAssertEqual(issue.cleanup, "not_required")
            }
        }
    }

    func testForeignUnconfirmedStartupCleanupDoesNotInventLocalTurnOwnership() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "startup-client-crash"))
        for _ in 0..<2 {
            do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Foreign cleanup remains fenced") }
            catch let issue as ComputerUseIssue {
                XCTAssertEqual(issue.code, "cleanup_unconfirmed")
                XCTAssertEqual(issue.blocker?.kind, "registered_connection")
                XCTAssertEqual(issue.delivery, "not_dispatched")
                XCTAssertEqual(issue.cleanup, "unconfirmed")
            }
        }
        try await bridge.shutdown()
    }

    func testTypedBootstrapFailureSurvivesBeforeMCPHandshake() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ComputerUseTransport()
        do { try await transport.open(fixture(root, mode: "startup-failure")); XCTFail("Startup failure hidden") }
        catch let issue as ComputerUseIssue {
            XCTAssertEqual(issue.code, "policy_expired")
            XCTAssertEqual(issue.delivery, "not_dispatched")
            XCTAssertEqual(issue.recovery, "reconnect")
        }
    }

    func testPreparingFreshWorkerDoesNotPublishUndurableThread() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let settings = codex(root), worker = CodexAppServer(settings: settings, diagnostics: nil)
        let conversation = CodexConversation(runtimeHome: settings.home.path, workspace: settings.scratch.path)
        let prepared = try await worker.prepare(conversation: conversation)
        XCTAssertNil(prepared)
        let answer = try await worker.run(prompt: "fresh", threadID: nil, scene: nil, workspace: settings.scratch, onDelta: { _ in })
        XCTAssertFalse(answer.threadID.isEmpty)
        await worker.shutdown()
    }

    func testLazyRegistrationDoesNotLaunchForChatOrRetiredRun() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.register(run, policy: .init())
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
        try await bridge.end(run)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
        let next = ComputerUseRun(id: UUID())
        try await bridge.register(next, policy: .init())
        _ = try await call(bridge, next, "echo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
        try await bridge.end(next)
    }
    func testDisabledRunRefusesWithoutStartingHelper() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.register(run, policy: .init(enabled: false))
        do { _ = try await call(bridge, run, "echo"); XCTFail("Disabled control admitted") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .unavailable) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path))
        try await bridge.end(run)
    }
    func testLegacyRuntimeMetadataRemainsRedacted() {
        let runtime = "Computer control runtime for this accepted turn (data; old turn sessions are revoked):\n" + "{\"sessionFile\":\"/private/session\",\"foregroundAllowed\":true}"
        let row = CodexTimelineProjection.item(.object(["id": .string("u"), "type": .string("userMessage"), "content": .array([
            .object(["type": .string("text"), "text": .string("Create a note")]),
            .object(["type": .string("text"), "text": .string(runtime)])])]), turnID: "t")
        XCTAssertEqual(row?.text, "Create a note"); XCTAssertEqual(row?.controlForegroundAllowed, true)
    }

    func testRealInheritedDescriptorAndMCPHandshake() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ComputerUseTransport()
        try await transport.open(fixture(root))
        let begun = try await transport.control("begin", fields: ["turnId": .string("one"), "ttlMs": .integer(1000)])
        let lease = try XCTUnwrap(begun["lease"].string)
        let response = try await transport.call("js", arguments: .object(["code": .string("echo"), "lease": .string(lease)]))
        XCTAssertEqual(response["content"].array.first?["text"].string, "echo")
        let ended = try await transport.control("end", fields: ["lease": .string(lease), "reason": .string("turn_end")])
        XCTAssertEqual(ended["cleanup"].string, "confirmed")
        try await transport.close()
        try await transport.close()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
        let pid = try XCTUnwrap(Int32(String(contentsOf: root.appendingPathComponent("started"), encoding: .utf8)))
        XCTAssertEqual(kill(pid, 0), -1, "Owned child must be reaped")
    }

    func testRunPolicyOutputConversionAndErrorContent() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        let policy = try await call(bridge, run, "policy")
        XCTAssertEqual(policy.array.first?["text"].string, "deny:deny")
        let image = try await call(bridge, run, "image")
        XCTAssertEqual(image.array.first?["type"].string, "inputImage")
        XCTAssertEqual(image.array.first?["imageUrl"].string, "data:image/png;base64,aGVsbG8=")
        do { _ = try await call(bridge, run, "failure"); XCTFail("MCP isError must not become success") }
        catch let error as CodexToolOutputFailure { XCTAssertEqual(error.content.array.first?["text"].string, "failure") }
        let reset = try await bridge.execute("js_reset", arguments: .object([:]), context: context(run))
        XCTAssertEqual(reset.array.first?["text"].string, "reset")
        let receipt = try await call(bridge, run, "receipt")
        let metadataText = try XCTUnwrap(receipt.array.last?["text"].string)
        let metadata = try JSONDecoder().decode(CodexJSON.self, from: Data(metadataText.utf8))
        XCTAssertEqual(metadata["computerUse"]["outcome"].string, "unknown")
        XCTAssertEqual(metadata["computerUse"]["nativePending"], .integer(1))
        try await bridge.end(run)
        XCTAssertThrowsError(try run.check())
    }

    func testForeignRunAndInjectedCapabilityRefuseBeforeDispatch() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        do { _ = try await call(bridge, ComputerUseRun(id: UUID()), "pending"); XCTFail("Wrong run accepted") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
        do {
            _ = try await bridge.execute("js", arguments: .object(["code": .string("pending"), "lease": .string("injected")]), context: context(run))
            XCTFail("Caller supplied capability accepted")
        } catch { XCTAssertEqual(error as? ComputerUseFailure, .invalidResponse) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("pending").path))
        try await bridge.end(run)
    }

    func testHostStopRetiresBlockedCellAndFreshRunDoesNotRenewOldCallback() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), old = ComputerUseRun(id: UUID())
        try await bridge.begin(old, policy: .init())
        let pending = Task { try await self.call(bridge, old, "pending") }
        try await waitFor("pending", in: root)
        old.revoke()
        try await bridge.end(old, reason: "stop")
        do { _ = try await pending.value; XCTFail("Stopped cell published output") } catch { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("end-stop").path))
        let next = ComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init(foregroundAllowed: true, visualGroundingEnabled: true))
        do { _ = try await call(bridge, old, "pending"); XCTFail("Old callback inherited new run") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
        let result = try await call(bridge, next, "policy")
        XCTAssertEqual(result.array.first?["text"].string, "allow:allow")
        try await bridge.end(next)
    }

    func testStopWhileBeginIsInFlightClosesProcessWithoutPublishingAuthority() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "delayed-begin")), run = ComputerUseRun(id: UUID())
        let opening = Task { try await bridge.begin(run, policy: .init()) }
        try await waitFor("begin", in: root)
        run.revoke()
        try await bridge.end(run, reason: "stop")
        do { try await opening.value; XCTFail("Retired begin published a lease") } catch { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
    }

    func testLostAdmissionAcknowledgementStaysFencedEvenAfterZeroExit() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "lost-begin")), run = ComputerUseRun(id: UUID())
        do { try await bridge.begin(run, policy: .init()); XCTFail("Missing begin acknowledgement admitted") } catch { }
        do { try await bridge.reconnect(); XCTFail("Zero exit cleared an unproven admission") } catch { }
        let chat = ComputerUseRun(id: UUID())
        try await bridge.register(chat, policy: .init())
        try await bridge.end(chat)
        do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Unproven fence removed") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
    }

    func testCancelledBeginClosesProcessWithoutPublishingAuthority() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "delayed-begin")), run = ComputerUseRun(id: UUID())
        let opening = Task { try await bridge.begin(run, policy: .init()) }
        try await waitFor("begin", in: root)
        opening.cancel()
        do { try await opening.value; XCTFail("Cancelled begin published a lease") } catch { }
        try await bridge.end(run, reason: "stop")
        XCTAssertThrowsError(try run.check())
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
    }

    func testCleanupRefusalFencesReplacement() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root, mode: "bad-cleanup")), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        do { try await bridge.end(run); XCTFail("Unconfirmed cleanup passed") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Fenced connection reused") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
    }

    func testTimeoutAndCrashDoNotReplayOrAllowReplacement() async throws {
        for code in ["pending", "crash"] {
            let root = root(); defer { try? FileManager.default.removeItem(at: root) }
            let bridge = ComputerUseBridge(configuration: try fixture(root, timeout: .milliseconds(200))), run = ComputerUseRun(id: UUID())
            try await bridge.begin(run, policy: .init())
            do { _ = try await call(bridge, run, code); XCTFail("Expected \(code) failure") } catch { }
            XCTAssertThrowsError(try run.check())
            do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Uncertain cleanup replaced") }
            catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        }
    }

    func testShutdownRetiresActiveRunAndRefusesAnother() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        try await bridge.shutdown()
        XCTAssertThrowsError(try run.check())
        do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Closed bridge reopened") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
    }

    func testCancelledToolRetiresThroughHostAndAllowsConfirmedRecovery() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = ComputerUseBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        let pending = Task { try await self.call(bridge, run, "pending") }
        try await waitFor("pending", in: root)
        pending.cancel()
        do { _ = try await pending.value; XCTFail("Cancelled callback returned output") } catch { }
        try await bridge.end(run, reason: "stop")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("end-stop").path))
        let next = ComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init())
        try await bridge.end(next)
    }

    func testActualAppServerToolWireAndTerminalRetirement() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let config = codex(root)
        let bridge = ComputerUseBridge(configuration: try fixture(root))
        let worker = CodexAppServer(settings: config, diagnostics: nil, computerUse: bridge)
        let result = try await worker.run(prompt: "companion-tool:failure", threadID: nil, scene: nil, workspace: config.scratch, onDelta: { _ in })
        let response = try JSONDecoder().decode(CodexJSON.self, from: Data(result.text.utf8))
        XCTAssertEqual(response["success"], .bool(false))
        XCTAssertEqual(response["contentItems"].array.first?["text"].string, "failure")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("end-turn_end").path))
        let next = try await worker.run(prompt: "companion-tool:echo", threadID: result.threadID, scene: nil, workspace: config.scratch, onDelta: { _ in })
        XCTAssertTrue(next.text.contains("echo"))
        await worker.shutdown()
    }

    func testActualAppServerStopAndRecovery() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let config = codex(root), bridge = ComputerUseBridge(configuration: try fixture(root))
        let worker = CodexAppServer(settings: config, diagnostics: nil, computerUse: bridge)
        let running = Task { try await worker.run(prompt: "companion-tool:pending", threadID: nil, scene: nil, workspace: config.scratch, onDelta: { _ in }) }
        try await waitFor("pending", in: root)
        worker.stop()
        do { _ = try await running.value; XCTFail("Stopped run returned success") }
        catch { XCTAssertEqual(error as? CodexAgentError, .interrupted) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("end-stop").path))
        let result = try await worker.run(prompt: "companion-tool:echo", threadID: "fixture-thread", scene: nil, workspace: config.scratch, onDelta: { _ in })
        XCTAssertTrue(result.text.contains("echo"))
        await worker.shutdown()
    }

    func testWorkerReplacementPreservesCleanupFence() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let config = codex(root), bridge = ComputerUseBridge(configuration: try fixture(root, mode: "bad-cleanup"))
        let first = CodexAppServer(settings: config, diagnostics: nil, computerUse: bridge)
        do { _ = try await first.run(prompt: "companion-tool:echo", threadID: nil, scene: nil, workspace: config.scratch, onDelta: { _ in }); XCTFail("Expected cleanup refusal") }
        catch { }
        await first.shutdown()
        let initialPID = try String(contentsOf: root.appendingPathComponent("started"), encoding: .utf8)
        let replacement = CodexAppServer(settings: config, diagnostics: nil, computerUse: bridge)
        do { _ = try await replacement.run(prompt: "companion-tool:pending", threadID: nil, scene: nil, workspace: config.scratch, onDelta: { _ in }); XCTFail("Worker replacement bypassed cleanup fence") }
        catch { }
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("started"), encoding: .utf8), initialPID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("pending").path))
        await replacement.shutdown()
    }

    func testRetiredWorkerShutdownDoesNotStopReplacementRun() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let config = codex(root), bridge = ComputerUseBridge(configuration: try fixture(root))
        let first = CodexAppServer(settings: config, diagnostics: nil, computerUse: bridge)
        _ = try await first.run(prompt: "companion-tool:echo", threadID: nil, scene: nil, workspace: config.scratch, onDelta: { _ in })
        let next = ComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init())
        await first.shutdown()
        let value = try await call(bridge, next, "echo")
        XCTAssertEqual(value.array.first?["text"].string, "echo")
        try await bridge.end(next)
    }

    func testToolBeforeAcknowledgementWaitsAndForeignTurnNeverInvokes() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("tool-acknowledged")
        let tool = CodexDynamicTool(name: "fixture", description: "fixture", inputSchema: .object([:]), runWithContext: { _, context in
            guard FileManager.default.fileExists(atPath: marker.path) else { throw ComputerUseFailure.invalidResponse }
            try Data(context.turnID.utf8).write(to: root.appendingPathComponent("invoked"))
            return .array([])
        })
        let client = CodexClient(settings: codex(root), tools: [tool])
        let early = try await client.run(prompt: "early-tool", threadID: nil) { _ in }
        XCTAssertEqual(early.0, "early tool response received")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("invoked").path))
        try FileManager.default.removeItem(at: root.appendingPathComponent("invoked"))
        _ = try await client.run(prompt: "foreign-tool", threadID: early.1) { _ in }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("invoked").path))
        await client.close()
    }
}
