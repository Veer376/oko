import Synchronization
import XCTest
import AppKit
import SwiftUI
import IslandUI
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

    func testSetupWaitsOnlyForWhatItSentThePersonTo() throws {
        let defaults = UserDefaults(suiteName: "SetupWait." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .think)), forKey: NotchOnboarding.key)
        let setup = NotchOnboarding(defaults, readPrerequisites: { .init() })
        XCTAssertNil(setup.wait(awaitingLogin: true), "Nothing waits while setup is not shown")
        setup.show()
        XCTAssertNil(setup.wait(awaitingLogin: false), "The card asks")
        let signIn = try XCTUnwrap(setup.wait(awaitingLogin: true))
        XCTAssertEqual(signIn.kind, .waitingForUser)
        XCTAssertEqual(signIn.title, "Finish signing in")
        setup.awaitSettings()
        XCTAssertNil(setup.settingsStep, "Only permission steps send the person to System Settings")
        setup.hide()

        for (step, privacy, title) in [
            (SetupStep.hear, PrivacySettings.macOS(26, 5), "Turn on the microphone"), (.see, .macOS(26, 5), "Turn on Screen Recording"),
            (.touch, .macOS(26, 5), "Turn on Accessibility"), (.touch, .macOS(27, 0), "Turn on Device Control and Data Access"),
            (.touch, .macOS(27, 3), "Add Oko to System & App Protection Override")
        ] {
            defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: step)), forKey: NotchOnboarding.key)
            var current = SetupPrerequisites.readyFixture
            current.microphone = step != .hear; current.screen = step != .see; current.accessibility = step != .touch
            let permission = NotchOnboarding(defaults, privacy: privacy, readPrerequisites: { current })
            permission.show()
            XCTAssertEqual(permission.step, step)
            XCTAssertNil(permission.wait(awaitingLogin: true), "Sign-in is not this step's wait")
            permission.awaitSettings()
            XCTAssertEqual(permission.wait(awaitingLogin: false)?.title, title)
            XCTAssertEqual(permission.wait(awaitingLogin: false)?.kind, .waitingForUser)
            permission.hide()
            XCTAssertNil(permission.settingsStep, "Hiding setup ends the wait")
        }
    }

    /// Where the person adds Oko by hand the steps stay for the whole wait. Where one switch is
    /// all there is, and before the person went to System Settings, there are none.
    func testStepsStayUntilMacOSAllowsTheAccess() async throws {
        for (step, privacy, stays) in [
            (SetupStep.see, PrivacySettings.macOS(26, 5), false), (.touch, .macOS(26, 5), false),
            (.see, .macOS(27, 2), false), (.touch, .macOS(27, 2), false),
            (.hear, .macOS(27, 3), false), (.see, .macOS(27, 3), true), (.touch, .macOS(27, 3), true)
        ] {
            let defaults = UserDefaults(suiteName: "SetupSteps." + UUID().uuidString)!
            defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: step)), forKey: NotchOnboarding.key)
            var current = SetupPrerequisites.readyFixture
            current.microphone = step != .hear; current.screen = step != .see; current.accessibility = step != .touch
            let setup = NotchOnboarding(defaults, settingsCheckInterval: .milliseconds(10), privacy: privacy, readPrerequisites: { current })
            setup.show()
            XCTAssertNil(setup.settingsSteps, "Nobody is in System Settings yet")
            setup.awaitSettings()
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(setup.settingsSteps != nil, stays, "\(step) \(privacy.controlPage)")
            XCTAssertEqual(setup.wait(awaitingLogin: false)?.kind, .waitingForUser, "The card folds on every macOS")
            setup.putStepsAway()
            XCTAssertNil(setup.settingsSteps, "The cross puts them away")
            setup.awaitSettings()
            XCTAssertEqual(setup.settingsSteps != nil, stays, "Going there again brings them back")
            current.microphone = true; current.screen = true; current.accessibility = true
            for _ in 0..<100 where setup.settingsStep != nil { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertNil(setup.settingsSteps, "Allowed: nothing left to do there")
            setup.hide()
        }
    }

    func testGrantIsNoticedWhileTheCardIsFoldedAndReopensItClean() async throws {
        let defaults = UserDefaults(suiteName: "SetupGrant." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .touch)), forKey: NotchOnboarding.key)
        var current = SetupPrerequisites.readyFixture; current.accessibility = false
        let setup = NotchOnboarding(defaults, settingsCheckInterval: .milliseconds(20), readPrerequisites: { current })
        setup.show()
        var surfaceChanges = 0
        setup.onSurfaceChange = { surfaceChanges += 1 }
        setup.note = "Enable Oko in Accessibility"
        setup.awaitSettings()
        XCTAssertEqual(setup.settingsStep, .touch)
        XCTAssertEqual(surfaceChanges, 1, "The island hears that setup waits")
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertNotNil(setup.wait(awaitingLogin: false), "Still off: still waiting")
        // No card view is mounted: setup itself notices the switch.
        current.accessibility = true
        for _ in 0..<100 where setup.settingsStep != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(setup.settingsStep)
        XCTAssertNil(setup.wait(awaitingLogin: false), "The card asks its next question")
        XCTAssertNil(setup.note, "The instruction to turn it on is gone")
        XCTAssertEqual(setup.step, .touch, "The step waits for Continue")
        setup.move()
        XCTAssertEqual(setup.step, .keys, "The switch is the step's proof: no selection test")
        XCTAssertEqual(surfaceChanges, 2)
        setup.hide()
    }

    func testNativeCardsFitSharedSurface() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = AccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        for step in SetupStep.allCases where step != .complete {
            let checkpoint = SetupCheckpoint(step: step)
            defaults.set(try JSONEncoder().encode(checkpoint), forKey: NotchOnboarding.key)
            let model = NotchOnboarding(defaults, readPrerequisites: { .readyFixture })
            let card = NotchSetupCard(setup: model, account: account, primary: {}, observe: {}, switchAccount: {})
            let host = NSHostingView(rootView: card.background(Color.black))
            let size = host.fittingSize
            XCTAssertEqual(size.width, IslandLayout.width)
            XCTAssertEqual(size.height, 280)

        }
    }

    /// The page's name and its steps differ per macOS; the card keeps its size with all of them,
    /// before, while and after the person is in System Settings.
    func testPermissionCardsFitWithTheWordsOfEveryMacOS() throws {
        let account = AccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        let longest = "Add Oko to System & App Protection Override. The steps show beside System Settings, and setup carries on here when it is on."
        for privacy in [PrivacySettings.macOS(26, 5), .macOS(27, 2), .macOS(27, 3)] {
            for step in [SetupStep.speak, .see, .touch] {
                for allowed in [false, true] {
                    let defaults = UserDefaults(suiteName: "SetupWords." + UUID().uuidString)!
                    defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: step)), forKey: NotchOnboarding.key)
                    var current = SetupPrerequisites.readyFixture
                    if step == .see { current.screen = allowed }
                    if step == .touch { current.accessibility = allowed }
                    let setup = NotchOnboarding(defaults, privacy: privacy, readPrerequisites: { current })
                    let card = NotchSetupCard(setup: setup, account: account, primary: {}, observe: {}, switchAccount: {})
                    XCTAssertEqual(NSHostingView(rootView: card).fittingSize.height, 280)
                    setup.note = longest
                    XCTAssertEqual(NSHostingView(rootView: card).fittingSize.height, 280)
                }
            }
        }
    }

    /// Think offers three ways in; every state of it keeps the card's size.
    func testThinkCardFitsItsTilesAndItsKeyField() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let setup = try thinkSetup { .init() }
        let account = AccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        let keys = KeyedProvider.all.map { ProviderKeySettings($0, directory: directory) {} }
        func height() -> CGFloat {
            NSHostingView(rootView: NotchSetupCard(setup: setup, account: account, primary: {}, observe: {}, switchAccount: {}, keys: keys)).fittingSize.height
        }
        setup.show()
        XCTAssertEqual(height(), 280)
        for key in keys {
            setup.enterKey(key)
            XCTAssertEqual(height(), 280)
            setup.note = "\(key.provider.name) didn’t accept this key. Copy it again."
            XCTAssertEqual(height(), 280)
            setup.leaveKey()
            XCTAssertNil(setup.keyEntry); XCTAssertNil(setup.note)
        }
        setup.enterKey(keys[0]); setup.hide()
        XCTAssertNil(setup.keyEntry, "Leaving setup forgets the half-entered key")
        setup.enterKey(keys[0])
        XCTAssertNil(setup.keyEntry, "Only a shown card takes a key")
    }

    func testAKeyWaitsForItsCheckBeforeItCanBeLeft() throws {
        let setup = try thinkSetup { .init() }
        setup.show()
        let key = ProviderKeySettings(.claude, directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) {}
        setup.enterKey(key); setup.busy = true
        setup.leaveKey()
        XCTAssertNotNil(setup.keyEntry)
        setup.busy = false; setup.leaveKey()
        XCTAssertNil(setup.keyEntry)
    }

    /// A person with only a Claude key gets through Think: a refused key asks again and keeps
    /// nothing; an accepted one chooses Claude's lightest model and moves on.
    func testAClaudeKeyAloneGetsThroughThink() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let verdict = Mutex(KeyedProvider.KeyCheck.rejected)
        weak var coordinator: AppCoordinator?
        let key = ProviderKeySettings(.checked { verdict.withLock { $0 } }, directory: directory) { coordinator?.refreshModels() }
        let setup = try thinkSetup { .init(account: key.hasKey) }
        let account = AccountStore(read: { throw AgentError.signInRequired }, login: { XCTFail("No browser login"); throw CancellationError() }, logout: {})
        let worker = SetupGateWorker(), defaults = UserDefaults(suiteName: "SetupKey." + UUID().uuidString)!
        let registry = ModelProviderRegistry(providers: [ClaudeProvider(keys: .init(.claude, directory: directory))])
        worker.catalog = { try await registry.models(refresh: true) }
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: SetupGateVoice(), display: .init(), agent: agent, setup: setup, account: account)
        coordinator = app; app.providerRegistry = registry; app.providerKeys = [key]
        app.showOnboarding()
        setup.enterKey(key)
        func settle() async { for _ in 0..<400 where setup.busy { try? await Task.sleep(for: .milliseconds(5)) } }

        app.testUseSetupKey("sk-ant-fixture-0123456789")
        XCTAssertTrue(setup.busy)
        await settle()
        XCTAssertEqual(setup.step, .think)
        XCTAssertEqual(setup.note, "Claude didn’t accept this key. Copy it again.")
        XCTAssertNotNil(setup.keyEntry); XCTAssertFalse(key.hasKey)
        XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: directory.path), nil, "A refused key is never written")

        verdict.withLock { $0 = .accepted }
        app.testUseSetupKey("sk-ant-fixture-0123456789")
        for _ in 0..<400 where setup.step == .think { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(setup.step, .speak)
        XCTAssertNil(setup.keyEntry); XCTAssertNil(setup.note)
        XCTAssertEqual(app.selectedOpenAIModel, "claude-haiku-5-5")
        XCTAssertEqual(worker.starts, 0, "Connecting asks no question")
        account.shutdown(); setup.hide(); await agent.shutdown()
    }

    private func thinkSetup(_ read: @escaping @MainActor () -> SetupPrerequisites) throws -> NotchOnboarding {
        let defaults = UserDefaults(suiteName: "SetupThink." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .think)), forKey: NotchOnboarding.key)
        return NotchOnboarding(defaults, readPrerequisites: read)
    }

    /// Oko has no Edit menu: the field itself must answer ⌘V, in a panel that never activates the app.
    func testTheKeyFieldAnswersCommandV() throws {
        let panel = KeyPanel(contentRect: .init(x: -4000, y: -4000, width: 300, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let field = SecretTextField(frame: .init(x: 0, y: 0, width: 300, height: 24))
        // Never the person's own clipboard.
        field.paste = { $0.string = "made-up-key-0123456789" }
        panel.contentView?.addSubview(field)
        XCTAssertTrue(panel.makeFirstResponder(field))
        let press = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        XCTAssertTrue(field.performKeyEquivalent(with: press))
        XCTAssertEqual(field.stringValue, "made-up-key-0123456789")
    }

    func testAllNormalEntryPointsStayBlockedAndPreserveDraft() async throws {
        let defaults = UserDefaults(suiteName: "SetupRoutes." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .think)), forKey: NotchOnboarding.key)
        let setup = NotchOnboarding(defaults, readPrerequisites: { .init() })
        let account = AccountStore(read: { throw AgentError.timedOut }, login: { XCTFail("No implicit browser login"); throw CancellationError() }, logout: {})
        let worker = SetupGateWorker(), voice = SetupGateVoice()
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, setup: setup, account: account)
        app.testPanelComposer.text = "Do not consume this draft"
        let draft = app.testPanelComposer.draftID, chat = agent.conversationID
        setup.hide() // Reproduce the old cross-button escape at the owner boundary.
        app.showConversation(); app.toggleSidePanel(); app.showSettings()
        app.toggleManualRecording(); app.toggleComposerVoiceInput()
        app.testShortcutSample(flags: 1 << 19 | 1 << 20, at: 1)
        app.testSubmitPanelDraft(); app.testAddPanelContext(); app.testAddPanelScreenshot()
        app.newConversation(); app.resumeAgentQueue()
        for _ in 0..<40 { await Task.yield() }
        XCTAssertTrue(setup.shown)
        XCTAssertFalse(app.setupReady)
        XCTAssertFalse(app.testNotchExpanded)
        XCTAssertFalse(app.testSettingsVisible)
        XCTAssertEqual(app.testPanelComposer.text, "Do not consume this draft")
        XCTAssertEqual(app.testPanelComposer.draftID, draft)
        XCTAssertEqual(agent.conversationID, chat)
        XCTAssertEqual(worker.starts, 0); XCTAssertEqual(worker.preparations, 0)
        XCTAssertEqual(voice.presses, 0)
        account.shutdown(); setup.hide(); await agent.shutdown()
    }

    func testControlSpaceFoldsTheSetupCardAndTheMenuOrARefusedShortcutBringsItBack() async throws {
        let defaults = UserDefaults(suiteName: "SetupLater." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .think)), forKey: NotchOnboarding.key)
        let setup = NotchOnboarding(defaults, readPrerequisites: { .init() })
        let account = AccountStore(read: { throw AgentError.timedOut }, login: { XCTFail("No implicit browser login"); throw CancellationError() }, logout: {})
        let worker = SetupGateWorker(), voice = SetupGateVoice()
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
        let app = AppCoordinator(voiceHandler: voice, display: .init(), agent: agent, setup: setup, account: account)
        app.testStartIsland()
        app.showOnboarding()
        XCTAssertTrue(app.testNotchExpanded)
        app.toggleSidePanel() // ⌃Space on the open card
        XCTAssertFalse(app.testNotchExpanded)
        XCTAssertTrue(app.testSetupPutAway)
        XCTAssertTrue(setup.shown, "Folding is not skipping")
        app.toggleSidePanel() // ⌃Space on the folded card
        XCTAssertTrue(app.testNotchExpanded)
        XCTAssertFalse(app.testSetupPutAway)
        app.toggleSidePanel()
        app.showSettings() // refused until setup is done, and it says why
        XCTAssertTrue(app.testNotchExpanded)
        XCTAssertFalse(app.testSettingsVisible)
        app.toggleSidePanel()
        app.showOnboarding() // the menu's Continue setup…
        XCTAssertTrue(app.testNotchExpanded)
        XCTAssertEqual(worker.starts, 0); XCTAssertEqual(voice.presses, 0)
        app.testStopIsland(); account.shutdown(); setup.hide(); await agent.shutdown()
    }

    func testSettingsOpensOnlyWhenMacOSShowsNoAlertOfItsOwn() {
        let oko: [String: Any] = [kCGWindowOwnerName as String: "Oko", kCGWindowLayer as String: 25]
        let alert: [String: Any] = [kCGWindowOwnerName as String: "universalAccessAuthWarn", kCGWindowLayer as String: 8]
        XCTAssertFalse(SystemPermissionAlert.isShowing(in: [oko]))
        XCTAssertTrue(SystemPermissionAlert.isShowing(in: [oko, alert]))
    }

    func testAFreshlyLaunchedOkoFindsTheAppBehindIt() {
        func row(_ pid: Int32, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha]
        }
        // Front to back: Oko's notch, a menu-bar item, an invisible window, then System Settings.
        let rows = [row(7, layer: 25), row(9, layer: 24), row(11, alpha: 0), row(7), row(42), row(50)]
        XCTAssertEqual(SceneTargetTracker.topmostExternalProcess(rows: rows, own: 7), 42)
        XCTAssertNil(SceneTargetTracker.topmostExternalProcess(rows: [row(7), row(9, layer: 24)], own: 7))
    }

    func testRevokedPrerequisiteBlocksSubmissionAfterCompletedSetup() async throws {
        let defaults = UserDefaults(suiteName: "SetupRevocation." + UUID().uuidString)!
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .complete)), forKey: NotchOnboarding.key)
        var current = SetupPrerequisites.readyFixture
        let setup = NotchOnboarding(defaults, readPrerequisites: { current })
        let worker = SetupGateWorker(), voice = SetupGateVoice()
        let account = AccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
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
        let agent = AgentCoordinator(defaults: defaults, makeWorker: { worker }, publish: { _ in })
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
        let account = AccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        for active in [false, true] {
            let card = NotchSetupCard(setup: setup, account: account, primary: {}, observe: {}, switchAccount: {})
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
private final class SetupGateWorker: AgentRunning {
    var starts = 0, preparations = 0
    var catalog: () async throws -> [AgentModel] = { throw AgentError.timedOut }
    func listModels(refresh: Bool) async throws -> [AgentModel] { try await catalog() }
    func prepare(conversation: AgentConversation) async throws -> String? { preparations += 1; return "fixture" }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        starts += 1; return ("Fixture", "fixture")
    }
    func run(prompt: String, threadID: String?, scene: SceneEvidence?, additionalScenes: [SceneEvidence], attachments: [AgentAttachment],
             skills: [AgentSkill], workspace: URL,
             onDelta: @escaping @MainActor (String) -> Void, onWorking: @escaping @MainActor () -> Void) async throws -> (text: String, threadID: String) {
        starts += 1; return ("Fixture", "fixture")
    }
    func stop() {}
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
