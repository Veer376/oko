import SwiftUI
import AVFoundation
import ApplicationServices
import IslandUI

enum SetupStep: String, Codable, CaseIterable {
    case wake, think, speak, hear, see, touch, keys, awake
    var title: String {
        switch self {
        case .wake: "This is \(AppBrand.displayName)."
        case .think: "First, a mind."
        case .speak: "Next, words."
        case .hear: "Let \(AppBrand.displayName) hear."
        case .see: "A window into your Mac."
        case .touch: "Read what you select."
        case .keys: "Hold ⌘ and ⌥ together."
        case .awake: "Your Mac, awake."
        }
    }
}

struct SetupCheckpoint: Codable, Equatable {
    var step = SetupStep.wake
    var open: Set<SetupStep> = []
    var skipped: Set<SetupStep> = []
    var finished = false
    mutating func move(skipping: Bool) {
        if [.think,.speak,.hear,.see,.touch].contains(step) {
            if skipping { skipped.insert(step) } else { open.insert(step) }
        }
        if step == .speak && skipping { skipped.insert(.hear); step = .see; return }
        if let i = SetupStep.allCases.firstIndex(of: step), i + 1 < SetupStep.allCases.count {
            step = SetupStep.allCases[i+1]
        } else { finished = true }
    }
}

@MainActor
final class NotchOnboarding: ObservableObject {
    static let key = "oko.notchOnboarding.v1"
    private let defaults: UserDefaults
    @Published private(set) var checkpoint: SetupCheckpoint
    @Published var proof: String?
    @Published var note: String?
    @Published var busy = false
    @Published var listening = false
    @Published var accessibilityGranted = false
    @Published var voiceProgress: String?
    @Published var voiceError: String?
    private(set) var shown = false
    var recordingID: UUID?
    var typedSubmissionID: UUID?
    var questionID: UUID?
    private var voiceJob: Task<Void,Never>?
    private var generation = UUID()
    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        checkpoint = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SetupCheckpoint.self, from: $0) } ?? .init()
    }
    var step: SetupStep { checkpoint.step }
    var token: UUID { generation }
    func valid(_ token: UUID) -> Bool { shown && generation == token }
    func show() {
        if checkpoint.finished { checkpoint = .init(); save() }
        shown = true
        if ![.wake,.think,.speak].contains(step), !checkpoint.open.contains(.speak), !checkpoint.skipped.contains(.speak) {
            voiceError = "Voice preparation was interrupted. Retry to check the local models."
        }
    }
    private func save() { defaults.set(try? JSONEncoder().encode(checkpoint), forKey: Self.key) }
    func hide() {
        shown = false; resetTransient()
        voiceJob?.cancel(); voiceJob = nil; voiceProgress = nil; voiceError = nil
    }
    private func resetTransient() {
        generation = UUID(); proof = nil; note = nil; busy = false; listening = false; recordingID = nil; questionID = nil; typedSubmissionID = nil
    }
    func move(skip: Bool = false) {
        guard shown else { return }
        if [.think,.hear,.see,.touch].contains(step), proof == nil && !skip { return }
        if step == .think && skip { return }
        if step == .keys && !skip && proof == nil { return }
        if step == .speak && !skip && voiceProgress == nil && !checkpoint.open.contains(.speak) { return }
        if step == .awake && (voiceProgress != nil || voiceError != nil) { return }
        var next = checkpoint
        next.move(skipping: skip)
        if step == .speak && !skip && !checkpoint.open.contains(.speak) { next.open.remove(.speak) }
        checkpoint = next; resetTransient(); save()
    }
    func skipVoice() {
        voiceJob?.cancel(); voiceJob = nil; voiceProgress = nil; voiceError = nil
        checkpoint.skipped.insert(.speak); save()
    }
    func prepareVoice() {
        guard shown, voiceJob == nil else { return }
        voiceError = nil; voiceProgress = "Preparing recognition…"
        checkpoint.skipped.remove(.speak); save()
        voiceJob = Task { [weak self] in
            do {
                try await SetupVoiceModels.prepare(LocalASRPaths.parakeetWorker, key: "ready")
                try Task.checkCancellation()
                self?.voiceProgress = "Preparing speech…"
                try await SetupVoiceModels.prepare(PhononSpeechSession.installedWorker, key: "type")
                try Task.checkCancellation()
                self?.checkpoint.open.insert(.speak); self?.save()
            } catch {
                guard !Task.isCancelled else { return }
                self?.voiceError = error.localizedDescription
            }
            self?.voiceProgress = nil; self?.voiceJob = nil
        }
    }
}

/// Both development workers initialize their pinned engine and then read stdin.
/// EOF makes them exit after readiness. Never synthesize or capture a sample here.
@MainActor
enum SetupVoiceModels {
    static func prepare(_ url: URL, key: String) async throws {
        func failure(_ message: String) -> NSError { NSError(domain: "Oko.VoiceSetup", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw failure("The local voice helper is not installed. Install the speech workers for this build, or continue with typing.")
        }
        let process = Process()
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: log, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: log) }
        let output = try FileHandle(forUpdating: log)
        defer { try? output.close() }
        process.executableURL = url; process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice; process.standardOutput = output
        try Task.checkCancellation()
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(600))
        while process.isRunning {
            try await Task.sleep(for: .milliseconds(150))
            guard ContinuousClock.now < deadline else { throw failure("Preparing voice timed out. Check your connection and retry.") }
        }
        try Task.checkCancellation()
        let count = try output.seekToEnd()
        try output.seek(toOffset: count > 65536 ? count - 65536 : 0)
        let data = try output.readToEnd() ?? Data()
        guard process.terminationStatus == 0, data.split(separator: 10).contains(where: {
            guard let json = try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] else { return false }
            return key == "type" ? json["type"] as? String == "ready" : json["ready"] as? Bool == true
        }) else { throw failure("The voice model did not become ready. Check storage and connection, then retry.") }
    }
}

@MainActor
struct NotchSetupCard: View {
    @ObservedObject var setup: NotchOnboarding
    @ObservedObject var account: CodexAccountStore
    let primary: () -> Void
    let skip: () -> Void
    let close: () -> Void
    let observe: () -> Void
    let typeQuestion: (String) -> Void
    let focusEditor: () -> Void
    let switchAccount: () -> Void
    @State private var confirmingSwitch = false
    @State private var draft = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var wakePhase = 0
    private var description: String {
        if let proof = setup.proof { return proof }
        if let note = setup.note { return note }
        switch setup.step {
        case .wake: return "\(AppBrand.displayName) lives here, above your windows. Wake its senses one at a time."
        case .think: return account.error ?? (account.isAwaitingLogin ? "Finish signing in in your browser, then come back here." : "Connect your ChatGPT account before granting any permissions.")
        case .speak: return "Use Parakeet for dictation and Phonon for speech. \(AppBrand.displayName) will prepare their local models and download missing files."
        case .hear: return setup.listening ? "Say hello, then finish the test." : "Try a short local microphone test. The test phrase is not sent to the agent."
        case .see: return "Allow Screen Recording in System Settings, then switch to a window with a title. This check reads its name."
        case .touch: return "Allow Accessibility, select a few words in another app, then click here to read them."
        case .keys: return setup.checkpoint.open.contains(.hear) ? "Hold both keys, ask a question, then release. This sends a real request using your current context settings." : "Click the notch and type your question. You can set up voice later."
        case .awake: return "Click the notch to write, or use your voice shortcut. You can revisit setup from the menu bar."
        }
    }
    private var label: String {
        if setup.proof != nil { return "Continue" }
        switch setup.step {
        case .wake: return "Wake \(AppBrand.displayName)"
        case .think: return account.snapshot?.authType == "chatgpt" ? "Check account" : account.isAwaitingLogin ? "Check sign-in" : "Sign in with ChatGPT"
        case .speak: return "Use local voice"
        case .hear: return setup.listening ? "Finish test" : "Test microphone"
        case .see: return CGPreflightScreenCaptureAccess() ? "Check window" : "Allow Screen Recording"
        case .touch: return setup.accessibilityGranted ? "Read selection" : "Open System Settings"
        case .keys: return setup.checkpoint.open.contains(.hear) ? "Waiting for shortcut…" : "Ask"
        case .awake: return "Start using \(AppBrand.displayName)"
        }
    }
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if setup.step == .wake && wakePhase == 2 {
                    Text(AppBrand.displayName.lowercased()).font(SignatureTypography.font(size: 42, weight: .semibold))
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else {
                    SignatureEyes(state: setup.listening ? .listening : setup.busy ? .loading : .idle)
                        .frame(width: 93, height: 56)
                        .scaleEffect(y: setup.step == .wake && wakePhase == 0 && !reduced ? 0.12 : 1)
                }
            }.frame(height: 58)
            Text(setup.step == .keys && !setup.checkpoint.open.contains(.hear) ? "Ask from the notch." : setup.step.title)
                .font(SignatureTypography.font(size: 20, weight: .medium))
            ScrollView {
                Text(description).font(SignatureTypography.font(size: 13.5)).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }.frame(height: 48)
            if setup.step == .keys && setup.proof == nil {
                if setup.checkpoint.open.contains(.hear) {
                    HStack { ForEach(["⌘", "⌥"], id: \.self) { key in
                        Text(key).font(.system(size: 17)).frame(width: 38, height: 30)
                            .background(.white.opacity(setup.listening ? 0.25 : 0.09), in: RoundedRectangle(cornerRadius: 8))
                    } }.accessibilityLabel("Hold Command and Option")
                } else {
                    TextField("Ask a question…", text: $draft)
                        .textFieldStyle(.roundedBorder).onTapGesture(perform: focusEditor)
                        .onSubmit { if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { typeQuestion(draft) } }
                }
            }
            HStack(spacing: 14) {
                Button(label) {
                    if setup.step == .keys && setup.proof == nil && !setup.checkpoint.open.contains(.hear) { typeQuestion(draft) }
                    else { primary() }
                }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    .disabled(setup.busy || (setup.step == .think && account.isChangingAccount) ||
                        (setup.step == .keys && setup.proof == nil && (setup.checkpoint.open.contains(.hear) || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) ||
                        (setup.step == .awake && (setup.voiceProgress != nil || setup.voiceError != nil)))
                if setup.step == .think && account.snapshot?.connected == true && setup.note != nil && !setup.busy && setup.proof == nil {
                    Button("Switch account") { confirmingSwitch = true }.buttonStyle(.plain)
                }
                if [.speak,.hear,.see,.touch,.keys].contains(setup.step) && setup.proof == nil { Button("Not now", action: skip).buttonStyle(.plain) }
            }
            Spacer(minLength: 0)
            if let progress = setup.voiceProgress {
                HStack { Text(progress); Spacer(); Button("Cancel", action: setup.skipVoice) }.font(.caption)
            } else if let error = setup.voiceError {
                HStack { Text(error).font(.caption); Spacer(); Button("Retry", action: setup.prepareVoice); Button("Skip", action: setup.skipVoice) }
            }
            HStack(spacing: 9) {
                ForEach([SetupStep.think,.speak,.hear,.see,.touch], id: \.self) { sense in
                    let skipped = setup.checkpoint.skipped.contains(sense), open = setup.checkpoint.open.contains(sense)
                    Capsule().fill(skipped ? .clear : Color.white.opacity(open || sense == setup.step ? 1 : 0.45))
                        .frame(width: 5, height: open || skipped ? 13 : sense == setup.step ? 6 : 2)
                        .overlay { if skipped { Capsule().stroke(.secondary) } }.rotationEffect(.degrees(3))
                        .accessibilityLabel("\(sense.rawValue): \(open ? "awake" : skipped ? "skipped" : "pending")")
                }
            }.frame(height: 16)
        }.padding(.horizontal,26).padding(.vertical,14).frame(width: 448, height: 280)
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").padding(8) }.buttonStyle(.plain)
                .foregroundStyle(.secondary).help("Resume setup later").accessibilityLabel("Resume setup later").padding(6)
        }
        .overlay(alignment: .bottom) {
            if setup.voiceProgress != nil {
                ProgressView(value: setup.voiceProgress == "Preparing speech…" ? 1 : 0, total: 2)
                    .progressViewStyle(.linear).tint(.white).accessibilityLabel("Voice models ready")
            }
        }
        .foregroundStyle(.white).environment(\.colorScheme,.dark)
        .confirmationDialog("Sign out of this ChatGPT account?", isPresented: $confirmingSwitch) {
            Button("Sign out and switch", role: .destructive, action: switchAccount)
        }
        .task(id: setup.step) {
            if setup.step == .wake {
                if !reduced { try? await Task.sleep(for: .milliseconds(240)) }; guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeOut(duration: 0.3)) { wakePhase = 1 }
                if !reduced { try? await Task.sleep(for: .milliseconds(450)) }; guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeIn(duration: 0.2)) { wakePhase = 2 }
                try? await Task.sleep(for: .seconds(1)); guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeOut(duration: 0.2)) { wakePhase = 3 }
            }
            guard [.think,.see,.touch].contains(setup.step) else { return }
            while !Task.isCancelled { observe(); do { try await Task.sleep(for: .seconds(1)) } catch { return } }
        }
    }
}
