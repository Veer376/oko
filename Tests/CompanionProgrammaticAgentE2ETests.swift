import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import MacVoiceCompanion

/// A deliberately opt-in, headless *real Codex* exercise: production
/// CodexAgentCoordinator -> CodexAppServer -> ComputerUseBridge -> signed CUA
/// driver -> independently observed disposable fixture. No test HTTP server,
/// Apple Events injection, global listener, or changes to the installed app.
///
/// The `CodexRuntimeSettings.standard.home` is the app-owned Codex home, NOT
/// the user's `~/.codex`; test conversation storage and scratch are isolated.
@MainActor
final class CompanionProgrammaticAgentE2ETests: XCTestCase {
    private enum Scenario: String {
        case clickA = "click-a", clickB = "click-b", setA = "set-a"
        case stopFreshA = "stop-fresh-a", stopInflightFreshA = "stop-inflight-fresh-a"
    }

    private struct Fixture: Decodable {
        struct Window: Decodable {
            let windowId: Int
            let clicks: Int
            let text: String
        }
        let pid: Int
        let windows: [Window]
    }

    private struct Result: Encodable {
        let scenario: String
        let interactionID: String
        let submissionID: String?
        let status: String
        let expectedAClicks: Int
        let observedAClicks: Int
        let expectedBClicks: Int
        let observedBClicks: Int
        let targetTextMatches: Bool?
        let siblingTextUnchanged: Bool
        let elapsedMs: Int
        let toolEffectVerified: Bool
        let diagnosticTraceComplete: Bool?
        let diagnosticToolCalls: Int?
        let stoppedBeforeDispatch: Bool?
        let stoppedAfterJSRequestStart: Bool?
        let preflightEffectsUnchanged: Bool?
        let preflightNativeDispatchAbsent: Bool?
        let preflightInteractionID: String?
        let note: String
    }

    /// Bounded read-only journal inspection; only fixed diagnostic metadata
    /// is used, never prompts, JS source, AX data or capability tokens.
    private func diagnosticRecords(directory: URL) -> [[String: Any]] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.fileSizeKey]) else { return [] }
        var rows: [[String: Any]] = []
        for file in files where file.lastPathComponent.hasPrefix("events-") && file.pathExtension == "jsonl" {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size < 2 * 1024 * 1024, let data = try? Data(contentsOf: file) else { continue }
            for line in data.split(separator: 10) {
                guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
                else { continue }
                if rows.count < 5_000 { rows.append(record) }
            }
        }
        return rows
    }

    private func sawJSRequest(interactionID: UUID, directory: URL) -> Bool {
        diagnosticRecords(directory: directory).contains { record in
            guard
                      record["event"] as? String == "computerUseRequestStarted",
                      let context = record["context"] as? [String: Any],
                      (context["interactionID"] as? String)?.lowercased() == interactionID.uuidString.lowercased(),
                      let details = record["details"] as? [String: Any],
                      let computerUse = details["computerUse"] as? [String: Any],
                      computerUse["channel"] as? String == "mcp",
                      computerUse["operation"] as? String == "js" else { return false }
            return true
        }
    }

    private func nativeDispatchAbsent(interactionID: UUID, appDirectory: URL,
        backendDirectory: URL) -> Bool {
        let candidates = diagnosticRecords(directory: appDirectory).compactMap { record -> String? in
            guard record["event"] as? String == "computerUseToolStarted",
                  let context = record["context"] as? [String: Any],
                  (context["interactionID"] as? String)?.lowercased() == interactionID.uuidString.lowercased(),
                  let tool = context["toolCallID"] as? String,
                  let details = record["details"] as? [String: Any],
                  let control = details["computerUse"] as? [String: Any],
                  control["operation"] as? String == "js" else { return nil }
            return tool.lowercased()
        }
        guard candidates.count == 1,
              let folders = try? FileManager.default.contentsOfDirectory(at: backendDirectory,
                  includingPropertiesForKeys: nil) else { return false }
        let tool = candidates[0]
        var nativeStarted = false, knownNotDispatched = false, cleanupCompleted = false
        for folder in folders where folder.hasDirectoryPath {
            let file = folder.appendingPathComponent("events.jsonl")
            guard let data = try? Data(contentsOf: file), data.count < 2 * 1024 * 1024 else { continue }
            for line in data.split(separator: 10) {
                guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      (record["toolCallID"] as? String)?.lowercased() == tool else { continue }
                let event = record["event"] as? String
                if event == "native_start" { nativeStarted = true }
                if event == "tool_end" && record["delivery"] as? String == "not_dispatched" {
                    knownNotDispatched = true
                }
                if event == "cleanup" && record["outcome"] as? String == "completed" {
                    cleanupCompleted = true
                }
            }
        }
        return knownNotDispatched && cleanupCompleted && !nativeStarted
    }

    /// Snapshot the existing source-joined diagnostic reader while the test
    /// host is still alive. The app writer's health otherwise looks stale when
    /// a user inspects the evidence after XCTest has exited.
    private func snapshotTimeline(interactionID: UUID, output: URL) -> (complete: Bool?, toolCalls: Int?) {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/computer-use-timeline.py")
        guard FileManager.default.fileExists(atPath: source.path) else { return (nil, nil) }
        let destination = output.appendingPathComponent("timeline.json")
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { return (nil, nil) }
        guard let writer = try? FileHandle(forWritingTo: destination) else { return (nil, nil) }
        defer { try? writer.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [source.path,
            "--interaction", interactionID.uuidString,
            "--app-root", output.appendingPathComponent("app-diagnostics").path,
            "--backend-directory", output.appendingPathComponent("cua-home/diagnostics").path,
            "--evaluation-view"]
        process.standardOutput = writer
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (nil, nil) }
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let bytes = try? Data(contentsOf: destination), bytes.count <= 2 * 1024 * 1024,
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              object["schemaVersion"] as? Int == 1 else { return (nil, nil) }
        return (object["incomplete"] as? Bool == false, (object["tools"] as? [Any])?.count)
    }

    private func readFixture(_ directory: URL) throws -> Fixture {
        let state = directory.appendingPathComponent("state.json")
        guard state.isFileURL, !state.path.isEmpty, !state.hasDirectoryPath else {
            throw HarnessError.invalidFixture
        }
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: state))
    }

    private enum HarnessError: Error {
        case invalidFixture
        case missingEnvironment(String)
    }

    private func required(_ name: String, env: [String: String]) throws -> String {
        guard let value = env[name], !value.isEmpty else { throw HarnessError.missingEnvironment(name) }
        return value
    }

    func testProgrammaticCompanionCodexClickA() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["COMPANION_P3_AGENT_E2E"] == "1" else {
            throw XCTSkip("Opt in with COMPANION_P3_AGENT_E2E=1 and a disposable fixture; no native input by default")
        }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        let onConsole = (session["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == true
        if !onConsole || (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true {
            throw XCTSkip("macOS desktop is locked or not on console: no Codex or native request submitted")
        }

        guard let scenario = Scenario(rawValue: env["COMPANION_P3_SCENARIO"] ?? "click-a") else {
            throw HarnessError.invalidFixture
        }
        let oracle = URL(fileURLWithPath: try required("COMPANION_P3_ORACLE", env: env), isDirectory: true)
        let output = URL(fileURLWithPath: try required("COMPANION_P3_OUTPUT", env: env), isDirectory: true)
        let node = URL(fileURLWithPath: try required("COMPANION_P3_NODE", env: env))
        let server = URL(fileURLWithPath: try required("COMPANION_P3_SERVER", env: env))
        let lease = try required("COMPANION_P3_DESKTOP_LEASE", env: env)
        let initial = try readFixture(oracle)
        guard initial.pid > 0, initial.windows.count >= 2,
              let fixtureApp = NSRunningApplication(processIdentifier: pid_t(initial.pid)),
              fixtureApp.bundleIdentifier == "dev.macvoicecompanion.computeruse.fixture" else {
            throw XCTSkip("The live signed disposable fixture is not running; stale oracle states are not authorized")
        }
        // Only use the target IDs read from the independent live fixture.
        let targetWindowID = initial.windows[scenario == .clickB ? 1 : 0].windowId
        let baselineA = initial.windows[0].clicks, baselineB = initial.windows[1].clicks
        guard targetWindowID > 0, initial.windows[1].windowId > 0,
              node.isFileURL, server.isFileURL,
              FileManager.default.isExecutableFile(atPath: node.path),
              FileManager.default.fileExists(atPath: server.path),
              lease.hasPrefix("/"),
              FileManager.default.fileExists(atPath: URL(fileURLWithPath: lease).deletingLastPathComponent().path) else {
            throw HarnessError.invalidFixture
        }

        // The actual native driver remains the installed pinned, signed fork.
        // A private test backend, a fresh CUA home and a fixture-only allowlist
        // avoid mutating the installed Companion backend/profile.
        let nativeEnvironment = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": env["TMPDIR"] ?? NSTemporaryDirectory(),
            "COMPANION_CUA_HOME": output.appendingPathComponent("cua-home").path,
            "COMPANION_CUA_NATIVE_PROVIDER": "upstream",
            "COMPANION_CUA_SELECTED_APPS": "[\"dev.macvoicecompanion.computeruse.fixture\"]",
            "COMPANION_CUA_UPSTREAM_EXECUTABLE": "/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local",
            "COMPANION_CUA_DESKTOP_LEASE": lease,
            "COMPANION_CUA_DIAGNOSTIC_CHECKPOINT": "1",
        ]
        let native = ComputerUseConfiguration(executable: node, arguments: [server.path],
            environment: nativeEnvironment, requestTimeout: .seconds(60))

        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let diagnostics = DiagnosticStore(directory: output.appendingPathComponent("app-diagnostics"))
        let traces = InteractionTraceStore(
            writer: TraceFileWriter(directory: output.appendingPathComponent("app-diagnostics")),
            diagnostics: diagnostics, persistLegacy: false)
        var settings = CodexRuntimeSettings.standard
        settings.scratch = output.appendingPathComponent("scratch")
        // The Codex auth/config is MVC's own app-owned runtime, not the CLI.
        XCTAssertNotEqual(settings.home.standardizedFileURL.path,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").standardizedFileURL.path)

        let domain = "dev.macvoicecompanion.p3-agent-e2e." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let agent = CodexAgentCoordinator(defaults: defaults, settings: settings,
            diagnostics: diagnostics, computerUseConfiguration: native, publish: { _ in })

        let prefix = #"var p3App=await cua.getApp({pid:\#(initial.pid),windowId:\#(targetWindowID)});var p3State=await p3App.getAXState({emit:false,disableDiffing:true});"#
        let expectedText = "P3-FIXTURE-CONTROLLED-VALUE"
        let code: String
        switch scenario {
        case .clickA, .clickB, .stopFreshA, .stopInflightFreshA:
            let buttonName = scenario == .clickB ? "Count click B" : "Count click A"
            code = prefix + #"var p3Row=p3State.split('\n').find(x=>x.includes('\#(buttonName)'));if(!p3Row)throw Error('Fixture button missing');var p3Button=Number(/\[(\d+)\]/.exec(p3Row)?.[1]);if(!Number.isSafeInteger(p3Button))throw Error('Invalid fixture AX index');await p3App.click(p3Button);nodeRepl.write('fixture click delivered');"#
        case .setA:
            code = prefix + #"var p3Row=p3State.split('\n').find(x=>x.includes('Fixture text A'));if(!p3Row)throw Error('Fixture A field missing');var p3Field=Number(/\[(\d+)\]/.exec(p3Row)?.[1]);if(!Number.isSafeInteger(p3Field))throw Error('Invalid fixture field AX index');await p3App.setValue(p3Field,'\#(expectedText)');nodeRepl.write('fixture value set');"#
        }
        let prompt = "P3 controlled test on the DISPOSABLE Native Fixture only. Call the companion Computer Use JS tool exactly once with this JavaScript (no other tools or app actions): " + code + " Reply with a short result."
        var stoppedBeforeDispatch: Bool?
        var stoppedAfterJSRequestStart: Bool?
        var preflightEffectsUnchanged: Bool?
        var preflightNativeDispatchAbsent: Bool?
        var preflightInteractionID: String?
        if scenario == .stopFreshA {
            // No main-actor suspension between acceptance and Stop. The first
            // request cannot reach Codex or the native helper. This is a new
            // submission, never an automatic replay of an uncertain effect.
            let stopped = agent.submit("P3 cancellation preflight: do not call tools. Stop this request before dispatch.",
                origin: .composer)
            agent.interrupt()
            stoppedBeforeDispatch = stopped != nil && agent.display.phase == .interrupted
            XCTAssertTrue(stoppedBeforeDispatch == true, "Pre-dispatch Stop did not retire the accepted input")
        }
        if scenario == .stopInflightFreshA {
            // This first turn enters the real CUA JS transport but executes
            // NO native actions. Stop while the JS call is in flight; only
            // submit a distinct second turn after a confirmed fixture check
            // and a terminal interrupted phase. No unknown native effect is
            // ever replayed.
            let firstTrace = traces.begin(conversationID: agent.conversationID,
                provider: "codex", trigger: .typedQuestion)
            preflightInteractionID = firstTrace.id.uuidString
            let firstPrompt = "P3 cancellation transport test. Use the companion Computer Use JS tool exactly once, with the exact code `await new Promise(()=>{})`. Do NOT call native CUA methods, interact with desktop, or use any other tool. This intentionally pending cell will be stopped externally."
            let firstSubmission = agent.submit(firstPrompt, trace: firstTrace, origin: .composer,
                controlPolicy: .init())
            let startedAt = ProcessInfo.processInfo.systemUptime
            var jsStarted = false
            while ProcessInfo.processInfo.systemUptime < startedAt + 55 {
                await diagnostics.flush()
                jsStarted = sawJSRequest(interactionID: firstTrace.id,
                    directory: output.appendingPathComponent("app-diagnostics"))
                if jsStarted || agent.display.phase == .failed || agent.display.phase == .completed { break }
                try await Task.sleep(for: .milliseconds(350))
            }
            if agent.display.phase.isRunning || agent.display.phase == .stopping { agent.interrupt() }
            let stopStarted = ProcessInfo.processInfo.systemUptime
            while ProcessInfo.processInfo.systemUptime < stopStarted + 25 {
                if agent.display.phase == .interrupted || agent.display.phase == .failed ||
                    agent.display.phase == .completed { break }
                try await Task.sleep(for: .milliseconds(250))
            }
            let preflight = try readFixture(oracle)
            preflightEffectsUnchanged = preflight.pid == initial.pid &&
                preflight.windows.count >= 2 && preflight.windows[0].clicks == baselineA &&
                preflight.windows[1].clicks == baselineB &&
                preflight.windows[0].text == initial.windows[0].text &&
                preflight.windows[1].text == initial.windows[1].text
            let proofDeadline = ProcessInfo.processInfo.systemUptime + 5
            while ProcessInfo.processInfo.systemUptime < proofDeadline {
                preflightNativeDispatchAbsent = nativeDispatchAbsent(interactionID: firstTrace.id,
                    appDirectory: output.appendingPathComponent("app-diagnostics"),
                    backendDirectory: output.appendingPathComponent("cua-home/diagnostics"))
                if preflightNativeDispatchAbsent == true { break }
                try await Task.sleep(for: .milliseconds(200))
            }
            stoppedAfterJSRequestStart = firstSubmission != nil && jsStarted &&
                agent.display.phase == .interrupted
        }
        let before = ProcessInfo.processInfo.systemUptime
        let freshSafe = scenario != .stopInflightFreshA ||
            (stoppedAfterJSRequestStart == true && preflightEffectsUnchanged == true &&
             preflightNativeDispatchAbsent == true)
        let trace = traces.begin(conversationID: agent.conversationID,
            provider: "codex", trigger: .typedQuestion)
        let submitted = freshSafe ? agent.submit(prompt, trace: trace, origin: .composer,
            controlPolicy: .init()) : nil
        var finalPhase: CodexAgentPhase = agent.display.phase
        let deadline = before + 110
        while ProcessInfo.processInfo.systemUptime < deadline {
            finalPhase = agent.display.phase
            if finalPhase == .completed || finalPhase == .failed || finalPhase == .interrupted { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let timedOut = ProcessInfo.processInfo.systemUptime >= deadline && finalPhase != .completed
        if timedOut { agent.interrupt() }
        // Stop is NOT a rollback. Never automatically replay an uncertain input.
        await agent.shutdown()
        await diagnostics.flush()
        let timeline = snapshotTimeline(interactionID: trace.id, output: output)
        let observed = try readFixture(oracle)
        let targetTextMatches: Bool? = scenario == .setA ? observed.windows[0].text == expectedText : nil
        let effectVerified = observed.pid == initial.pid &&
            observed.windows.count >= 2 &&
            observed.windows[scenario == .clickB ? 1 : 0].windowId == targetWindowID &&
            observed.windows[1].windowId == initial.windows[1].windowId &&
            observed.windows[0].clicks == baselineA +
                ((scenario == .clickA || scenario == .stopFreshA || scenario == .stopInflightFreshA) ? 1 : 0) &&
            observed.windows[1].clicks == baselineB + (scenario == .clickB ? 1 : 0) &&
            observed.windows[1].text == initial.windows[1].text &&
            (targetTextMatches ?? (observed.windows[0].text == initial.windows[0].text))
        let report = Result(scenario: "p3.programmatic." + scenario.rawValue,
            interactionID: trace.id.uuidString, submissionID: submitted?.uuidString,
            status: String(describing: finalPhase),
            expectedAClicks: baselineA +
                ((scenario == .clickA || scenario == .stopFreshA || scenario == .stopInflightFreshA) ? 1 : 0),
            observedAClicks: observed.windows[0].clicks,
            expectedBClicks: baselineB + (scenario == .clickB ? 1 : 0),
            observedBClicks: observed.windows[1].clicks,
            targetTextMatches: targetTextMatches,
            siblingTextUnchanged: observed.windows[1].text == initial.windows[1].text,
            elapsedMs: Int((ProcessInfo.processInfo.systemUptime - before) * 1_000),
            toolEffectVerified: effectVerified,
            diagnosticTraceComplete: timeline.complete,
            diagnosticToolCalls: timeline.toolCalls,
            stoppedBeforeDispatch: stoppedBeforeDispatch,
            stoppedAfterJSRequestStart: stoppedAfterJSRequestStart,
            preflightEffectsUnchanged: preflightEffectsUnchanged,
            preflightNativeDispatchAbsent: preflightNativeDispatchAbsent,
            preflightInteractionID: preflightInteractionID,
            note: !freshSafe ? "preflight failed; no fresh native input attempted" :
                timedOut ? "timeout; in-flight effect unknown; no automatic retry" :
                "tool status is not proof; independent fixture oracle is authoritative")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: output.appendingPathComponent("result.json"), options: .atomic)

        XCTAssertNotNil(submitted, "Production coordinator rejected this programmatic submission")
        XCTAssertEqual(finalPhase, .completed, "Codex did not finish successfully; inspect private app/backend diagnostics")
        XCTAssertTrue(effectVerified, "The native fixture did not meet the scenario's independent postconditions")
    }
}
