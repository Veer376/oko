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
    @Published private(set) var voiceProgress: VoiceModelProgress?
    @Published private(set) var voiceError: String?
    private(set) var shown = false
    var recordingID: UUID?
    var typedSubmissionID: UUID?
    var questionID: UUID?
    private let voiceInstaller: VoiceModelInstaller
    @Published private var voiceJob: Task<Void, Never>?
    private var voiceGeneration = UUID()
    var voicePreparing: Bool { voiceJob != nil }
    private let voicePaths: VoiceModelPaths
    var voiceDownloadSize: String? {
        (try? voicePaths.manifest().bytes).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }
    private var generation = UUID()
    init(_ defaults: UserDefaults, voicePaths: VoiceModelPaths = .bundled, voiceInstaller: VoiceModelInstaller? = nil) {
        self.defaults = defaults
        self.voicePaths = voicePaths
        self.voiceInstaller = voiceInstaller ?? VoiceModelInstaller(paths: voicePaths)
        checkpoint = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SetupCheckpoint.self, from: $0) } ?? .init()
    }
    var step: SetupStep { checkpoint.step }
    var token: UUID { generation }
    func valid(_ token: UUID) -> Bool { shown && generation == token }
    func show() {
        if checkpoint.finished { checkpoint = .init(); save() }
        shown = true
        guard ![.wake, .think, .speak].contains(step), !checkpoint.skipped.contains(.speak) else { return }
        let ready = (try? voicePaths.manifest().packs.allSatisfy { voicePaths.isInstalled($0) }) == true
        if !ready || !checkpoint.open.contains(.speak) {
            checkpoint.step = .speak
            checkpoint.open.subtract([.speak, .hear])
            save()
        }
    }
    private func save() { defaults.set(try? JSONEncoder().encode(checkpoint), forKey: Self.key) }
    func hide() {
        shown = false; resetTransient()
        cancelVoicePreparation()
    }
    private func resetTransient() {
        generation = UUID(); proof = nil; note = nil; busy = false; listening = false; recordingID = nil; questionID = nil; typedSubmissionID = nil
    }
    func move(skip: Bool = false) {
        guard shown else { return }
        if [.think,.hear,.see,.touch].contains(step), proof == nil && !skip { return }
        if step == .think && skip { return }
        if step == .keys && !skip && proof == nil { return }
        if step == .speak {
            if skip { skipVoice() }
            else if voicePreparing || !checkpoint.open.contains(.speak) { return }
        }
        var next = checkpoint
        next.move(skipping: skip)
        checkpoint = next; resetTransient(); save()
    }
    func cancelVoicePreparation() {
        voiceGeneration = UUID()
        voiceJob?.cancel()
        voiceProgress = nil; voiceError = nil
    }

    func waitForVoicePreparationToStop() async { await voiceJob?.value }

    private func skipVoice() {
        cancelVoicePreparation()
        checkpoint.open.remove(.speak)
        checkpoint.open.remove(.hear)
        checkpoint.skipped.formUnion([.speak, .hear])
        save()
    }

    func prepareVoice() {
        guard shown, step == .speak, voiceJob == nil else { return }
        let generation = UUID()
        voiceGeneration = generation
        voiceError = nil; voiceProgress = .checking(.parakeet)
        checkpoint.skipped.subtract([.speak, .hear])
        save()
        let installer = voiceInstaller
        voiceJob = Task { [weak self] in
            let (updates, continuation) = AsyncStream.makeStream(of: VoiceModelProgress.self,
                                                                bufferingPolicy: .bufferingNewest(1))
            let observer = Task { [weak self] in
                for await progress in updates {
                    guard let self, self.voiceGeneration == generation else { return }
                    self.voiceProgress = progress
                }
            }
            let result: Result<Void, Error>
            do {
                try await installer.prepare { continuation.yield($0) }
                result = .success(())
            } catch { result = .failure(error) }
            continuation.finish()
            await observer.value
            guard let self else { return }
            self.voiceJob = nil
            guard self.shown, self.voiceGeneration == generation, !Task.isCancelled else { return }
            self.voiceProgress = nil
            switch result {
            case .success:
                self.checkpoint.open.insert(.speak)
                self.save()
            case .failure(let error):
                self.voiceError = error.localizedDescription
            }
        }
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
        case .speak:
            if setup.checkpoint.open.contains(.speak) { return "Voice is ready. Dictation and speech run on your Mac." }
            if let size = setup.voiceDownloadSize {
                return "Enable voice with a one-time \(size) download. You can skip this and keep typing."
            }
            return "Voice setup files are missing from this build. You can keep typing."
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
        case .speak:
            if setup.checkpoint.open.contains(.speak) { return "Continue" }
            return setup.voiceError == nil ? "Enable voice" : "Retry"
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
                    .disabled(setup.busy || (setup.step == .speak && setup.voicePreparing) || (setup.step == .think && account.isChangingAccount) ||
                        (setup.step == .keys && setup.proof == nil && (setup.checkpoint.open.contains(.hear) || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)))
                if setup.step == .think && account.snapshot?.connected == true && setup.note != nil && !setup.busy && setup.proof == nil {
                    Button("Switch account") { confirmingSwitch = true }.buttonStyle(.plain)
                }
                if [.speak,.hear,.see,.touch,.keys].contains(setup.step) && setup.proof == nil
                    && !(setup.step == .speak && setup.voiceProgress != nil) {
                    Button("Not now", action: skip).buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            if let progress = setup.voiceProgress {
                HStack {
                    Text(progress.message); Spacer()
                    Button("Cancel", action: setup.cancelVoicePreparation)
                }.font(.caption)
            } else if let error = setup.voiceError {
                Text(error).font(.caption).multilineTextAlignment(.center)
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
            if case let .downloading(_, bytes, total)? = setup.voiceProgress {
                ProgressView(value: Double(bytes), total: Double(total))
                    .progressViewStyle(.linear).tint(.white).accessibilityLabel("Voice model download")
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
