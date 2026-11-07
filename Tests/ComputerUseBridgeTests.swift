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
    private func trackedBridge(configuration: ComputerUseConfiguration, maximumConnectionTurns: Int = 4095) -> ComputerUseBridge {
        let bridge = ComputerUseBridge(configuration: configuration, maximumConnectionTurns: maximumConnectionTurns)
        addTeardownBlock { try? await bridge.shutdown() }
        return bridge
    }
    private func identity(_ bridge: ComputerUseBridge, _ run: ComputerUseRun) async throws -> CodexJSON {
        let result = try await call(bridge, run, "identity")
        return try JSONDecoder().decode(CodexJSON.self, from: Data(try XCTUnwrap(result.array.first?["text"].string).utf8))
    }
    private func writePrivate(_ value: [String: String], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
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

    private func records(_ root: URL) throws -> [DiagnosticRecord] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.sorted { $0.sequence < $1.sequence }
    }

    func testHostCoordinatePolicyEnablesNativeInputOnlyWhenExplicitlyAllowed() async throws {
        for coordinatesAllowed in [false, true] {
            let directory = root(); defer { try? FileManager.default.removeItem(at: directory) }
            let bridge = trackedBridge(configuration: try fixture(directory))
            let run = ComputerUseRun(id: UUID())
            try await bridge.register(run, policy: .init(foregroundAllowed: true,
                visualGroundingEnabled: coordinatesAllowed))
            let reply = try await call(bridge, run, "policy")
            XCTAssertEqual(reply.array.first?["text"].string,
                coordinatesAllowed ? "allow:allow" : "allow:deny")
            try await bridge.end(run, reason: "turn-ended")
        }
    }
    func testNativeOnlyProviderKeepsInheritedEnvironmentPrivate() {
        let directory = URL(fileURLWithPath: "/private/runtime")
        let environment = ["HOME": "/Users/fixture", "PATH": "/usr/bin", "COMPANION_CUA_PROFILE": "old-authority", "TOKEN": "private"]
        let native = ComputerUseInstallation.configuration(root: directory, environment: environment)
        XCTAssertEqual(native.arguments, ["/private/runtime/upstream/bootstrap.py", "--profile", "/private/runtime/upstream/connection.json"])
        XCTAssertEqual(native.environment, ["HOME": "/Users/fixture", "PATH": "/usr/bin"])
        let checkpoint = ComputerUseInstallation.configuration(root: directory,
            environment: environment.merging(["COMPANION_CUA_DIAGNOSTIC_CHECKPOINT": "1"]) { _, proposed in proposed })
        XCTAssertEqual(checkpoint.environment["COMPANION_CUA_DIAGNOSTIC_CHECKPOINT"], "1")
        XCTAssertNil(checkpoint.environment["COMPANION_CUA_PROFILE"])
        let invalidCheckpoint = ComputerUseInstallation.configuration(root: directory,
            environment: ["COMPANION_CUA_DIAGNOSTIC_CHECKPOINT": "enabled", "TOKEN": "private"])
        XCTAssertTrue(invalidCheckpoint.environment.isEmpty)
    }

    func testTrustedCorrelationIsOutOfBandAndNestedAcrossAdmissionTransportAndCleanup() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let diagnosticRoot = root.appendingPathComponent("diagnostics")
        let store = DiagnosticStore(directory: diagnosticRoot)
        let run = ComputerUseRun(id: UUID()), callID = UUID()
        var diagnostic = store.context(interaction: UUID()); diagnostic.submissionID = UUID(); diagnostic.runID = run.id
        diagnostic.toolCallID = callID; diagnostic.spanID = UUID()
        let context = CodexToolContext(runID: run.id, threadID: "private-thread", turnID: "private-turn", toolCallID: callID,
            diagnosticContext: diagnostic, diagnostics: store)
        let bridge = trackedBridge(configuration: try fixture(root))
        try await bridge.register(run, policy: .init())
        let result = try await bridge.execute("js", arguments: .object(["code": .string("diagnostic-envelope")]), context: context)
        let value = try JSONDecoder().decode(CodexJSON.self, from: Data(try XCTUnwrap(result.array.first?["text"].string).utf8))
        XCTAssertEqual(value["meta"], .object(["dev.macvoicecompanion/diagnostics": context.diagnosticEnvelope]))
        XCTAssertEqual(value["argumentKeys"], .array([.string("code"), .string("lease")]))
        try await bridge.end(run)
        await store.flush()
        let rows = try records(diagnosticRoot)
        XCTAssertTrue(rows.allSatisfy { $0.context.toolCallID == callID && $0.context.runID == run.id })
        XCTAssertTrue(rows.contains { $0.event == "computerUseMCPReady" })
        XCTAssertTrue(rows.contains { $0.event == "computerUseAdmissionCompleted" })
        XCTAssertTrue(rows.contains { $0.event == "computerUseRetirementCompleted" })
        let request = try XCTUnwrap(rows.first { $0.event == "computerUseRequestStarted" && $0.details.computerUse?.operation == .js })
        XCTAssertNotNil(request.context.spanID); XCTAssertNotNil(request.context.parentSpanID)
        XCTAssertTrue(rows.contains { $0.context.spanID == request.context.parentSpanID })
        let metadata = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
        for excluded in ["private-thread", "private-turn", "diagnostic-envelope", "lease", "code"] {
            XCTAssertFalse(metadata.contains(excluded))
        }
    }

    func testBootstrapRefusalRetainsOriginalFailureCorrelationWithoutDispatchingJS() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let diagnosticRoot = root.appendingPathComponent("diagnostics"), run = ComputerUseRun(id: UUID())
        let store = DiagnosticStore(directory: diagnosticRoot)
        var diagnostic = store.context(interaction: UUID()); diagnostic.runID = run.id; diagnostic.toolCallID = UUID()
        let context = CodexToolContext(runID: run.id, threadID: "thread", turnID: "turn",
            toolCallID: try XCTUnwrap(diagnostic.toolCallID), diagnosticContext: diagnostic, diagnostics: store)
        let bridge = trackedBridge(configuration: try fixture(root, mode: "startup-failure"))
        try await bridge.register(run, policy: .init())
        do { _ = try await bridge.execute("js", arguments: .object(["code": .string("MUST_NOT_LOG")]), context: context); XCTFail("Expected bootstrap refusal") }
        catch { XCTAssertEqual((error as? ComputerUseIssue)?.delivery, "not_dispatched") }
        await store.flush()
        let rows = try records(diagnosticRoot)
        XCTAssertTrue(rows.contains { $0.details.computerUse?.failureCorrelationID == UUID(uuidString: "5d14a27b-91b3-4d3b-b2b7-454b1409c13b") })
        XCTAssertFalse(rows.contains { $0.event == "computerUseRequestStarted" && $0.details.computerUse?.operation == .js })
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(rows), as: UTF8.self).contains("MUST_NOT_LOG"))
    }

    func testStopAndReplacementKeepPendingToolTraceWithOriginalRun() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let diagnosticRoot = root.appendingPathComponent("diagnostics"), store = DiagnosticStore(directory: root.appendingPathComponent("diagnostics"))
        let bridge = trackedBridge(configuration: try fixture(root))
        let original = ComputerUseRun(id: UUID()), oldTool = UUID()
        var oldDiagnostic = store.context(interaction: UUID()); oldDiagnostic.runID = original.id; oldDiagnostic.toolCallID = oldTool
        let oldContext = CodexToolContext(runID: original.id, threadID: "thread", turnID: "old", toolCallID: oldTool,
            diagnosticContext: oldDiagnostic, diagnostics: store)
        try await bridge.register(original, policy: .init())
        let pending = Task { try await bridge.execute("js", arguments: .object(["code": .string("pending")]), context: oldContext) }
        try await waitFor("pending", in: root)
        try await bridge.end(original, reason: "stop")
        let replacement = ComputerUseRun(id: UUID()), newTool = UUID()
        var newDiagnostic = store.context(interaction: UUID()); newDiagnostic.runID = replacement.id; newDiagnostic.toolCallID = newTool
        let newContext = CodexToolContext(runID: replacement.id, threadID: "thread", turnID: "new", toolCallID: newTool,
            diagnosticContext: newDiagnostic, diagnostics: store)
        try await bridge.register(replacement, policy: .init())
        _ = try await bridge.execute("js", arguments: .object(["code": .string("echo")]), context: newContext)
        do { _ = try await pending.value; XCTFail("Stopped call must not succeed") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
        try await bridge.end(replacement)
        await store.flush()
        let rows = try records(diagnosticRoot), oldRows = rows.filter { $0.context.toolCallID == oldTool }
        XCTAssertTrue(oldRows.allSatisfy { $0.context.runID == original.id })
        XCTAssertTrue(oldRows.contains { $0.event == "computerUseToolFailed" && $0.details.outcome == .cancelled })
        XCTAssertFalse(oldRows.contains { $0.event == "computerUseToolCompleted" })
        XCTAssertTrue(rows.contains { $0.context.toolCallID == newTool && $0.context.runID == replacement.id && $0.event == "computerUseToolCompleted" })
    }

    func testStructuredFailureCorrelationSurvivesTransportWithoutParsingToolText() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let diagnosticRoot = root.appendingPathComponent("diagnostics"), store = DiagnosticStore(directory: root.appendingPathComponent("diagnostics"))
        let run = ComputerUseRun(id: UUID()), toolID = UUID()
        var diagnostic = store.context(interaction: UUID()); diagnostic.runID = run.id; diagnostic.toolCallID = toolID
        let context = CodexToolContext(runID: run.id, threadID: "thread", turnID: "turn", toolCallID: toolID,
            diagnosticContext: diagnostic, diagnostics: store)
        let bridge = trackedBridge(configuration: try fixture(root))
        try await bridge.register(run, policy: .init())
        do { _ = try await bridge.execute("js", arguments: .object(["code": .string("structured-failure")]), context: context); XCTFail("Expected tool failure") }
        catch { XCTAssertTrue(error is CodexToolOutputFailure) }
        _ = try await bridge.execute("js", arguments: .object(["code": .string("echo")]), context: context)
        try await bridge.end(run); await store.flush()
        let rows = try records(diagnosticRoot)
        let failed = try XCTUnwrap(rows.first { $0.event == "computerUseResponseReceived" && $0.details.computerUse?.operation == .js && $0.details.outcome == .failed })
        XCTAssertEqual(failed.context.toolCallID, toolID)
        XCTAssertEqual(failed.details.computerUse?.failureCorrelationID, UUID(uuidString: "09c39309-f862-415a-a32e-dac203ec5f17"))
        XCTAssertEqual(failed.details.computerUse?.delivery, .notDispatched)
        XCTAssertEqual(failed.details.computerUse?.cleanup, .notRequired)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(rows), as: UTF8.self).contains("fixture refusal"))
    }

    func testHostCleanupFailureResponseIsFailedInDiagnosticsAndSuccessfulRetryRemainsUsable() async throws {
        for mode in ["retry-cleanup", "retry-cleanup-issue"] {
            let root = root(); defer { try? FileManager.default.removeItem(at: root) }
            let diagnosticRoot = root.appendingPathComponent("diagnostics"), store = DiagnosticStore(directory: root.appendingPathComponent("diagnostics"))
            let run = ComputerUseRun(id: UUID()), toolID = UUID()
            var diagnostic = store.context(interaction: UUID()); diagnostic.runID = run.id; diagnostic.toolCallID = toolID
            let context = CodexToolContext(runID: run.id, threadID: "thread", turnID: "turn", toolCallID: toolID,
                diagnosticContext: diagnostic, diagnostics: store)
            let bridge = trackedBridge(configuration: try fixture(root, mode: mode))
            try await bridge.register(run, policy: .init())
            _ = try await bridge.execute("js", arguments: .object(["code": .string("echo")]), context: context)
            do { try await bridge.end(run); XCTFail("Expected unconfirmed cleanup") }
            catch {
                if mode == "retry-cleanup-issue" { XCTAssertEqual((error as? ComputerUseIssue)?.cleanup, "unconfirmed") }
                else { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
            }
            await store.flush()
            let initial = try records(diagnosticRoot)
            let response = try XCTUnwrap(initial.first { $0.event == "computerUseResponseReceived" && $0.details.computerUse?.operation == .end })
            XCTAssertEqual(response.details.computerUse?.channel, .host)
            XCTAssertEqual(response.details.outcome, .failed)
            if mode == "retry-cleanup-issue" {
                XCTAssertEqual(response.details.computerUse?.failureCorrelationID, UUID(uuidString: "09c39309-f862-415a-a32e-dac203ec5f17"))
                XCTAssertEqual(response.details.computerUse?.cleanup, .unconfirmed)
            } else { XCTAssertNil(response.details.computerUse?.failureCorrelationID) }
            XCTAssertFalse(initial.contains { $0.event == "computerUseRetirementCompleted" })
            try await bridge.end(run)
            await store.flush()
            let final = try records(diagnosticRoot)
            let responses = final.filter { $0.event == "computerUseResponseReceived" && $0.details.computerUse?.operation == .end }
            XCTAssertEqual(responses.map { $0.details.outcome }, [.failed, .completed])
            XCTAssertTrue(final.contains { $0.event == "computerUseRetirementCompleted" })
        }
    }

    func testFencedControlStillPermitsTextOnlyTurnRetirement() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root, mode: "bad-cleanup")), old = ComputerUseRun(id: UUID())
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
        let bridge = trackedBridge(configuration: try fixture(root, mode: "retry-cleanup")), old = ComputerUseRun(id: UUID())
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
        let bridge = trackedBridge(configuration: try fixture(root, mode: "startup-client"))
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
        let bridge = trackedBridge(configuration: try fixture(root, mode: "startup-client-crash"))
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
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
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
    func testConfirmedTurnsReuseProcessWithFreshLeasesAndDisconnectClosesIt() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root))
        let first = ComputerUseRun(id: UUID())
        try await bridge.begin(first, policy: .init())
        let original = try await identity(bridge, first)
        try await bridge.end(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
        let second = ComputerUseRun(id: UUID())
        try await bridge.begin(second, policy: .init())
        let next = try await identity(bridge, second)
        XCTAssertEqual(original["pid"], next["pid"])
        XCTAssertNotEqual(original["lease"], next["lease"])
        do { _ = try await call(bridge, first, "echo"); XCTFail("Old run inherited the warm connection") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
        try await bridge.end(second)
        try await bridge.disconnect()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
        let third = ComputerUseRun(id: UUID())
        try await bridge.begin(third, policy: .init())
        let replacement = try await identity(bridge, third)
        XCTAssertNotEqual(original["pid"], replacement["pid"])
        try await bridge.end(third)
    }
    func testWarmConnectionRotatesBeforePolicyOrInstalledProfileChangesApply() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        var configuration = try fixture(root)
        let profile = root.appendingPathComponent("profile.json")
        configuration.profileURL = profile
        try writePrivate(["release": "first", "selectedApps": "fixture.A"], to: profile)
        let bridge = trackedBridge(configuration: configuration)
        var identities: [CodexJSON] = []
        for index in 0..<4 {
            if index == 2 { try writePrivate(["release": "second", "selectedApps": "fixture.A"], to: profile) }
            if index == 3 { try writePrivate(["release": "second", "selectedApps": "fixture.B"], to: profile) }
            let run = ComputerUseRun(id: UUID()), policy = ComputerControlPolicy(foregroundAllowed: index > 0)
            try await bridge.begin(run, policy: policy)
            identities.append(try await identity(bridge, run))
            let result = try await call(bridge, run, "policy")
            XCTAssertEqual(result.array.first?["text"].string, index == 0 ? "deny:deny" : "allow:deny")
            try await bridge.end(run)
        }
        let pids = identities.compactMap { value -> Int? in
            if case .integer(let pid) = value["pid"] { return pid }
            return nil
        }
        XCTAssertEqual(Set(pids).count, 4)
    }
    func testNativeProfileRevisionIgnoresUnrelatedFilesAndRejectsBrowserConfiguration() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        var configuration = try fixture(root)
        let profile = root.appendingPathComponent("profile.json")
        configuration.profileURL = profile
        try writePrivate(["provider": "upstream", "release": "first"], to: profile)
        let initial = try configuration.launchRevision()
        let unrelated = root.appendingPathComponent("browser-config.json")
        try writePrivate(["pairedProfileId": "ignored"], to: unrelated)
        XCTAssertEqual(initial, try configuration.launchRevision())
        try writePrivate(["provider": "upstream", "release": "second"], to: profile)
        XCTAssertNotEqual(initial, try configuration.launchRevision())
        try writePrivate(["provider": "upstream", "browserMode": "paired"], to: profile)
        XCTAssertThrowsError(try configuration.launchRevision())
    }
    func testCompleteLargeRuntimeInventoryCanParticipateInWarmConnectionRevision() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        var configuration = try fixture(root)
        let profile = root.appendingPathComponent("profile.json")
        let files = Dictionary(uniqueKeysWithValues: (0..<60000).map {
            ("node_modules/dependency-\($0)/dist/index.js", String(repeating: "a", count: 64))
        })
        let bytes = try JSONSerialization.data(withJSONObject: ["version": 1, "provider": "upstream", "release": "fixture", "files": files])
        XCTAssertGreaterThan(bytes.count, 4 * 1024 * 1024, "Exercise a complete dependency inventory comparable to the installed manifest")
        try bytes.write(to: profile)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profile.path)
        configuration.profileURL = profile
        XCTAssertNotNil(try configuration.launchRevision())
    }
    func testConnectionCapacityRotatesOnlyAfterConfirmedIdle() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root), maximumConnectionTurns: 2)
        var identities: [CodexJSON] = []
        for _ in 0..<3 {
            let run = ComputerUseRun(id: UUID())
            try await bridge.begin(run, policy: .init())
            identities.append(try await identity(bridge, run))
            try await bridge.end(run)
        }
        XCTAssertEqual(identities[0]["pid"], identities[1]["pid"])
        XCTAssertNotEqual(identities[1]["pid"], identities[2]["pid"])
    }
    func testIdleChildCrashCanBeReplacedAfterConfirmedHostRetirement() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root)), first = ComputerUseRun(id: UUID())
        try await bridge.begin(first, policy: .init())
        let original = try await identity(bridge, first)
        try await bridge.end(first)
        guard case .integer(let value) = original["pid"], let pid = Int32(exactly: value) else { return XCTFail("Missing fixture PID") }
        XCTAssertEqual(kill(pid, SIGKILL), 0)
        for _ in 0..<300 {
            if kill(pid, 0) == -1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(kill(pid, 0), -1, "The exact owned idle child must be reaped")
        let next = ComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init())
        let replacement = try await identity(bridge, next)
        XCTAssertNotEqual(original["pid"], replacement["pid"])
        try await bridge.end(next)
    }
    func testNewRunWaitsForIdleDisconnectionWithoutBeingRevoked() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root, mode: "delayed-exit")), first = ComputerUseRun(id: UUID())
        try await bridge.begin(first, policy: .init())
        let original = try await identity(bridge, first)
        try await bridge.end(first)
        let disconnect = Task { try await bridge.disconnect() }
        try await waitFor("closing", in: root)
        let next = ComputerUseRun(id: UUID())
        try await bridge.register(next, policy: .init())
        let result = try await identity(bridge, next)
        try await disconnect.value
        XCTAssertNotEqual(original["pid"], result["pid"])
        try next.check()
        try await bridge.end(next)
    }
    func testWarmTransportDiagnosticsKeepEachRequestWithItsCurrentRun() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let diagnosticRoot = root.appendingPathComponent("diagnostics"), store = DiagnosticStore(directory: diagnosticRoot)
        let bridge = trackedBridge(configuration: try fixture(root)), runs = [ComputerUseRun(id: UUID()), ComputerUseRun(id: UUID())]
        var callIDs: [UUID] = []
        for run in runs {
            let callID = UUID(); callIDs.append(callID)
            var diagnostic = store.context(interaction: UUID()); diagnostic.runID = run.id; diagnostic.toolCallID = callID
            let context = CodexToolContext(runID: run.id, threadID: "thread", turnID: run.id.uuidString, toolCallID: callID,
                diagnosticContext: diagnostic, diagnostics: store)
            try await bridge.register(run, policy: .init())
            _ = try await bridge.execute("js", arguments: .object(["code": .string("echo")]), context: context)
            try await bridge.end(run)
        }
        try await bridge.disconnect()
        await store.flush()
        let rows = try records(diagnosticRoot)
        let startups = rows.filter { $0.event == "computerUseMCPReady" }
        XCTAssertEqual(startups.count, 1)
        XCTAssertEqual(startups.first?.context.runID, runs[0].id)
        let requests = rows.filter { $0.event == "computerUseRequestStarted" && $0.details.computerUse?.operation == .js }
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map(\.context.runID), runs.map { Optional($0.id) })
        XCTAssertEqual(requests.map(\.context.toolCallID), callIDs.map(Optional.init))
        XCTAssertFalse(rows.contains { $0.event == "computerUseCloseStarted" }, "Idle disconnect has no stale turn attribution")
    }
    func testDisabledRunRefusesWithoutStartingHelper() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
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
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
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
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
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
        let bridge = trackedBridge(configuration: try fixture(root)), old = ComputerUseRun(id: UUID())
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

    func testStopWhileBeginIsInFlightRetiresLateAuthorityBeforeReusingConnection() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root, mode: "delayed-begin")), run = ComputerUseRun(id: UUID())
        let opening = Task { try await bridge.begin(run, policy: .init()) }
        try await waitFor("begin", in: root)
        run.revoke()
        try await bridge.end(run, reason: "stop")
        do { try await opening.value; XCTFail("Retired begin published a lease") } catch { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
        XCTAssertThrowsError(try run.check())
        let next = ComputerUseRun(id: UUID())
        try await bridge.begin(next, policy: .init())
        _ = try await call(bridge, next, "echo")
        try await bridge.end(next)
        try await bridge.disconnect()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
    }

    func testLostAdmissionAcknowledgementStaysFencedEvenAfterZeroExit() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root, mode: "lost-begin")), run = ComputerUseRun(id: UUID())
        do { try await bridge.begin(run, policy: .init()); XCTFail("Missing begin acknowledgement admitted") } catch { }
        do { try await bridge.reconnect(); XCTFail("Zero exit cleared an unproven admission") } catch { }
        let chat = ComputerUseRun(id: UUID())
        try await bridge.register(chat, policy: .init())
        try await bridge.end(chat)
        do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Unproven fence removed") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
    }

    func testCancelledBeginRetiresLateAuthorityBeforeDisconnect() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root, mode: "delayed-begin")), run = ComputerUseRun(id: UUID())
        let opening = Task { try await bridge.begin(run, policy: .init()) }
        try await waitFor("begin", in: root)
        opening.cancel()
        do { try await opening.value; XCTFail("Cancelled begin published a lease") } catch { }
        try await bridge.end(run, reason: "stop")
        XCTAssertThrowsError(try run.check())
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
        try await bridge.disconnect()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("exited").path))
    }

    func testCleanupRefusalFencesReplacement() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root, mode: "bad-cleanup")), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        do { try await bridge.end(run); XCTFail("Unconfirmed cleanup passed") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Fenced connection reused") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
    }

    func testJsExecutionDeadlineDoesNotInheritShortTransportTimeout() {
        let baseline = Duration.seconds(40)
        XCTAssertEqual(ComputerUseTransport.evaluationTransportTimeout(
            name: "js", arguments: .object(["timeout_ms": .integer(60_000)]), base: baseline), .seconds(75))
        XCTAssertEqual(ComputerUseTransport.evaluationTransportTimeout(
            name: "js", arguments: .object(["timeout_ms": .integer(90_000)]), base: baseline), .seconds(105))
        XCTAssertEqual(ComputerUseTransport.evaluationTransportTimeout(
            name: "js", arguments: .object([:]), base: baseline), baseline)
        XCTAssertEqual(ComputerUseTransport.evaluationTransportTimeout(
            name: "js_reset", arguments: .object(["timeout_ms": .integer(90_000)]), base: baseline), baseline)
        XCTAssertEqual(ComputerUseTransport.evaluationTransportTimeout(
            name: "js", arguments: .object(["timeout_ms": .integer(90_001)]), base: baseline), baseline)
    }
    func testTimeoutAndCrashDoNotReplayOrAllowReplacement() async throws {
        for code in ["pending", "crash"] {
            let root = root(); defer { try? FileManager.default.removeItem(at: root) }
            let bridge = trackedBridge(configuration: try fixture(root, timeout: .milliseconds(200))), run = ComputerUseRun(id: UUID())
            try await bridge.begin(run, policy: .init())
            do { _ = try await call(bridge, run, code); XCTFail("Expected \(code) failure") } catch { }
            XCTAssertThrowsError(try run.check())
            do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Uncertain cleanup replaced") }
            catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        }
    }

    func testShutdownRetiresActiveRunAndRefusesAnother() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        try await bridge.shutdown()
        XCTAssertThrowsError(try run.check())
        do { try await bridge.begin(ComputerUseRun(id: UUID()), policy: .init()); XCTFail("Closed bridge reopened") }
        catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
    }

    func testCancelledToolRetiresThroughHostAndAllowsConfirmedRecovery() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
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
        let bridge = trackedBridge(configuration: try fixture(root))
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

    func testDirectAndNestedRoutesUseOneProcessAndLease() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root)), run = ComputerUseRun(id: UUID())
        try await bridge.register(run, policy: .init())
        let tools = bridge.tools
        let nested = try XCTUnwrap(tools.first { $0.matches(namespace: nil, name: "cua_repl_js") })
        let direct = try XCTUnwrap(tools.first { $0.matches(namespace: "cua_repl", name: "js") })
        let arguments: CodexJSON = .object(["code": .string("identity")])
        let first = try await nested.invoke(arguments, context(run))
        let second = try await direct.invoke(arguments, context(run))
        XCTAssertEqual(first, second, "Both routes must see the same process and active lease")
        try await bridge.end(run)
        do {
            _ = try await direct.invoke(arguments, context(run)); XCTFail("Direct alias cannot outlive its run")
        } catch { }
        try await bridge.shutdown()
    }

    func testDirectAliasesShareCanonicalHandlerAndDoNotMatchForeignNamespaces() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let bridge = trackedBridge(configuration: try fixture(root))
        let tools = bridge.tools
        let definitions = CodexDynamicTool.definitions(tools)
        XCTAssertEqual(definitions.count, 2)
        XCTAssertTrue(definitions.allSatisfy { $0["type"].string == "function" })
        XCTAssertEqual(definitions.map { $0["name"].string }, ["cua_repl_js", "cua_repl_js_reset"])
        XCTAssertTrue(tools[0].matches(namespace: "cua_repl", name: "js"))
        XCTAssertTrue(tools[0].matches(namespace: nil, name: "cua_repl_js"))
        XCTAssertTrue(tools[0].matches(namespace: "companion_cua", name: "js"))
        XCTAssertTrue(tools[1].matches(namespace: "companion_cua", name: "js_reset"))
        XCTAssertEqual(definitions[0]["inputSchema"], tools[0].inputSchema)
        XCTAssertEqual(definitions[1]["inputSchema"], tools[1].inputSchema)
        XCTAssertFalse(tools[0].matches(namespace: "foreign", name: "cua_repl_js"))
        XCTAssertFalse(tools[0].matches(namespace: nil, name: "js"))
        let settings = CodexRuntimeSettings.standard
        XCTAssertTrue(settings.launchArguments.contains("agents.enabled=false"))
        XCTAssertTrue(settings.launchArguments.contains("features.multi_agent=false"))
        XCTAssertTrue(settings.launchArguments.contains("features.multi_agent_v2=false"))
        for flag in ["features.code_mode.enabled=false", "features.code_mode_only=false", "features.goals=false",
                     "features.current_time_reminder=false", "features.sleep_tool=false"] {
            XCTAssertTrue(settings.launchArguments.contains(flag))
        }
    }

    func testRenamedToolsDispatchNewAndPersistedLegacyNamesWithoutReplacingConversation() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let config = codex(root), bridge = trackedBridge(configuration: try fixture(root))
        XCTAssertEqual(bridge.tools.map { $0.definition["name"].string }, ["cua_repl_js", "cua_repl_js_reset"])
        XCTAssertEqual(bridge.tools[0].definition["inputSchema"]["properties"]["timeout_ms"]["maximum"], .integer(90000))
        let worker = CodexAppServer(settings: config, diagnostics: nil, computerUse: bridge)
        var thread: String?
        for (prompt, expected) in [("companion-tool:echo", "echo"), ("companion-legacy-tool:echo", "echo"),
                                   ("companion-direct-tool:echo", "echo"), ("companion-old-direct-tool:echo", "echo"), ("companion-reset", "reset"), ("companion-direct-reset", "reset"), ("companion-old-direct-reset", "reset"), ("companion-legacy-reset", "reset")] {
            let result = try await worker.run(prompt: prompt, threadID: thread, scene: nil, workspace: config.scratch, onDelta: { _ in })
            if let thread { XCTAssertEqual(result.threadID, thread) }
            thread = result.threadID
            let response = try JSONDecoder().decode(CodexJSON.self, from: Data(result.text.utf8))
            XCTAssertEqual(response["success"], .bool(true), prompt)
            XCTAssertEqual(response["contentItems"].array.first?["text"].string, expected, prompt)
        }
        await worker.shutdown()
    }

    func testActualAppServerStopAndRecovery() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let config = codex(root), bridge = trackedBridge(configuration: try fixture(root))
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
        let config = codex(root), bridge = trackedBridge(configuration: try fixture(root, mode: "bad-cleanup"))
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
        let config = codex(root), bridge = trackedBridge(configuration: try fixture(root))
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
        let store = DiagnosticStore(directory: root.appendingPathComponent("diagnostics"))
        var diagnostic = store.context(interaction: UUID()); diagnostic.submissionID = UUID()
        let tool = CodexDynamicTool(name: "fixture", description: "fixture", inputSchema: .object([:]), runWithContext: { _, context in
            guard FileManager.default.fileExists(atPath: marker.path) else { throw ComputerUseFailure.invalidResponse }
            try Data(context.turnID.utf8).write(to: root.appendingPathComponent("invoked"))
            try JSONEncoder().encode(context.diagnosticEnvelope).write(to: root.appendingPathComponent("tool-context"))
            return .array([])
        })
        let client = CodexClient(settings: codex(root), tools: [tool], diagnostics: store)
        let runID = UUID()
        let early = try await client.run(prompt: "early-tool", threadID: nil, runID: runID, diagnosticContext: diagnostic) { _ in }
        XCTAssertEqual(early.0, "early tool response received")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("invoked").path))
        try FileManager.default.removeItem(at: root.appendingPathComponent("invoked"))
        _ = try await client.run(prompt: "foreign-tool", threadID: early.1) { _ in }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("invoked").path))
        await client.close()
        await store.flush()
        let envelope = try JSONDecoder().decode(CodexJSON.self, from: Data(contentsOf: root.appendingPathComponent("tool-context")))
        let localToolID = try XCTUnwrap(envelope["toolCallID"].string.flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(envelope["runID"], .string(runID.uuidString))
        XCTAssertEqual(envelope["interactionID"], diagnostic.interactionID.map { .string($0.uuidString) })
        let rows = try records(root.appendingPathComponent("diagnostics"))
        let linked = rows.filter { $0.context.toolCallID == localToolID }
        XCTAssertTrue(linked.contains { $0.event == "toolReceived" })
        XCTAssertTrue(linked.contains { $0.event == "toolAdmitted" })
        XCTAssertTrue(linked.contains { $0.event == "toolCompleted" })
        XCTAssertTrue(linked.allSatisfy { $0.context.runID == runID && $0.context.interactionID == diagnostic.interactionID })
        XCTAssertTrue(rows.contains { $0.event == "toolFailed" && $0.details.outcome == .rejected && $0.context.toolCallID != localToolID })
    }
}
