import Foundation
import XCTest
@testable import Oko

/// Composer -> ownership queue -> real stdio fixture -> typed image input.
/// No screen/microphone/provider access and no real agent execution.
@MainActor
final class SidePanelSubmissionIntegrationTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    func testComposerSendsExactlyTheStagedImageAndDoesNotRecaptureFollowup() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AttachmentStore(root: root.appendingPathComponent("Attachments"))
        let composer = ComposerModel(store: store)
        await composer.stagePastedImage(png)
        let shown = try XCTUnwrap(composer.attachments.first)
        composer.text = "inspect-input"
        let submission = try XCTUnwrap(composer.takeSubmission())
        XCTAssertTrue(composer.attachments.isEmpty)
        XCTAssertNil(composer.context)

        let suite = "SidePanelIntegration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = fixtureSettings(root)
        let session = CodexAgentCoordinator(defaults: defaults, settings: settings,
            makeWorker: { CodexAppServer(settings: settings, diagnostics: nil) }, publish: { _ in })
        session.submit(submission.text, scene: submission.scene, attachments: submission.attachments)
        await wait { session.display.phase == .completed || session.display.phase == .failed }
        XCTAssertEqual(session.display.phase, .completed, session.display.error ?? "")
        let wire = try JSONDecoder().decode(JSONValue.self, from: Data(session.display.answer.utf8))
        let image = try XCTUnwrap(wire.array.first { $0["type"].string == "localImage" })
        XCTAssertEqual(image["path"].string, shown.path)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: shown.path)),
            try Data(contentsOf: URL(fileURLWithPath: submission.attachments[0].attachment.path)))
        XCTAssertEqual(session.timeline.items.filter { $0.kind == .user }.count, 1)
        XCTAssertEqual(session.timeline.items.first { $0.kind == .user }?.attachments, [shown])
        XCTAssertTrue(FileManager.default.fileExists(atPath: shown.path))

        XCTAssertNil(composer.context, "Sending and reopening do not capture new context")
        await session.shutdown()
    }

    func testSteeringPreservesItsStagedCopyAndDoesNotStartAnotherTurn() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("original.txt")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("first contents".utf8).write(to: source)
        let store = AttachmentStore(root: root.appendingPathComponent("Attachments"))
        let composer = ComposerModel(store: store)
        await composer.stageFiles([source])
        let shown = try XCTUnwrap(composer.attachments.first)
        try Data("changed original".utf8).write(to: source)
        XCTAssertEqual(try String(contentsOfFile: shown.path, encoding: .utf8), "first contents")
        let submission = try XCTUnwrap(composer.takeSubmission())

        let suite = "SidePanelQueue." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = fixtureSettings(root)
        let session = CodexAgentCoordinator(defaults: defaults, settings: settings,
            makeWorker: { CodexAppServer(settings: settings, diagnostics: nil) }, publish: { _ in })
        session.submit("hold")
        await wait { session.display.phase == .working && !session.display.answer.isEmpty }
        session.submit("hold-steer", scene: submission.scene, attachments: submission.attachments)
        XCTAssertTrue(session.display.queuedQuestions.isEmpty)
        await wait { session.timeline.items.contains { $0.kind == .user && $0.attachments == [shown] && $0.status == "completed" } }
        await store.prune(now: .distantFuture)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shown.path), "Accepted steering media stays pinned until the turn settles")
        XCTAssertTrue(FileManager.default.fileExists(atPath: shown.path))
        XCTAssertEqual(session.display.phase, .working)
        XCTAssertEqual(session.timeline.turns.count, 1, "A direction belongs to the original turn")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "changed original")
        await session.shutdown()
    }

    func testDisplayedWindowEvidenceSurvivesTheSendBoundary() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let composer = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(), bundleID: "fixture.external",
            application: "External fixture", windowID: 12, title: "Original window", bounds: .init(x: -500, y: 20, width: 400, height: 600))
        let scene = SceneCaptureLease(target: .success(target), capturer: IntegrationWindowCapturer(png: png),
            store: SceneArtifactStore(root: root.appendingPathComponent("Scenes")))
        composer.setScene(scene)
        await wait { !composer.isPreparing }
        guard case .captured(let shown) = composer.context else { return XCTFail("Expected captured fixture") }
        let submission = try XCTUnwrap(composer.takeSubmission())
        let evidence = await submission.scene?.resolve()
        XCTAssertEqual(evidence, .captured(shown))
        XCTAssertEqual(shown.target, target)
        XCTAssertTrue(composer.attachments.isEmpty)
        XCTAssertNil(composer.context)
        XCTAssertNil(composer.context, "Follow-ups require explicit context")
        submission.scene?.discard()
        await wait { !FileManager.default.fileExists(atPath: shown.imagePath) }
    }


    func testVoiceAppendTransfersCombinedDraftAndIndependentContextsToWire() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = fixtureSettings(root)
        try FileManager.default.createDirectory(at: settings.scratch, withIntermediateDirectories: true)
        let skillPath = settings.scratch.appendingPathComponent("SKILL.md")
        try Data("fixture skill".utf8).write(to: skillPath)
        let skill = CodexSkill(name: "fixture-skill", path: skillPath.path)
        let composer = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        composer.text = "inspect-input"; composer.selectSkill(skill)
        await composer.stagePastedImage(png)
        let shownAttachment = try XCTUnwrap(composer.attachments.first)
        let sceneStore = SceneArtifactStore(root: root.appendingPathComponent("Scenes"))
        func capture(_ title: String, window: UInt32) -> SceneCaptureLease {
            let target = SceneTarget(processID: 42, processLaunchedAt: Date(), bundleID: "fixture.external",
                application: "External fixture", windowID: window, title: title, bounds: .init(x: 0, y: 0, width: 100, height: 100))
            return .init(target: .success(target), capturer: IntegrationWindowCapturer(png: png), store: sceneStore)
        }
        let explicit = capture("Explicit draft window", window: 12)
        let source = WindowContextSource(application: "External fixture", bundleID: "fixture.external", processID: 42, launchedAt: Date())
        let capturer = IntegrationContextCapturer(png: png)
        await composer.stageContext(source, capturer: capturer)
        let draftContext = try XCTUnwrap(composer.attachments.last)
        let voice = InvocationContextLease(source: source, store: composer.contextStore, capturer: capturer)
        composer.setScene(explicit)
        await wait { !composer.isPreparing }
        let shownExplicit = try XCTUnwrap(composer.context)
        let captured = await voice.take()
        let voiceContext = try XCTUnwrap(captured)
        let suite = "SidePanelVoiceIntegration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = CodexAgentCoordinator(defaults: defaults, settings: settings,
            makeWorker: { CodexAppServer(settings: settings, diagnostics: nil) }, publish: { _ in })
        let invocation = UUID()
        _ = composer.beginVoiceAppend(invocation)
        composer.updateVoiceAppend(invocation, display: "Partial")
        var submitted: UUID?
        _ = await composer.finishVoiceAppend(invocation, text: "Final spoken request") { frozen in
            submitted = session.submit(frozen.text, scene: frozen.scene, attachments: frozen.attachments + [voiceContext],
                preview: shownExplicit, skills: frozen.skills, additionalScenes: frozen.additionalScenes, origin: .voice(invocation))
        }
        XCTAssertNotNil(submitted)
        XCTAssertTrue(composer.text.isEmpty); XCTAssertNil(composer.voiceAppend)
        XCTAssertTrue(composer.attachments.isEmpty); XCTAssertTrue(composer.skills.isEmpty); XCTAssertNil(composer.context)
        await wait { session.display.phase == .completed || session.display.phase == .failed }
        XCTAssertEqual(session.display.phase, .completed, session.display.error ?? "")
        let wire = try JSONDecoder().decode(JSONValue.self, from: Data(session.display.answer.utf8)).array
        XCTAssertEqual(wire.first?["text"].string, "inspect-input\nFinal spoken request")
        XCTAssertEqual(wire.first { $0["type"].string == "skill" }, skill.input)
        guard case .captured(let explicitSnapshot) = shownExplicit else { return XCTFail("Expected a captured draft screenshot") }
        let draftScreenshot = try XCTUnwrap(draftContext.context?.screenshotPath)
        let voiceScreenshot = try XCTUnwrap(voiceContext.attachment.context?.screenshotPath)
        XCTAssertNotEqual(draftScreenshot, voiceScreenshot)
        let paths = wire.filter { $0["type"].string == "localImage" }.compactMap { $0["path"].string }
        XCTAssertEqual(paths, [shownAttachment.path, draftScreenshot, voiceScreenshot, explicitSnapshot.imagePath])
        for screenshot in [draftScreenshot, voiceScreenshot] { XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: screenshot)), png) }
        let user = try XCTUnwrap(session.timeline.items.first { $0.kind == .user })
        XCTAssertEqual(user.origin, .voice(invocation)); XCTAssertEqual(user.scenes, [shownExplicit])
        XCTAssertEqual(user.skills, [skill]); XCTAssertEqual(user.attachments, [shownAttachment, draftContext, voiceContext.attachment])
        await session.shutdown()
        for path in paths { XCTAssertTrue(FileManager.default.fileExists(atPath: path), "Accepted immutable assets remain available for history") }
    }

    func testUnavailableDraftScreenshotDoesNotSuppressValidVoiceSubmission() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = fixtureSettings(root), composer = ComposerModel()
        let unavailable = SceneCaptureLease(target: .failure(.permissionDenied), capturer: IntegrationWindowCapturer(png: png),
            store: .init(root: root.appendingPathComponent("Scenes")))
        composer.setScene(unavailable)
        await wait { !composer.isPreparing }
        let suite = "SidePanelUnavailableVoice." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = CodexAgentCoordinator(defaults: defaults, settings: settings,
            makeWorker: { CodexAppServer(settings: settings, diagnostics: nil) }, publish: { _ in })
        let invocation = UUID(); _ = composer.beginVoiceAppend(invocation)
        _ = await composer.finishVoiceAppend(invocation, text: "inspect-input") { frozen in
            session.submit(frozen.text, additionalScenes: [frozen.scene].compactMap { $0 }, origin: .voice(invocation))
        }
        await wait { session.display.phase == .completed || session.display.phase == .failed }
        XCTAssertEqual(session.display.phase, .completed, session.display.error ?? "")
        let wire = try JSONDecoder().decode(JSONValue.self, from: Data(session.display.answer.utf8)).array
        XCTAssertTrue(wire.contains { $0["text"].string?.contains("unavailable") == true })
        XCTAssertFalse(wire.contains { $0["type"].string == "localImage" })
        await session.shutdown()
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("panel-integration-" + UUID().uuidString)
    }
    private func fixtureSettings(_ root: URL) -> CodexRuntimeSettings {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/codex_app_server.py")
        return .init(home: root.appendingPathComponent("Codex"), scratch: root.appendingPathComponent("Scratch"),
            executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [fixture.path])
    }
    private func wait(_ condition: @escaping @MainActor () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<300 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for panel integration", file: file, line: line)
    }
}

private struct IntegrationWindowCapturer: WindowScreenshotCapturing {
    let png: Data
    func capture(_ target: SceneTarget) async throws -> SceneImage {
        SceneImage(png: png, width: 1, height: 1, capturedAt: Date())
    }
}

private struct IntegrationContextCapturer: WindowContextCapturing {
    let png: Data
    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        .init(packet: .init(source: source, invokedAt: invokedAt),
              image: .init(png: png, width: 1, height: 1, capturedAt: invokedAt))
    }
}
