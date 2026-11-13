import XCTest
import AppKit
import SwiftUI
@testable import Oko

@MainActor
final class NotchOnboardingTests: XCTestCase {
    func testRequiredStepsCannotAdvanceWithoutVerifiedPrerequisitesAndProof() throws {
        let suite = "RequiredSetup." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var current = SetupPrerequisites()
        let setup = NotchOnboarding(defaults, readPrerequisites: { current })
        setup.show(); setup.move()
        XCTAssertEqual(setup.step, .think)
        setup.proof = "An untrusted UI label cannot authenticate"
        setup.move(); XCTAssertEqual(setup.step, .think)
        current.account = true; setup.refreshPrerequisites()
        setup.proof = "Verified account and catalog"; setup.move()
        XCTAssertEqual(setup.step, .speak)
        setup.move(); XCTAssertEqual(setup.step, .speak)
        current.voice = true; setup.move()
        XCTAssertEqual(setup.step, .hear)
        for step in [SetupStep.hear, .see, .touch, .keys] {
            XCTAssertEqual(setup.step, step)
            setup.move(); XCTAssertEqual(setup.step, step)
            if step == .hear { current.microphone = true }
            if step == .see { current.screen = true }
            if step == .touch { current.accessibility = true }
            setup.refreshPrerequisites()
            setup.proof = "Verified " + step.rawValue
            setup.move()
        }
        XCTAssertEqual(setup.step, .awake)
        setup.move(); XCTAssertTrue(setup.isReady)
        let saved = try XCTUnwrap(defaults.data(forKey: NotchOnboarding.key))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["step"])
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("Verified"))
        let restored = NotchOnboarding(defaults, readPrerequisites: { current })
        XCTAssertTrue(restored.isReady)
    }

    func testLegacySkippedCompletionResumesFirstMissingRequirement() throws {
        let cases: [(String, SetupStep)] = [
            (#"{"step":"awake","open":["think","see"],"skipped":["speak","hear","touch"],"finished":true}"#, .speak),
            (#"{"step":"keys","open":[],"skipped":[],"finished":false}"#, .think),
            (#"{"step":"awake","open":["think","speak","hear","see","touch"],"skipped":[],"finished":true}"#, .complete)
        ]
        for (json, step) in cases {
            let checkpoint = try JSONDecoder().decode(SetupCheckpoint.self, from: Data(json.utf8))
            XCTAssertEqual(checkpoint.step, step)
        }
    }

    func testHidingAndRelaunchCannotBypassMissingReadiness() throws {
        let defaults = UserDefaults(suiteName: "RecheckSetup." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .complete)), forKey: NotchOnboarding.key)
        var current = SetupPrerequisites.readyFixture
        current.account = false
        let setup = NotchOnboarding(defaults, readPrerequisites: { current })
        XCTAssertFalse(setup.isReady); XCTAssertEqual(setup.step, .think)
        setup.show(); let stale = setup.token
        setup.proof = "Old result"; setup.hide()
        XCTAssertFalse(setup.isReady); XCTAssertFalse(setup.valid(stale))
        XCTAssertFalse(NotchOnboarding(defaults, readPrerequisites: { current }).isReady)
        current.account = true; current.voice = false; setup.refreshPrerequisites()
        XCTAssertEqual(setup.step, .speak); XCTAssertNil(setup.proof)
        current.voice = true; current.screen = false; setup.refreshPrerequisites()
        XCTAssertEqual(setup.step, .see)
        current.screen = true; setup.refreshPrerequisites()
        XCTAssertTrue(setup.isReady, "Restoring actual prerequisites reuses previous verified tutorial progress")
    }

    func testRestoringPrerequisiteInvalidatesOutstandingSetupWork() throws {
        let defaults = UserDefaults(suiteName: "SetupRepair." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .complete)), forKey: NotchOnboarding.key)
        var current = SetupPrerequisites.readyFixture; current.microphone = false
        let setup = NotchOnboarding(defaults, readPrerequisites: { current })
        setup.show(); let permissionRequest = setup.token
        XCTAssertEqual(setup.step, .hear)
        current.microphone = true; setup.refreshPrerequisites()
        XCTAssertTrue(setup.isReady)
        XCTAssertFalse(setup.valid(permissionRequest), "A late permission callback cannot start the previous setup recording")
    }

    func testNativeCardsFitSharedSurface() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = CodexAccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        for step in SetupStep.allCases where step != .complete {
            let checkpoint = SetupCheckpoint(step: step)
            defaults.set(try JSONEncoder().encode(checkpoint), forKey: NotchOnboarding.key)
            let model = NotchOnboarding(defaults, readPrerequisites: { .readyFixture })
            let card = NotchSetupCard(setup: model, account: account, primary: {}, quit: {}, observe: {}, switchAccount: {})
            let host = NSHostingView(rootView: card.background(Color.black))
            let size = host.fittingSize
            XCTAssertEqual(size.width, 448)
            XCTAssertEqual(size.height, 280)
            host.frame.size = size
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let image = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = "Oko-setup-" + step.rawValue
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testAllNormalEntryPointsStayBlockedAndPreserveDraft() async throws {
        let defaults = UserDefaults(suiteName: "SetupRoutes." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .think)), forKey: NotchOnboarding.key)
        let setup = NotchOnboarding(defaults, readPrerequisites: { .init() })
        let account = CodexAccountStore(read: { throw CodexAgentError.timedOut }, login: { XCTFail("No implicit browser login"); throw CancellationError() }, logout: {})
        let worker = SetupGateWorker(), voice = SetupGateVoice()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, setup: setup, account: account)
        app.testPanelComposer.text = "Do not consume this draft"
        let draft = app.testPanelComposer.draftID, chat = agent.conversationID
        setup.hide() // Reproduce the old cross-button escape at the owner boundary.
        app.showConversation(); app.toggleSidePanel(); app.showSettings()
        app.toggleManualRecording(); app.toggleComposerVoiceInput()
        app.testShortcutSample(flags: 1 << 19 | 1 << 20, at: 1)
        app.testSubmitPanelDraft(); app.testAddPanelContext(); app.testAddPanelScreenshot()
        app.newConversation(); app.resumeCodexQueue()
        for _ in 0..<40 { await Task.yield() }
        XCTAssertTrue(setup.shown)
        XCTAssertFalse(app.setupReady)
        XCTAssertFalse(app.testPanelPresentation.visible)
        XCTAssertFalse(app.testPanelPresentation.settingsPresented)
        XCTAssertEqual(app.testPanelComposer.text, "Do not consume this draft")
        XCTAssertEqual(app.testPanelComposer.draftID, draft)
        XCTAssertEqual(agent.conversationID, chat)
        XCTAssertEqual(worker.starts, 0); XCTAssertEqual(worker.preparations, 0)
        XCTAssertEqual(voice.presses, 0)
        account.shutdown(); setup.hide(); await agent.shutdown()
    }

    func testRevokedPrerequisiteBlocksSubmissionAfterCompletedSetup() async throws {
        let defaults = UserDefaults(suiteName: "SetupRevocation." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .complete)), forKey: NotchOnboarding.key)
        var current = SetupPrerequisites.readyFixture
        let setup = NotchOnboarding(defaults, readPrerequisites: { current })
        let worker = SetupGateWorker(), voice = SetupGateVoice()
        let account = CodexAccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, setup: setup, account: account)
        XCTAssertTrue(app.setupReady)
        app.testPanelComposer.text = "Preserve on revocation"
        current.voice = false
        app.testSubmitPanelDraft()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(setup.step, .speak); XCTAssertFalse(app.setupReady)
        XCTAssertEqual(worker.starts, 0)
        XCTAssertEqual(app.testPanelComposer.text, "Preserve on revocation")
        account.shutdown(); setup.hide(); await agent.shutdown()
    }

    func testCompletedSetupAllowsActualSubmission() async {
        let defaults = UserDefaults(suiteName: "SetupUnlocked." + UUID().uuidString)!
        let worker = SetupGateWorker(), voice = SetupGateVoice()
        let agent = CodexAgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, setup: .completedFixture())
        app.testPanelComposer.text = "The user explicitly sends this"
        app.testSubmitPanelDraft()
        for _ in 0..<200 where worker.starts == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(worker.starts, 1)
        XCTAssertTrue(app.testPanelComposer.text.isEmpty)
        XCTAssertEqual(voice.presses, 0)
        await agent.shutdown()
    }

    func testPrimaryButtonRemainsReadableInInactivePanel() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let suite = "OnboardingContrast." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let setup = NotchOnboarding(defaults)
        let account = CodexAccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        for active in [false, true] {
            let card = NotchSetupCard(setup: setup, account: account, primary: {}, quit: {}, observe: {}, switchAccount: {})
            let host = NSHostingView(rootView: card.background(Color.black).environment(\.appearsActive, active))
            let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 448, height: 280),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.contentView = host
            defer { panel.contentView = nil; panel.close() }
            // Keep the fixture offscreen: its controls get the requested window
            // appearance without taking keyboard focus from another application.
            for _ in 0..<3 { try await Task.sleep(for: .milliseconds(20)); host.layoutSubtreeIfNeeded() }
            XCTAssertFalse(panel.isKeyWindow)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = "setup-primary-" + (active ? "active" : "inactive")
            attachment.lifetime = .keepAlways
            add(attachment)

            // The primary action occupies the strip between description and
            // footer in the existing 448 x 280 card. Locate its bright fill,
            // then measure text against that fill, excluding the dark card.
            let sx = CGFloat(bitmap.pixelsWide) / host.bounds.width
            let sy = CGFloat(bitmap.pixelsHigh) / host.bounds.height
            var samples: [(x: Int, y: Int, luminance: Double)] = []
            for y in 0..<bitmap.pixelsHigh {
                let top = host.isFlipped ? CGFloat(y) / sy : host.bounds.height - CGFloat(y) / sy
                guard (155...215).contains(top) else { continue }
                for x in Int(144 * sx)..<Int(304 * sx) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    func linear(_ component: CGFloat) -> Double {
                        let value = Double(component)
                        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                    }
                    let luminance = 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
                    samples.append((x, y, luminance))
                }
            }
            let fill = samples.filter { $0.luminance > 0.7 }
            XCTAssertGreaterThan(fill.count, Int(500 * sx * sy), "Primary action must retain its light fill when active=\(active)")
            guard let left = fill.map(\.x).min(), let right = fill.map(\.x).max(),
                  let top = fill.map(\.y).min(), let bottom = fill.map(\.y).max() else { continue }
            let inset = Int(4 * min(sx, sy))
            let interior = samples.filter { $0.x > left + inset && $0.x < right - inset && $0.y > top + inset && $0.y < bottom - inset }
                .map(\.luminance).sorted()
            XCTAssertFalse(interior.isEmpty)
            guard !interior.isEmpty else { continue }
            let text = interior[interior.count / 20], ground = interior[interior.count * 9 / 10]
            XCTAssertGreaterThanOrEqual((ground + 0.05) / (text + 0.05), 4.5, "Primary action must retain text contrast when active=\(active)")
        }
    }
}

@MainActor
extension NotchOnboarding {
    static func completedFixture() -> NotchOnboarding {
        let defaults = UserDefaults(suiteName: "ReadySetup." + UUID().uuidString)!
        defaults.set(try! JSONEncoder().encode(SetupCheckpoint(step: .complete)), forKey: key)
        return .init(defaults, readPrerequisites: { .readyFixture })
    }
}
extension SetupPrerequisites {
    static var readyFixture: Self { .init(account: true, voice: true, microphone: true, screen: true, accessibility: true) }
}

@MainActor
private final class SetupGateVoice: VoiceInteractionHandling {
    var recordingID: UUID?
    var presses = 0
    func setTrace(_ trace: InteractionTraceSession?) {}
    func press() { presses += 1; recordingID = UUID() }
    func release() { recordingID = nil }
    func cancel() { recordingID = nil }
}
@MainActor
private final class SetupGateWorker: CodexRunning {
    var starts = 0, preparations = 0
    func prepare(conversation: CodexConversation) async throws -> String? { preparations += 1; return "fixture" }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        starts += 1; return ("Fixture", "fixture")
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [CodexAttachment],
             skills: [CodexSkill], workspace: URL, instructions: ResponseStyleContext,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        starts += 1; return ("Fixture", "fixture")
    }
    func stop() {}
}
