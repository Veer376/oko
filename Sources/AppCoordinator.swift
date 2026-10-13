import AppKit
import Combine

/// Bridges the registered shortcut to the single voice session owner.
@MainActor
final class AppCoordinator: NSObject, ObservableObject {
    @Published var attachWindowContext = UserDefaults.standard.object(forKey: "attachWindowContext") as? Bool ?? true {
        didSet { UserDefaults.standard.set(attachWindowContext, forKey: "attachWindowContext") }
    }
    @Published private(set) var sceneContextMessage = "Window screenshots attach to requests when Screen Recording is allowed."
    private let sceneTracker = SceneTargetTracker()
    private let sceneStore = SceneArtifactStore()
    private let recordingScene = RecordingSceneBinding()
    private var latestSceneID: UUID?
    private var conversationTraceID = UUID()
    private var activeTrace: InteractionTraceSession?
    private var shortcutMonitorTrace: InteractionTraceSession?
    private var diagnosticHeartbeat: Task<Void, Never>?
    private var lastUIDiagnostic: DiagnosticDetails?
    @Published private(set) var diagnosticCapture: DiagnosticCaptureSummary?
    @Published private(set) var diagnosticMessage: String?
    @Published private(set) var voiceDisplay = VoiceDisplay()
    @Published private(set) var agentDisplay = CodexAgentDisplay()
    @Published private(set) var speechWarning: String?
    @Published private(set) var codexAccountMessage: String?
    @Published var speakResponses: Bool = (
        UserDefaults.standard.object(forKey: "speakResponses") as? Bool ?? true
    ) {
        didSet {
            guard oldValue != speakResponses else { return }
            UserDefaults.standard.set(speakResponses, forKey: "speakResponses")
            if !speakResponses { speech.cancel() }
            speechWarning = nil
            refreshOverlay()
        }
    }
    @Published private(set) var shortcutStatus: ModifierHotkeyStatus = .unavailable
    @Published private(set) var responseShortcutRegistered = false
    @Published private(set) var shortcutDiagnostics = ModifierHotkeyDiagnostics()
    @Published private(set) var isRecordingHeld = false
    @Published var keepCompanionVisible = UserDefaults.standard.bool(forKey: "keepCompanionVisible") {
        didSet {
            guard oldValue != keepCompanionVisible else { return }
            UserDefaults.standard.set(keepCompanionVisible, forKey: "keepCompanionVisible")
            pillLifetime.setKeepVisible(keepCompanionVisible, isBusy: isInteractionActive)
            refreshOverlay()
        }
    }
    @Published var selectedProvider: VoiceProviderChoice = VoiceProviderChoice(
        rawValue: UserDefaults.standard.string(forKey: "transcriptionProvider") ?? ""
    ) ?? .gemini {
        didSet {
            guard oldValue != selectedProvider else { return }
            reset()
            voiceController = nil
            UserDefaults.standard.set(selectedProvider.rawValue, forKey: "transcriptionProvider")
        }
    }
    private let pill = PillPanelController()
    private var pillLifetime = PillVisibilityLifetime(
        keepVisible: UserDefaults.standard.bool(forKey: "keepCompanionVisible")
    )
    private var pillDismissTask: Task<Void, Never>?
    private lazy var responseHotkey = ResponseHotkeyMonitor { [weak self] in
        self?.onResponseShortcut()
    }
    private lazy var workspaceEvents = WorkspaceLifecycleMonitor(
        onReset: { [weak self] in self?.reset() },
        onWake: { [weak self] in self?.shortcut.start() }
    )
    private var holdLimitTask: Task<Void, Never>?
    private var shortcutHeld = false
    private var manualRecording = false
    private lazy var shortcut = ModifierHotkeyMonitor(
        onDown: { [weak self] in
            guard let self, !self.manualRecording else { return }
            self.keyDown()
        },
        onUp: { [weak self] in
            guard let self, !self.manualRecording else { return }
            self.keyUp()
        },
        onCancelled: { [weak self] in self?.reset() },
        onStatus: { [weak self] status in
            guard let self else { return }
            shortcutStatus = status
            shortcutMonitorTrace?.event(status == .ready
                ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        },
        onDiagnostics: { [weak self] diagnostics in self?.shortcutDiagnostics = diagnostics }
    )
    private lazy var speech = SpeechCoordinator(
        onPlaying: { [weak self] active in
            guard let self else { return }
            pill.setSpeakingAudio(active: active)
            refreshOverlay()
        },
        onWarning: { [weak self] warning in self?.speechWarning = warning }
    )
    private lazy var agent: CodexAgentCoordinator = CodexAgentCoordinator(
        onRawDelta: { [weak self] delta in self?.speech.receive(delta: delta) },
        onCompleted: { [weak self] finalText in self?.speech.complete(finalText: finalText) },
        onFailed: { [weak self] in self?.speech.cancel() },
        onStarted: { [weak self] in
            guard let self else { return }
            if speakResponses { speech.begin(context: agent.currentDiagnosticContext) } else { speech.cancel() }
        },
        diagnostics: .shared,
        publish: { [weak self] next in
            guard let self else { return }
            agentDisplay = next
            refreshOverlay()
        }
    )

    private var voiceController: (any VoiceInteractionHandling)?
    private var voice: any VoiceInteractionHandling {
        if let voiceController { return voiceController }
        let publish: @MainActor (VoiceDisplay) -> Void = { [weak self] next in
            guard let self else { return }
            voiceDisplay = next
            if next.phase == .failed || next.phase == .idle { recordingScene.cancel() }
            refreshOverlay()
        }
        let transcriptReady: @MainActor (String, UUID) -> Void = { [weak self] text, id in
            guard let self, let request = recordingScene.take(id) else { return }
            agent.submit(text, trace: request.trace, scene: request.scene)
        }
        let controller: any VoiceInteractionHandling
        switch selectedProvider {
        case .gemini:
            controller = GeminiVoiceController(
                recorder: MicrophoneCapture(), provider: GeminiLiveProvider(),
                publish: publish, onFinalTranscript: transcriptReady
            )
        case .groq:
            controller = VoiceSessionController(
                recorder: MicrophoneCapture(), provider: GroqWhisperProvider(),
                publish: publish, onFinalTranscript: transcriptReady
            )
        }
        voiceController = controller
        return controller
    }

    override init() {
        super.init()
        _ = voice
        _ = agent
        shortcut.start()
        _ = responseHotkey
        responseShortcutRegistered = responseHotkey.isRegistered
        refreshOverlay()
        // A launch-level trace exists even when no shortcut is recognized;
        // pair it with the existing polling/chord counters in the menu.
        shortcutMonitorTrace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID,
            provider: "shortcut-monitor", trigger: .system
        )
        shortcutMonitorTrace?.event(shortcutStatus == .ready
            ? .shortcutPollingStarted : .shortcutPollingUnavailable)
        _ = workspaceEvents
        let diagnostics = DiagnosticStore.shared
        diagnostics.startHeartbeat()
        diagnosticHeartbeat = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                diagnostics.mainActorAlive()
                diagnosticCapture = diagnostics.captureSummary
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    func keyDown() {
        guard !shortcutHeld else { return }
        // Stop local audio at the very start of the shortcut callback: overlay
        // layout and other work must never delay audible interruption.
        speech.cancel()
        // Freeze the external window before presenting Companion or starting
        // asynchronous audio/transcription. Capture never delays mic startup.
        recordingScene.cancel()
        let scene = beginScene()
        // One trace spans the shortcut, microphone, transcription and Codex.
        speechWarning = nil
        let trace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID, provider: selectedProvider.rawValue,
            trigger: manualRecording ? .menu : .shortcut
        )
        activeTrace = trace
        trace.bindScene(scene.id)
        beginTemporaryPillPresentation()
        trace.event(manualRecording ? .manualStart : .shortcutPressed)
        voice.setTrace(trace)
        shortcutHeld = true
        isRecordingHeld = true
        agent.dismiss()
        voice.press()
        if let id = voice.recordingID, voiceDisplay.phase != .failed, voiceDisplay.phase != .idle {
            recordingScene.bind(id, scene: scene, trace: trace)
        } else { scene.discard() }
        holdLimitTask?.cancel()
        holdLimitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WAVEncoding.maxSeconds))
            guard !Task.isCancelled, let self else { return }
            if voiceDisplay.phase == .listening || voiceDisplay.phase == .preparing {
                voice.interruptForLimit()
            }
            // Lost key-up: prevent permanent lockout after the maximum hold.
            shortcutHeld = false
            manualRecording = false
            isRecordingHeld = false
            shortcut.resetHeldState()
            refreshOverlay()
        }
    }

    func keyUp() {
        guard shortcutHeld else { return }
        activeTrace?.event(manualRecording ? .manualStop : .shortcutReleased)
        shortcutHeld = false
        isRecordingHeld = false
        holdLimitTask?.cancel()
        voice.release()
    }

    func reset() {
        recordingScene.cancel()
        latestSceneID = nil
        if shortcutHeld {
            activeTrace?.event(.interactionCancelled, failure: .shortcutReset)
        }
        holdLimitTask?.cancel()
        shortcutHeld = false
        manualRecording = false
        isRecordingHeld = false
        shortcut.resetHeldState()
        voice.cancel()
        speech.cancel()
        agent.resetRuntime()
        agent.dismiss()
        pillLifetime.resetTransient()
        refreshOverlay()
    }

    func toggleManualRecording() {
        if isRecordingHeld {
            keyUp()
            manualRecording = false
        } else {
            shortcut.resetHeldState()
            manualRecording = true
            keyDown()
        }
    }

    func retryShortcut() {
        shortcut.start()
    }

    func checkShortcutAccess() {
        shortcut.refreshAuthorization()
    }

    func submitToCodex(_ question: String) {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let scene = beginScene()
        beginTemporaryPillPresentation()
        agent.submit(question, trace: activeTrace, scene: scene)
    }

    func submitTypedToCodex(_ question: String) {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let scene = beginScene()
        beginTemporaryPillPresentation()
        activeTrace = InteractionTraceStore.shared.begin(
            conversationID: conversationTraceID,
            provider: "codex", trigger: .typedQuestion
        )
        activeTrace?.bindScene(scene.id)
        agent.submit(question, trace: activeTrace, scene: scene)
    }

    func requestScreenRecording() {
        let granted = CGRequestScreenCaptureAccess()
        sceneContextMessage = granted ? "Screen Recording allowed. Submit a new request to capture its window."
            : "Allow Companion in System Settings → Privacy & Security → Screen Recording, then retry."
    }
    private func beginScene(target: Result<SceneTarget, SceneCaptureFailure>? = nil) -> SceneCaptureLease {
        let selected = attachWindowContext ? (target ?? sceneTracker.select()) : .failure(.disabled)
        let lease = SceneCaptureLease(target: selected, capturer: NativeWindowCapture(), store: sceneStore, diagnostics: .shared) { [weak self] id, evidence in
            guard let self, latestSceneID == id else { return }
            sceneContextMessage = evidence.summary
        }
        latestSceneID = lease.id
        switch selected {
        case .success(let target): sceneContextMessage = "Capturing window: \(target.application) · \(target.title)"
        case .failure(let reason): sceneContextMessage = reason.message
        }
        return lease
    }

    func copyInteractionTrace() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(InteractionTraceStore.shared.latestTimeline(), forType: .string)
    }

    func revealInteractionTrace() {
        NSWorkspace.shared.activateFileViewerSelecting([
            InteractionTraceStore.shared.directory
        ])
    }

    func startDiagnosticCapture() {
        DiagnosticStore.shared.registerSecrets([DevelopmentCredentials.geminiKey(), DevelopmentCredentials.groqKey(),
                                               DevelopmentCredentials.elevenLabsKey()].compactMap { $0 })
        if DiagnosticStore.shared.startCapture() == nil { diagnosticMessage = "A diagnostic capture is already active." }
        else { diagnosticMessage = "Capturing text, stderr and microphone audio for up to 15 minutes." }
        diagnosticCapture = DiagnosticStore.shared.captureSummary
    }
    func stopDiagnosticCapture() {
        DiagnosticStore.shared.stopCapture()
        diagnosticCapture = DiagnosticStore.shared.captureSummary
    }
    func deleteDiagnosticContent() {
        DiagnosticStore.shared.deleteContent(); diagnosticCapture = nil
        diagnosticMessage = "Captured content deleted; metadata remains available."
    }
    func exportDiagnostics(includeContent: Bool) {
        let selected = includeContent ? DiagnosticStore.shared.captureSummary?.id : nil
        guard !includeContent || selected != nil else { diagnosticMessage = "No content session is available."; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Companion-diagnostics-\(UUID().uuidString.prefix(8))"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await DiagnosticStore.shared.exportBundle(to: url, sessionID: selected)
                diagnosticMessage = "Diagnostic bundle exported. Check its manifest for incomplete evidence."
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { diagnosticMessage = "Diagnostic export failed; collection health records the failure." }
        }
    }

    func stopAnswer() {
        speech.cancel()
        agent.interrupt()
        refreshOverlay()
    }

    func resumeCodexQueue() { agent.resumeQueue() }
    func clearCodexQueue() { agent.clearQueue() }
    func signInToCodex() {
        codexAccountMessage = "Opening Codex sign-in…"
        Task {
            do {
                let url = try await agent.signIn()
                NSWorkspace.shared.open(url)
                codexAccountMessage = "Finish sign-in in your browser, then submit your request."
            } catch {
                codexAccountMessage = (error as? CodexAgentError)?.userMessage ?? "Codex sign-in could not start."
            }
        }
    }
    func quit() {
        diagnosticHeartbeat?.cancel()
        DiagnosticStore.shared.stopCapture(reason: "quit")
        reset()
        Task { await agent.shutdown(); await DiagnosticStore.shared.flush(); NSApplication.shared.terminate(nil) }
    }

    func toggleExpandedResponse() {
        onResponseShortcut()
    }

    private func onResponseShortcut() {
        // Separate from Command+Option PTT; opening a response must not cancel
        // or otherwise change the recording state.
        pill.toggleExpanded()
    }

    func newConversation() {
        reset()
        agent.newConversation()
        activeTrace?.event(.conversationRestarted)
        conversationTraceID = UUID()
        activeTrace = nil
    }

    private var isInteractionActive: Bool {
        if shortcutHeld || speech.isBusy { return true }
        switch voiceDisplay.phase {
        case .preparing, .listening, .finalizing: return true
        case .idle, .demo, .ready, .failed: break
        }
        switch agentDisplay.phase {
        case .connecting, .working, .stopping: return true
        case .idle, .completed, .interrupted, .failed: return false
        }
    }

    private func beginTemporaryPillPresentation() {
        pillLifetime.beginInteraction()
        refreshOverlay()
    }

    private func refreshOverlay() {
        let context = activeTrace?.diagnosticContext
        if let context { DiagnosticStore.shared.span("UILayout", context: context, begin: true) }
        defer { if let context { DiagnosticStore.shared.span("UILayout", context: context, begin: false) } }
        let details = DiagnosticDetails(phase: DiagnosticPhase(rawValue: String(describing: agentDisplay.phase)),
            running: isInteractionActive, visible: pillLifetime.isVisible, expanded: pill.isExpanded)
        if details != lastUIDiagnostic {
            lastUIDiagnostic = details
            DiagnosticStore.shared.emit("uiState", subsystem: .ui, context: context, details: details)
        }
        if pillLifetime.isVisible {
            pill.show(voiceDisplay, agent: agentDisplay)
        } else {
            pill.hide()
        }

        // A finished reply or error stays visible briefly, but an active
        // recording or streaming answer is never hidden by the idle timer.
        guard pillLifetime.needsIdleDismissal(isBusy: isInteractionActive) else {
            pillDismissTask?.cancel()
            pillDismissTask = nil
            return
        }
        guard pillDismissTask == nil else { return }
        let generation = pillLifetime.generation
        pillDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            pillDismissTask = nil
            pillLifetime.dismissIdleInteraction(
                expectedGeneration: generation, isBusy: isInteractionActive
            )
            refreshOverlay()
        }
    }
}
