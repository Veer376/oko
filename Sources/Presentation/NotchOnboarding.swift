import SwiftUI
import AVFoundation
import ApplicationServices
import IslandCore
import IslandUI

enum SetupStep: String, Codable, CaseIterable {
    case wake, think, speak, hear, see, touch, keys, awake, complete
    var title: String {
        switch self {
        case .wake: "This is \(AppBrand.displayName)."
        case .think: "First, a mind."
        case .speak: "Next, words."
        case .hear: "Let \(AppBrand.displayName) hear."
        case .see: "A window into your Mac."
        case .touch: "Let \(AppBrand.displayName) touch."
        case .keys: "Hold ⌘ and ⌥ together."
        case .awake, .complete: "Your Mac, awake."
        }
    }
}

struct SetupCheckpoint: Codable, Equatable {
    var step = SetupStep.wake
    var finished: Bool { step == .complete }
    init(step: SetupStep = .wake) { self.step = step }
    private enum CodingKeys: String, CodingKey { case step, open, skipped, finished }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        step = try values.decode(SetupStep.self, forKey: .step)
        // Old checkpoints could finish with skipped prerequisites. Resume the
        // first uncompleted requirement instead of grandfathering that bypass.
        if values.contains(.open) || values.contains(.skipped) || values.contains(.finished) {
            let completed = try values.decodeIfPresent(Set<SetupStep>.self, forKey: .open) ?? []
            let requirements: [SetupStep] = [.think, .speak, .hear, .see, .touch]
            let oldFinished = try values.decodeIfPresent(Bool.self, forKey: .finished) ?? false
            let cursor = oldFinished ? SetupStep.complete : step
            step = requirements.first { $0.index < cursor.index && !completed.contains($0) } ?? cursor
        }
    }
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(step, forKey: .step)
    }
}

extension SetupStep {
    var index: Int { Self.allCases.firstIndex(of: self)! }
    var next: Self { Self.allCases[min(index + 1, Self.allCases.count - 1)] }
    var diagnosticEvent: String {
        switch self {
        case .wake: "setupWake"
        case .think: "setupThink"
        case .speak: "setupSpeak"
        case .hear: "setupHear"
        case .see: "setupSee"
        case .touch: "setupTouch"
        case .keys: "setupKeys"
        case .awake: "setupAwake"
        case .complete: "setupComplete"
        }
    }
}

/// Snapshot of actual prerequisite owners, refreshed at launch, activation and
/// entry points. A persisted tutorial cursor is never proof of current access.
struct SetupPrerequisites: Equatable {
    var account = false, voice = false, microphone = false, screen = false, accessibility = false
    var missing: SetupStep? {
        if !account { return .think }
        if !voice { return .speak }
        if !microphone { return .hear }
        if !screen { return .see }
        if !accessibility { return .touch }
        return nil
    }
    /// Whether macOS allows the access a permission step asks for.
    func allows(_ step: SetupStep) -> Bool {
        switch step {
        case .hear: microphone
        case .see: screen
        case .touch: accessibility
        default: false
        }
    }
}

@MainActor
final class NotchOnboarding: ObservableObject {
    static let key = "oko.notchOnboarding.v1"
    private let defaults: UserDefaults
    @Published private(set) var checkpoint: SetupCheckpoint
    @Published private(set) var prerequisites: SetupPrerequisites
    @Published var proof: String?
    @Published var note: String?
    @Published var busy = false
    @Published var listening = false
    @Published private(set) var voiceProgress: VoiceModelProgress?
    @Published private(set) var voiceError: String?
    @Published private(set) var shown = false
    var recordingID: UUID?
    var questionID: UUID?
    var onChange: (() -> Void)?
    /// The island's view of setup changed: the download line or what setup waits for.
    var onSurfaceChange: (() -> Void)?
    /// The company whose key the person is adding at Think, until it is saved or they go back.
    /// Setup holds it, not the card's view: the card folds while they fetch the key.
    @Published private(set) var keyEntry: ProviderKeySettings?
    /// The permission step Oko opened System Settings for, until macOS allows it.
    @Published private(set) var settingsStep: SetupStep?
    private var settingsWatch: Task<Void, Never>?
    /// The person put the steps for System Settings away. Going there again brings them back.
    private var stepsPutAway = false
    private let settingsCheckInterval: Duration
    /// The names and steps of the macOS the person is on.
    let privacy: PrivacySettings
    private let readPrerequisites: @MainActor () -> SetupPrerequisites
    private let voiceInstaller: VoiceModelInstaller
    @Published private var voiceJob: Task<Void, Never>?
    private var voiceGeneration = UUID()
    private enum VoiceIntent: String { case running, paused }
    private static let voiceIntentKey = "oko.voiceSetup.intent"
    @Published private var voiceIntent: VoiceIntent?
    var voicePreparing: Bool { voiceJob != nil }
    var voiceActive: Bool { voicePreparing && voiceIntent == .running }
    var voicePaused: Bool { voiceIntent == .paused }
    var voiceDownload: IslandSetupDownload? {
        guard shown, step == .speak else { return nil }
        if let voiceError { return .init(phase: .failed, fraction: voiceProgress?.fraction ?? 0, detail: voiceError) }
        if voicePaused { return .init(phase: .paused, fraction: voiceProgress?.fraction ?? 0, detail: "Everything downloaded so far is kept.") }
        guard let progress = voiceProgress else { return nil }
        let phase: IslandSetupDownload.Phase
        switch progress {
        case .checking: phase = .checking
        case .downloading: phase = .downloading
        case .preparing: phase = .preparing
        case .ready: phase = .ready
        }
        return .init(phase: phase, fraction: progress.fraction ?? 0, detail: progress.message)
    }
    private let voicePaths: VoiceModelPaths
    var voiceDownloadSize: String? {
        (try? voicePaths.manifest().bytes).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }
    private var generation = 0
    init(_ defaults: UserDefaults, voicePaths: VoiceModelPaths = .bundled, voiceInstaller: VoiceModelInstaller? = nil,
         settingsCheckInterval: Duration = .seconds(1), privacy: PrivacySettings = .current,
         readPrerequisites: @escaping @MainActor () -> SetupPrerequisites = { .init() }) {
        self.defaults = defaults; self.readPrerequisites = readPrerequisites
        self.settingsCheckInterval = settingsCheckInterval; self.privacy = privacy
        self.voicePaths = voicePaths
        self.voiceInstaller = voiceInstaller ?? VoiceModelInstaller(paths: voicePaths)
        voiceIntent = defaults.string(forKey: Self.voiceIntentKey).flatMap(VoiceIntent.init(rawValue:))
        checkpoint = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SetupCheckpoint.self, from: $0) } ?? .init()
        prerequisites = readPrerequisites()
    }
    var step: SetupStep {
        guard let missing = prerequisites.missing, missing.index < checkpoint.step.index else { return checkpoint.step }
        return missing
    }
    var isReady: Bool { step == .complete }
    func hasPassed(_ requirement: SetupStep) -> Bool { step.index > requirement.index }
    var token: Int { generation }
    func valid(_ token: Int) -> Bool { shown && generation == token }
    func refreshPrerequisites() {
        let updated = readPrerequisites()
        guard updated != prerequisites else { return }
        let old = step
        prerequisites = updated
        // The switch Oko sent the person to is on: the card asks its next question.
        if let waited = settingsStep, updated.allows(waited) { endSettingsWait(); note = nil }
        if old != step {
            if step != .speak { voiceProgress = nil; voiceError = nil }
            resetTransient(); stopVoicePreparation(); onChange?()
        }
        resumeVoiceIfNeeded()
        onSurfaceChange?()
    }
    /// What setup waits for outside its card, or nil when the card asks a question.
    ///
    ///   speak               while the voice downloads              → the voice, with its line
    ///   think               while the browser sign-in is open      → "Finish signing in"
    ///   hear, see, touch    after Oko opened System Settings for
    ///                       it, until macOS allows it               → "Turn on …", or
    ///                                                                 "Add Oko to …"
    func wait(awaitingLogin: Bool) -> IslandLiveActivity? {
        guard shown else { return nil }
        switch step {
        case .speak:
            guard voiceDownload?.isActive == true else { return nil }
            return .init(id: "voice-setup", title: "Preparing voice", symbol: "speaker.wave.2", kind: .voiceSetup)
        case .think:
            return awaitingLogin ? handOff("Finish signing in") : nil
        case .hear, .see, .touch:
            guard settingsStep == step, !prerequisites.allows(step) else { return nil }
            if step == .touch, privacy.addsAppsByHand { return handOff("Add \(AppBrand.displayName) to \(privacy.controlPage)") }
            let access = step == .hear ? "the microphone" : step == .see ? "Screen Recording" : privacy.controlPage
            return handOff("Turn on " + access)
        default:
            return nil
        }
    }
    /// What stays on screen beside System Settings during that wait, where one switch is not all
    /// the person has to do there. Nil once macOS allows the access.
    var settingsSteps: PrivacySettings.Steps? {
        guard shown, !stepsPutAway, settingsStep == step, !prerequisites.allows(step) else { return nil }
        switch step {
        case .see: return privacy.screenRecordingSteps(for: AppBrand.displayName)
        case .touch: return privacy.controlSteps(for: AppBrand.displayName)
        default: return nil
        }
    }
    func putStepsAway() {
        stepsPutAway = true
        onSurfaceChange?()
    }
    /// The person is somewhere else doing what the card asked: Oko waits for them.
    private func handOff(_ title: String) -> IslandLiveActivity {
        .init(id: "setup:" + step.rawValue, title: title, symbol: "wait.cursor", kind: .waitingForUser)
    }
    /// Oko opened System Settings for this step's access. Setup waits for the switch,
    /// checking every second. The check belongs to setup, not to the card's view,
    /// so it keeps running while the card is folded into the notch.
    func awaitSettings() {
        refreshPrerequisites() // the live check that sent the person there, not a stale copy
        guard shown, [.hear, .see, .touch].contains(step), !prerequisites.allows(step) else { return }
        settingsStep = step; stepsPutAway = false
        settingsWatch?.cancel()
        let interval = settingsCheckInterval
        settingsWatch = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, self.settingsStep != nil else { return }
                self.refreshPrerequisites()
            }
        }
        onSurfaceChange?()
    }
    private func endSettingsWait() {
        settingsStep = nil; settingsWatch?.cancel(); settingsWatch = nil
    }
    func show() {
        refreshPrerequisites()
        guard !isReady else { return }
        shown = true
        resumeVoiceIfNeeded()
    }
    private func save() { defaults.set(try? JSONEncoder().encode(checkpoint), forKey: Self.key) }
    /// Only shutdown and successful completion dismiss setup. Hiding cannot
    /// grant readiness: every entry point still checks the prerequisite owners.
    func hide() {
        shown = false; resetTransient(); stopVoicePreparation()
    }
    func enterKey(_ key: ProviderKeySettings) {
        guard shown, step == .think, !busy else { return }
        keyEntry = key; note = nil
    }
    func leaveKey() {
        guard !busy else { return }
        keyEntry = nil; note = nil
    }
    private func resetTransient() {
        endSettingsWait(); keyEntry = nil
        generation += 1; proof = nil; note = nil; busy = false; listening = false; recordingID = nil; questionID = nil
    }
    func move() {
        guard shown, !busy else { return }
        refreshPrerequisites()
        let current = step
        if [.think, .hear, .see, .keys].contains(current), proof == nil { return }
        // Touch has no test of its own: the Accessibility switch is its proof.
        if current == .touch && !prerequisites.accessibility { return }
        if current == .think && !prerequisites.account { return }
        if current == .speak && (voicePreparing || !prerequisites.voice) { return }
        guard current != .complete else { return }
        if current == .speak { voiceProgress = nil; voiceError = nil; setVoiceIntent(nil) }
        checkpoint.step = SetupStep.allCases[max(checkpoint.step.index, current.next.index)]
        resetTransient(); save(); onChange?()
    }
    func cancelVoicePreparation() {
        setVoiceIntent(.paused)
        stopVoicePreparation()
    }
    private func setVoiceIntent(_ intent: VoiceIntent?) {
        voiceIntent = intent
        defaults.set(intent?.rawValue, forKey: Self.voiceIntentKey)
    }
    private func stopVoicePreparation() {
        voiceGeneration = UUID(); voiceJob?.cancel()
        onSurfaceChange?()
    }
    private func resumeVoiceIfNeeded() {
        if shown, step == .speak, !prerequisites.voice, voiceIntent == .running, voiceJob == nil { prepareVoice() }
    }
    func waitForVoicePreparationToStop() async { await voiceJob?.value }
    func prepareVoice() {
        guard shown, step == .speak, voiceJob == nil else { return }
        let generation = UUID()
        voiceGeneration = generation
        setVoiceIntent(.running)
        voiceError = nil; voiceProgress = .checking(.parakeet)
        let installer = voiceInstaller
        voiceJob = Task { [weak self] in
            let (updates, continuation) = AsyncStream.makeStream(of: VoiceModelProgress.self, bufferingPolicy: .bufferingNewest(1))
            let observer = Task { [weak self] in
                for await progress in updates {
                    guard let self, self.voiceGeneration == generation else { return }
                    self.voiceProgress = progress
                    self.onSurfaceChange?()
                }
            }
            let result: Result<Void, Error>
            do { try await installer.prepare { continuation.yield($0) }; result = .success(()) }
            catch { result = .failure(error) }
            continuation.finish(); await observer.value
            guard let self else { return }
            self.voiceJob = nil
            guard self.shown, self.voiceGeneration == generation, !Task.isCancelled else {
                self.onSurfaceChange?(); self.resumeVoiceIfNeeded(); return
            }
            switch result {
            case .success:
                self.setVoiceIntent(nil); self.voiceProgress = .ready
                self.refreshPrerequisites()
            case .failure(let error):
                self.setVoiceIntent(.paused); self.voiceError = error.localizedDescription
            }
            self.onSurfaceChange?()
        }
        onSurfaceChange?()
    }
}

/// macOS's own alert for Screen Recording and Accessibility ("Open System Settings" /
/// "Deny"). While it is up, its button is the way to Settings: opening the page as
/// well would show the person two things to answer.
enum SystemPermissionAlert {
    static var isShowing: Bool {
        isShowing(in: CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
    }
    /// The alert belongs to the system's access-warning agent, which has no other window.
    static func isShowing(in rows: [[String: Any]]) -> Bool {
        rows.contains { ($0[kCGWindowOwnerName as String] as? String) == "universalAccessAuthWarn" }
    }
}

@MainActor
struct NotchSetupCard: View {
    @ObservedObject var setup: NotchOnboarding
    @ObservedObject var account: AccountStore
    let primary: () -> Void
    let observe: () -> Void
    let switchAccount: () -> Void
    var keys: [ProviderKeySettings] = []
    var useKey: (String) -> Void = { _ in }
    var openKeyPage: () -> Void = {}
    var takeKeyboard: (Bool) -> Void = { _ in }
    @State private var confirmingSwitch = false
    @State private var showingRequirements = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var wakePhase = 0
    @State private var wordsHeight: CGFloat = 0
    private var description: String {
        if let proof = setup.proof { return proof }
        if let note = setup.note { return note }
        switch setup.step {
        case .wake: return "\(AppBrand.displayName) lives here, above your windows. Wake its senses one at a time.\nIt can run commands on your Mac without asking first."
        case .think:
            if let key = setup.keyEntry?.provider {
                return "It stays in a file on this Mac and goes only to \(key.company).\nThey bill you for what you use."
            }
            if account.isAwaitingLogin { return "Finish signing in to ChatGPT in your browser, then return here." }
            if account.identityState == .connected { return "ChatGPT is connected. Continue to prepare local voice." }
            if let key = keys.first(where: \.hasKey)?.provider { return "\(key.name) is connected. Continue to prepare local voice." }
            if case .failed(let message) = account.identityState { return message }
            return account.message ?? "Choose what \(AppBrand.displayName) thinks with. You can add the others later in Settings."
        case .speak:
            if let error = setup.voiceError { return error }
            if setup.prerequisites.voice {
                let ready = setup.prerequisites
                if ready.microphone && ready.screen && ready.accessibility {
                    return "Voice is ready. Microphone, Screen Recording, and \(setup.privacy.controlPage) are already allowed. We’ll test them next."
                }
                return "Voice is ready. Dictation and speech run on your Mac. We’ll check permissions next."
            }
            if setup.voicePaused { return "Paused. Everything downloaded so far is kept." }
            if case .checking? = setup.voiceProgress { return "Checking what’s already on your Mac…" }
            if case .preparing? = setup.voiceProgress { return "The download is finished. Preparing its voice…" }
            if setup.voiceActive { return "Carry on working. Oko will open when its voice is ready." }
            if setup.voiceDownloadSize != nil { return "One download, a few minutes on Wi-Fi.\nDictation and speech stay on your Mac." }
            return "Voice setup files are missing from this build. Reinstall Oko to continue."
        case .hear: return setup.listening ? "Say hello, then finish the test." : "Try a short local microphone test. The test phrase is not sent to the agent."
        case .see:
            return setup.prerequisites.screen
                ? "Screen Recording is on. Open a window in any other app, and \(AppBrand.displayName) reads its name."
                : "When you ask by voice, \(AppBrand.displayName) looks at your whole screen and sends the picture with your question. After you allow it, choose Quit & Reopen and keep System Settings open until \(AppBrand.displayName) is back, about 3 seconds."
        case .touch:
            let page = setup.privacy.controlPage, byHand = setup.privacy.addsAppsByHand
            if setup.prerequisites.accessibility {
                return "\(page) is on. \(AppBrand.displayName) can write where your cursor is and act in \(byHand ? "the apps you allowed" : "apps") when you ask."
            }
            return "\(AppBrand.displayName) writes where your cursor is and acts in apps, only when you ask. " + (byHand
                ? "Add it to \(page) to let it. macOS will warn you that this gives control of your Mac."
                : "Allow \(page) to let it.")
        case .keys: return "Hold both keys, ask a question, then release. This sends a real request, with a picture of your whole screen."
        case .awake, .complete: return "Click the notch to write, or use your voice shortcut. You can revisit setup from the menu bar."
        }
    }
    private var label: String {
        if setup.proof != nil { return "Continue" }
        switch setup.step {
        case .wake: return "Wake \(AppBrand.displayName)"
        case .think:
            return account.isAwaitingLogin ? "Check sign-in" : "Continue"
        case .speak:
            if setup.prerequisites.voice { return "Continue" }
            if setup.voiceActive { return "Pause" }
            if setup.voicePreparing { return "Pausing…" }
            return setup.voicePaused ? "Resume" : "Enable voice"
        case .hear: return setup.listening ? "Finish test" : "Test microphone"
        case .see: return CGPreflightScreenCaptureAccess() ? "Check window" : "Allow Screen Recording"
        case .touch: return setup.prerequisites.accessibility ? "Continue" : "Open System Settings"
        case .keys: return "Waiting for shortcut…"
        case .awake, .complete: return "Start using \(AppBrand.displayName)"
        }
    }
    /// Think asks for one of the ways to connect until something can answer.
    private var choosesMind: Bool {
        setup.step == .think && setup.proof == nil && !account.isAwaitingLogin && !setup.prerequisites.account
    }
    private var title: String {
        setup.keyEntry.map { "Paste your \($0.provider.name) key." } ?? setup.step.title
    }
    /// A step that waits for the person elsewhere, or a key that was not accepted.
    private var needsAttention: Bool {
        setup.wait(awaitingLogin: account.isAwaitingLogin)?.kind == .waitingForUser
            || (setup.keyEntry != nil && setup.note != nil && !setup.busy)
    }
    private var words: some View {
        Text(description).font(SignatureTypography.font(size: 13.5)).foregroundStyle(.white.opacity(0.8))
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }
    /// Five lines, or three where the step shows something else below its words
    /// (Wake's link, the key caps while Keys waits for the shortcut).
    private var wordsRoom: CGFloat {
        setup.step == .wake || (setup.step == .keys && setup.proof == nil) ? 54 : 88
    }
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if setup.step == .wake && wakePhase == 2 {
                    Text(AppBrand.displayName.lowercased()).font(SignatureTypography.font(size: 42, weight: .semibold))
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else {
                    // Asleep until the notch opens, then the eyes wake on their own.
                    SignatureEyes(state: setup.step == .wake && wakePhase == 0 && !reduced ? .sleep :
                                      setup.listening ? .listening : setup.busy ? .loading : .idle,
                                  signal: needsAttention ? .attention : nil,
                                  outcome: setup.step == .wake && wakePhase == 1 ? .init(.wake, id: "wake") : nil)
                        .frame(width: 93, height: 56)
                }
            }.frame(height: 58)
            Text(title)
                .font(SignatureTypography.font(size: 20, weight: .medium))
            // The words keep their usual 48 points and grow only when they need more, up
            // to the room their step leaves. Longer text scrolls under a fade, so it never
            // stops on a cut line with no sign of more.
            ScrollView {
                words.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wordsHeight = $0 }
                    .padding(.bottom, wordsHeight > wordsRoom ? 14 : 0)
            }
            .frame(height: min(max(wordsHeight, 48), wordsRoom))
            .maskedScrollEdges(top: false, bottom: wordsHeight > wordsRoom, bottomHeight: 18)
            if setup.step == .keys && setup.proof == nil {
                HStack { ForEach(["⌘", "⌥"], id: \.self) { key in
                    Text(key).font(.system(size: 17)).frame(width: 38, height: 30)
                        .background(.white.opacity(setup.listening ? 0.25 : 0.09), in: RoundedRectangle(cornerRadius: 8))
                } }.accessibilityLabel("Hold Command and Option")
            }
            if let key = setup.keyEntry {
                SetupKeyEntry(provider: key.provider, busy: setup.busy, use: useKey, openKeyPage: openKeyPage,
                              back: { setup.leaveKey() }, takeKeyboard: takeKeyboard)
                    .id(key.provider.id)
            } else if choosesMind {
                SetupWays(keys: keys, account: account, enterKey: { setup.enterKey($0) }, connectChatGPT: primary)
                    .padding(.top, 4)
            } else { HStack(spacing: 14) {
                Button(action: {
                    if setup.step == .speak && setup.voiceActive { setup.cancelVoicePreparation() }
                    else { primary() }
                }) {
                    Text(label).padding(.horizontal, 12).padding(.vertical, 5)
                }
                    // The notch stays nonactivating; own both colors so an
                    // inactive native bezel cannot erase the label's contrast.
                    .buttonStyle(SignatureButtonStyle(.solid))
                    .disabled(setup.busy || (setup.step == .speak && setup.voicePreparing && !setup.voiceActive) || (setup.step == .think && account.isChangingAccount && !account.isAwaitingLogin) ||
                        (setup.step == .keys && setup.proof == nil))
                if setup.step == .think, account.isAwaitingLogin {
                    Button("Cancel sign-in") { account.cancelSignIn() }.buttonStyle(.plain)
                }
            } }
            if setup.step == .wake {
                Button("What will it ask for?") { showingRequirements = true }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.white.opacity(0.56))
                    .popover(isPresented: $showingRequirements) {
                        Text("A Claude key, your ChatGPT account or an OpenAI key; a one-time \(setup.voiceDownloadSize ?? "voice model") download; and three permissions: Microphone, Screen Recording, and \(setup.privacy.controlPage). Setup checks each one before Oko is ready.")
                            .font(.system(size: 13)).padding(18).frame(width: 300)
                    }
            }
            Spacer(minLength: 0)
            HStack(spacing: 9) {
                ForEach([SetupStep.think,.speak,.hear,.see,.touch], id: \.self) { sense in
                    let open = setup.hasPassed(sense)
                    Capsule().fill(Color.white.opacity(open || sense == setup.step ? 1 : 0.45))
                        .frame(width: 5, height: open ? 13 : sense == setup.step ? 6 : 2)
                        .rotationEffect(.degrees(3))
                        .accessibilityLabel("\(sense.rawValue): \(open ? "awake" : "pending")")
                }
            }.frame(height: 16)
        }.padding(.horizontal,26).padding(.vertical,14).frame(width: IslandLayout.width, height: 280)
        .foregroundStyle(.white).environment(\.colorScheme,.dark)
        .confirmationDialog("Sign out of this ChatGPT account?", isPresented: $confirmingSwitch) {
            Button("Sign out and switch", role: .destructive, action: switchAccount)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in observe() }
        .task(id: setup.step) {
            if setup.step == .wake {
                if !reduced { try? await Task.sleep(for: .milliseconds(240)) }; guard !Task.isCancelled else { return }
                wakePhase = 1
                // The wake itself: a failed try, wide open, a look to each side, then it finds you.
                if !reduced { try? await Task.sleep(for: .milliseconds(2600)) }; guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeIn(duration: 0.2)) { wakePhase = 2 }
                try? await Task.sleep(for: .seconds(1)); guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeOut(duration: 0.2)) { wakePhase = 3 }
            }
            if [.see, .touch].contains(setup.step) { observe() }
        }
    }
}
