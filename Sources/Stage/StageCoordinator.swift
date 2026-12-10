// File: StageCoordinator.swift
// Connects stage actions (`say`, `ring`, `frame`, `arrow`, `point`, `clear`) from
// `OkoActionRouter` to `StagePacer`, `SpeechCoordinator`, the click-through overlay
// (`StageMarksPresenting`), `ScreenPointerStaleWatch` (24 pt scroll/app-switch invalidation),
// and compact notch live activity cues.

import AppKit
import Foundation

/// Live stage state projected into the compact notch right wing.
enum StageNotchActivity: Equatable, Sendable {
    case speaking
    case sketching
    case presentingCanvas
    case waitingForUser(StageWaitSpec)
}

@MainActor
final class StageCoordinator {
    private let snapshots: DisplaySnapshotStore
    private let pacer: StagePacer
    private let presenter: any StageMarksPresenting
    private let canvasPresenter: any CanvasPresenting
    private let staleWatch: ScreenPointerStaleWatch
    private let watcher: any StageActionWatching
    private let backdropSampler: StageBackdropSampler
    private let diagnostics: DiagnosticStore?

    private var activeSubmission: AgentSubmissionIdentity?
    private var speechActiveForTurn = false
    private var staleWatchStarted = false
    private var hasReceivedStageActions = false
    private var armedWaitForTurn = false
    private var lastMarkLandBeat: Int?
    private var currentNotchActivity: StageNotchActivity?
    private var notchActivityClearTask: Task<Void, Never>?

    var onEnqueueSpeechBeat: (@MainActor (Int, String) -> Void)? {
        get { pacer.onEnqueueSpeechBeat }
        set { pacer.onEnqueueSpeechBeat = newValue }
    }
    var onHostEvent: (@MainActor (HostEventEnvelope) -> Void)?
    var onWaitStatusChanged: (@MainActor (String?) -> Void)?
    var onNotchActivityChanged: (@MainActor (StageNotchActivity?) -> Void)?
    var onWaitMatched: (@MainActor (StageWaitSpec) -> Void)?
    var onMarkReleased: (@MainActor (ReleasedStageMark) -> Void)?
    var onCanvasStatementReleased: (@MainActor (ReleasedCanvasStatement) -> Void)?
    var onWaitArmed: (@MainActor (StageWaitSpec) -> Void)?
    var onCanvasDismissed: (@MainActor (String) -> Void)? {
        didSet { canvasPresenter.onCanvasDismissed = onCanvasDismissed }
    }
    var onCanvasUserRequest: (@MainActor (CanvasUserRequest) -> Void)? {
        didSet { canvasPresenter.onCanvasUserRequest = onCanvasUserRequest }
    }
    var onSoundCue: (@MainActor (ShortcutSoundPlayer.Cue) -> Void)? {
        didSet { canvasPresenter.onSoundCue = onSoundCue }
    }

    init(
        snapshots: DisplaySnapshotStore,
        pacer: StagePacer = StagePacer(),
        presenter: any StageMarksPresenting = StageOverlayController(),
        canvasPresenter: (any CanvasPresenting)? = nil,
        staleWatch: ScreenPointerStaleWatch = ScreenPointerStaleWatch(),
        watcher: any StageActionWatching = StageActionWatcher(),
        backdropSampler: StageBackdropSampler = StageBackdropSampler(),
        diagnostics: DiagnosticStore? = .shared
    ) {
        self.snapshots = snapshots
        self.pacer = pacer
        self.presenter = presenter
        let snapshotProvider: CanvasMediaStore.SnapshotPathProvider = { [weak snapshots] requestedID in
            await MainActor.run {
                guard let snap = snapshots?.current else { return nil }
                if let requestedID, !requestedID.isEmpty, requestedID != "latest", requestedID != "active",
                   snap.shortID != requestedID, snap.id.uuidString != requestedID {
                    return nil
                }
                return URL(fileURLWithPath: snap.imagePath)
            }
        }
        self.canvasPresenter = canvasPresenter ?? CanvasCoordinator(snapshotPathProvider: snapshotProvider)
        self.staleWatch = staleWatch
        self.watcher = watcher
        self.backdropSampler = backdropSampler
        self.diagnostics = diagnostics

        pacer.onEmitMark = { [weak self] released in
            self?.emitReleasedMark(released)
        }
        pacer.onEmitCanvasStatement = { [weak self] statement in
            self?.emitCanvasStatement(statement)
        }
        pacer.onInterruptCanvas = { [weak self] in
            self?.canvasPresenter.interrupt()
        }
        pacer.onBeatReached = { [weak self] beat in
            self?.canvasPresenter.beatStarted(beat)
        }
        pacer.onAnswerStarted = { [weak self] in
            self?.canvasPresenter.answerStarted()
        }
        pacer.onSpokenBeatChanged = { [weak self] beat in
            self?.canvasPresenter.spokenBeatChanged(beat)
        }
        pacer.onMarkNotDrawn = { [weak self] _ in
            self?.diagnostics?.emit("stageMarkNotDrawn", subsystem: .ui, details: .init(outcome: .dropped))
        }
        pacer.onArmWait = { [weak self] spec in
            self?.armWait(spec)
        }
        pacer.onUpdateBeatOpacity = { [weak self] beat, opacity in
            self?.presenter.updateBeatOpacity(beat: beat, opacity: opacity)
        }
        pacer.onClearMarksWithReason = { [weak self] reason in
            self?.presenter.clearMarks(reason: reason)
        }
    }

    /// Returns one `OkoActionHandler` per stage action defined in `OkoActionKind.stageCases`.
    func makeHandlers() -> [any OkoActionHandler] {
        OkoActionKind.stageCases.map { kind in
            StageActionAdapter(actionName: kind.rawValue, coordinator: self)
        }
    }

    func configureSpeechActive(_ active: Bool) {
        speechActiveForTurn = active
        if !hasReceivedStageActions {
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            pacer.beginTurn(speechActive: active, reducedMotion: reduced)
        }
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        guard activeSubmission != identity else { return }
        activeSubmission = identity
        hasReceivedStageActions = false
        lastMarkLandBeat = nil
        disarmWatcher()
        clearNotchActivity()
        staleWatchStarted = false
        staleWatch.stop()
        presenter.dismissImmediately()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pacer.beginTurn(speechActive: speechActiveForTurn, reducedMotion: reduced)
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        activeSubmission = turn
        hasReceivedStageActions = false
        lastMarkLandBeat = nil
        disarmWatcher()
        clearNotchActivity()
        staleWatchStarted = false
        staleWatch.stop()
        presenter.clearMarks(reason: .freeze)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pacer.beginTurn(speechActive: speechActiveForTurn, reducedMotion: reduced)
    }

    func handle(_ action: OkoAction, context: OkoActionContext) {
        guard activeSubmission == nil || activeSubmission == context.submission else { return }
        if activeSubmission == nil { turnStarted(context.submission) }
        hasReceivedStageActions = true
        if action.name == OkoActionKind.say.rawValue {
            publishNotchActivity(.speaking, holdFor: 2.4)
        }
        pacer.receive(action)
    }

    func onBeatStarted(_ beat: Int, estimatedDuration: Double) {
        if hasReceivedStageActions {
            publishNotchActivity(.speaking, holdFor: max(1.0, estimatedDuration + 0.35))
        }
        pacer.onBeatStarted(beat, estimatedDuration: estimatedDuration)
    }

    func onBeatDurationUpdated(_ beat: Int, actualDuration: Double) {
        if hasReceivedStageActions && currentNotchActivity == .speaking {
            publishNotchActivity(.speaking, holdFor: max(0.8, actualDuration + 0.35))
        }
        pacer.onBeatDurationUpdated(beat, actualDuration: actualDuration)
    }

    func onBeatFallback() {
        pacer.fallbackToReadingClock()
    }

    /// Updates the canvas surface style (Glass / Paper / Glass + Paper) for open and future canvases.
    func setCanvasStyle(_ style: CanvasStyle) {
        canvasPresenter.setStyle(style)
    }

    /// Registers trusted `https://` URLs (from user prompts or tool outputs) for canvas media loading.
    func allowCanvasRemoteMediaURLs(from text: String) {
        canvasPresenter.allowRemoteMediaURLs(from: text)
    }

    /// Called when the current turn's spoken or silent answer finishes.
    func turnCompleted() {
        pacer.speechEnded()
        canvasPresenter.turnCompleted()
    }

    /// Dismisses all canvases immediately.
    func dismissCanvases() {
        canvasPresenter.dismissAll()
    }

    /// Snapshot of currently open canvases for agent runtime context.
    var openCanvases: [OpenCanvasSummary] {
        canvasPresenter.openCanvases
    }

    /// Brings a kept canvas to the front when the user clicks its Focus pill.
    func focusCanvas(id: String) {
        canvasPresenter.focusCanvas(id: id)
    }

    /// True while a stage wait, stale watch, notch activity, or paced beat is active.
    var isActive: Bool {
        armedWaitForTurn || staleWatchStarted || currentNotchActivity != nil || pacer.isActive
    }

    /// Stops all pending stage beats, disarms any active `wait_for`, and freezes active marks out.
    func stop() {
        disarmWatcher()
        clearNotchActivity()
        staleWatch.stop()
        staleWatchStarted = false
        pacer.stop()
    }

    private func emitCanvasStatement(_ statement: ReleasedCanvasStatement) {
        canvasPresenter.setScreen(snapshots.current?.signature)
        canvasPresenter.applyCanvasStatement(statement)
        if statement.actionName != "clear" {
            publishNotchActivity(.presentingCanvas, holdFor: 2.4)
        }
        onCanvasStatementReleased?(statement)
    }

    private func emitReleasedMark(_ released: ReleasedStageMark) {
        guard let snapshot = snapshots.current else { return }
        ensureStaleWatch()
        let inkTone = backdropSampler.inkTone(for: released.mark, snapshot: snapshot)
        presenter.showMark(released, displaySignature: snapshot.signature, inkTone: inkTone)
        if lastMarkLandBeat != released.beat {
            lastMarkLandBeat = released.beat
            onSoundCue?(.markLand)
        }
        publishNotchActivity(.sketching, holdFor: max(1.15, released.drawDuration + 0.65))
        onMarkReleased?(released)
    }

    private func armWait(_ spec: StageWaitSpec) {
        guard !armedWaitForTurn, let snapshot = snapshots.current else { return }
        let signature = snapshot.signature
        armedWaitForTurn = true
        ensureStaleWatch()
        staleWatch.suppressClicks = (spec.event == .click)
        let waitTone: StageInkTone = {
            if let region = spec.region {
                return backdropSampler.inkTone(forNormalizedRect: region, snapshot: snapshot)
            }
            return backdropSampler.inkTone(forNormalizedRect: CGRect(x: 380, y: 20, width: 240, height: 100), snapshot: snapshot)
        }()
        presenter.setActiveWait(spec, displaySignature: signature, inkTone: waitTone)
        onWaitStatusChanged?(spec.pillStatusText)
        publishNotchActivity(.waitingForUser(spec), holdFor: nil)
        onWaitArmed?(spec)
        let speakResponse = speechActiveForTurn
        watcher.start(
            spec: spec,
            displaySignature: signature,
            speakResponse: speakResponse,
            onModifiersChanged: { [weak self] flags in
                self?.presenter.updateHeldModifiers(flags)
            }
        ) { [weak self] outcome in
            guard let self else { return }
            self.staleWatch.suppressClicks = false
            self.onWaitStatusChanged?(nil)
            self.clearNotchActivity()
            switch outcome {
            case .matched(let envelope):
                self.staleWatch.stop()
                self.staleWatchStarted = false
                self.presenter.finishWait(outcome: .matched)
                self.onWaitMatched?(spec)
                self.onHostEvent?(envelope)
            case .timedOut:
                self.staleWatch.stop()
                self.staleWatchStarted = false
                self.presenter.finishWait(outcome: .timedOut)
            case .cancelled:
                self.staleWatch.stop()
                self.staleWatchStarted = false
                self.presenter.finishWait(outcome: .cancelled)
            }
        }
    }

    private func publishNotchActivity(_ next: StageNotchActivity, holdFor seconds: Double?) {
        // An active wait_for() owns the right wing until resolved or cancelled.
        if case .waitingForUser = currentNotchActivity, case .waitingForUser = next {
            // Allow updating the same wait spec
        } else if case .waitingForUser = currentNotchActivity {
            return
        }
        notchActivityClearTask?.cancel()
        notchActivityClearTask = nil
        if currentNotchActivity != next {
            currentNotchActivity = next
            onNotchActivityChanged?(next)
        }
        if let seconds, seconds > 0 {
            notchActivityClearTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int((seconds * 1000).rounded())))
                guard let self, !Task.isCancelled, self.currentNotchActivity == next else { return }
                self.currentNotchActivity = nil
                self.onNotchActivityChanged?(nil)
            }
        }
    }

    private func clearNotchActivity() {
        notchActivityClearTask?.cancel()
        notchActivityClearTask = nil
        if currentNotchActivity != nil {
            currentNotchActivity = nil
            onNotchActivityChanged?(nil)
        }
    }

    private func ensureStaleWatch() {
        guard !staleWatchStarted else { return }
        staleWatchStarted = true
        staleWatch.start(timeout: 0, onScrollProgress: { [weak self] offset in
            self?.presenter.setScrollSlip(offset)
        }) { [weak self] _ in
            guard let self else { return }
            self.staleWatchStarted = false
            self.disarmWatcher()
            self.pacer.markSnapshotStale()
            self.diagnostics?.emit("stageMarksCleared", subsystem: .ui,
                                   details: .init(outcome: .cancelled))
        }
    }

    private func disarmWatcher() {
        armedWaitForTurn = false
        staleWatch.suppressClicks = false
        watcher.cancel()
        presenter.setActiveWait(nil, displaySignature: nil)
        onWaitStatusChanged?(nil)
        if case .waitingForUser = currentNotchActivity {
            clearNotchActivity()
        }
    }
}

/// Thin adapter registering one stage action name on `OkoActionRouter`.
@MainActor
private final class StageActionAdapter: OkoActionHandler {
    let actionName: String
    private weak var coordinator: StageCoordinator?

    init(actionName: String, coordinator: StageCoordinator) {
        self.actionName = actionName
        self.coordinator = coordinator
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        coordinator?.turnStarted(identity)
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        coordinator?.turnSteered(turn, by: input)
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        coordinator?.handle(action, context: context)
    }
}
