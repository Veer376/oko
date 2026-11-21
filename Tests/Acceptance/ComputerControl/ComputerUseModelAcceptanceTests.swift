import AppKit
import ApplicationServices
import XCTest
@testable import Oko

/// Explicit live-provider gate. A supplied voice-style transcript is used;
/// microphone capture and an actual spoken request remain manual acceptance.
@MainActor
final class ComputerUseModelAcceptanceTests: XCTestCase {
    func testSignedHarnessTaskStopAndRecovery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_CUA_MODEL_ACCEPTANCE"] == "1" else {
            throw XCTSkip("Requires specific signed desktop and live model authorization")
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw XCTSkip("Existing Oko macOS permissions are required")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_CUA_SCRIPT_RESULT"]))
        let root = output.deletingLastPathComponent().appendingPathComponent("Model API \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let document = root.appendingPathComponent("Oko model fixture.rtf")
        let initial = NSAttributedString(string: "Disposable model fixture", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        try initial.data(from: .init(location: 0, length: initial.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: document)
        var editor: NSRunningApplication?
        let consent = ComputerUseConsentPanel()
        var agent: CodexAgentCoordinator?
        let authorization = ChatGPTAuthorization()
        var result = ScriptCellResult()
        var sessions: [ComputerUseScriptSession] = []
        var calls: [ComputerUseCallDiagnostic] = []
        var stage = "model readiness"
        do {
            // Fail with the actual account condition before waiting for a card.
            // The installed app may own the exclusive credential-store lease.
            _ = try await authorization.modelSelection()
            stage = "fixture readiness"
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false; options.addsToRecentItems = false; options.createsNewApplicationInstance = true
            let opened = try await NSWorkspace.shared.open([document], withApplicationAt:
                XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")), configuration: options)
            editor = opened
            let (target, body) = try await ready(opened.processIdentifier, document: document)
            let bridge = ComputerUseBridge { context, record in
                let operations = ComputerUseOperations(driver: .init(configuration: try .bundled()),
                    access: .init(store: consent.store, context: context), select: { .success(target) },
                    validate: { candidate in
                        candidate.processID == target.processID && candidate.windowID == target.windowID &&
                        ComputerUseOperations.sameWindow(candidate)
                    },
                    record: { calls.append($0); record($0) })
                let session = ComputerUseScriptSession(configuration: try .bundled(), operations: operations)
                sessions.append(session)
                return session
            }
            var settings = CodexRuntimeSettings.standard
            settings.scratch = root.appendingPathComponent("Scratch")
            let runtime = OkoAgentRuntime(client: .init(authorizer: authorization), model: settings.openAIModel,
                effort: settings.effort.rawValue, commands: .init(settings: settings), permissionStore: consent.store,
                configuration: { try await authorization.modelSelection(model: $0, effort: $1) },
                modelCatalog: { try await authorization.models(refresh: $0) })
            let defaults = try XCTUnwrap(UserDefaults(suiteName: "OkoNativeModelAcceptance.\(UUID())"))
            let coordinator = CodexAgentCoordinator(defaults: defaults, settings: settings, harness: runtime,
                computerUse: bridge, permissionStore: consent.store, publish: { _ in })
            agent = coordinator
            consent.store.isContextCurrent = { [weak coordinator] in coordinator?.isCurrentPermissionContext($0) == true }
            let expected = "Oko slice five verified"
            let targetData = "TextEdit window \(target.windowID) of process \(target.processID), named \(document.lastPathComponent)"
            stage = "model reaching App consent"
            coordinator.submit("Using the native computer-use tool, replace the entire text in the disposable \(targetData) with exactly \(expected). Verify the text, then answer briefly. Use only this fixture window and native computer use.",
                origin: .voice(UUID()), controlPolicy: .init())
            for _ in 0..<1800 {
                if !consent.store.pending.isEmpty { break }
                guard coordinator.display.phase.isRunning else { throw ComputerUseProcessFailure.unavailable }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard !consent.store.pending.isEmpty else { throw ComputerUseProcessFailure.timedOut }
            stage = "App consent"
            try await consent.allowFixtureApp("com.apple.TextEdit")
            stage = "live model edit"
            try await settled(coordinator)
            guard coordinator.display.phase == .completed, attribute(body, kAXValueAttribute) as? String == expected,
                  coordinator.timeline.items.contains(where: { $0.toolPresentation.kind == .computer }) else {
                throw ComputerUseProcessFailure.unavailable
            }
            let cardsAfterEdit = consent.cards.count
            let priorSessions = sessions.count
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            stage = "mid-cell Stop"
            coordinator.submit("This is an authorized cancellation test on the same disposable fixture. Call cua_repl_js exactly once with code await cua.sleep(60000); and title Waiting in fixture. Do not perform any app input. The test will press Stop while that cell is waiting.",
                controlPolicy: .init())
            for _ in 0..<1200 {
                if sessions.count > priorSessions, sessions.last?.isSleeping == true { break }
                guard coordinator.display.phase.isRunning else { throw ComputerUseProcessFailure.unavailable }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard sessions.count > priorSessions, sessions.last?.isSleeping == true else {
                throw ComputerUseProcessFailure.timedOut
            }
            coordinator.interrupt()
            try await settled(coordinator)
            guard coordinator.display.phase == .interrupted,
                  attribute(body, kAXValueAttribute) as? String == expected else { throw ComputerUseProcessFailure.unavailable }
            stage = "recovery"
            coordinator.submit("Use native computer use to read the same disposable \(targetData). Confirm its text is still \(expected). Make no edits.",
                controlPolicy: .init())
            try await settled(coordinator)
            guard coordinator.display.phase == .completed,
                  attribute(body, kAXValueAttribute) as? String == expected,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == front else {
                throw ComputerUseProcessFailure.unavailable
            }
            await coordinator.shutdown()
            guard sessions.allSatisfy({ $0.helperProcessIdentifier == nil }) else { throw ComputerUseProcessFailure.cleanupUnconfirmed }
            result.value = .object(["backend": .string("harness"), "input": .string("supplied voice-style transcript; no microphone"),
                "editVerified": .bool(true), "stopVerified": .bool(true), "recoveryVerified": .bool(true),
                "cardsAfterEdit": .number(Double(cardsAfterEdit)), "cardsTotal": .number(Double(consent.cards.count)),
                "nativeCalls": .number(Double(calls.count)), "helpersExited": .bool(true)])
        } catch {
            // Account errors are allowlisted by ChatGPTAuthError. Never persist
            // arbitrary provider text, model output, code or observed app text.
            let detail = (error as? ChatGPTAuthError)?.localizedDescription ?? String(describing: type(of: error))
            result.value = .object(["stage": .string(stage), "cards": .number(Double(consent.cards.count)),
                "nativeCalls": .number(Double(calls.count)), "sessions": .number(Double(sessions.count)),
                "phase": agent.map { .string(String(describing: $0.display.phase)) } ?? .null])
            let message = "Signed model acceptance failed at \(stage): \(detail)"
            result.failure = .init(.unavailable, message: message)
            XCTFail(message)
        }
        await agent?.shutdown()
        await authorization.shutdown()
        consent.close()
        if let editor {
            if !editor.isTerminated { editor.forceTerminate() }
            for _ in 0..<100 {
                if editor.isTerminated { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(editor.isTerminated)
        }
        try ComputerUseScriptDebug.write(result, to: output)
    }

    private func settled(_ agent: CodexAgentCoordinator) async throws {
        for _ in 0..<1800 {
            if !agent.display.phase.isRunning && agent.display.phase != .stopping { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        agent.interrupt()
        throw ComputerUseProcessFailure.timedOut
    }
    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private func ready(_ pid: Int32, document: URL) async throws -> (SceneTarget, AXUIElement) {
        let native = ComputerUseNativeEnvironment()
        func body(_ element: AXUIElement, depth: Int = 0) -> AXUIElement? {
            guard depth < 25 else { return nil }
            if attribute(element, kAXRoleAttribute) as? String == kAXTextAreaRole { return element }
            for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                if let result = body(child, depth: depth + 1) { return result }
            }
            return nil
        }
        for _ in 0..<100 {
            let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
            let windows = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
            if let ax = windows.first(where: {
                (attribute($0, kAXDocumentAttribute) as? String).flatMap(URL.init(string:))?.resolvingSymlinksInPath() == document.resolvingSymlinksInPath()
            }), let text = body(ax) {
                for row in rows where row[kCGWindowOwnerPID as String] as? Int32 == pid {
                    if let id = row[kCGWindowNumber as String] as? UInt32,
                       let target = native.window(pid, id), target.title.contains(document.lastPathComponent) { return (target, text) }
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ComputerUseProcessFailure.timedOut
    }
}
