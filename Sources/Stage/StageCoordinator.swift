// File: StageCoordinator.swift
// Connects stage actions (`say`, `ring`, `frame`, `arrow`, `point`, `clear`) from
// `OkoActionRouter` to `StagePacer`, `SpeechCoordinator`, the click-through overlay
// (`StageMarksPresenting`), and `ScreenPointerStaleWatch` (24 pt scroll/app-switch invalidation).

import AppKit
import Foundation

@MainActor
final class StageCoordinator {
    private let snapshots: DisplaySnapshotStore
    private let pacer: StagePacer
    private let presenter: any StageMarksPresenting
    private let staleWatch: ScreenPointerStaleWatch
    private let watcher: any StageActionWatching
    private let diagnostics: DiagnosticStore?

    private var activeSubmission: AgentSubmissionIdentity?
    private var speechActiveForTurn = false
    private var staleWatchStarted = false
    private var hasReceivedStageActions = false
    private var armedWaitForTurn = false

    var onEnqueueSpeechBeat: (@MainActor (Int, String) -> Void)? {
        get { pacer.onEnqueueSpeechBeat }
        set { pacer.onEnqueueSpeechBeat = newValue }
    }
    var onHostEvent: (@MainActor (HostEventEnvelope) -> Void)?
    var onWaitStatusChanged: (@MainActor (String?) -> Void)?

    init(
        snapshots: DisplaySnapshotStore,
        pacer: StagePacer = StagePacer(),
        presenter: any StageMarksPresenting = StageOverlayController(),
        staleWatch: ScreenPointerStaleWatch = ScreenPointerStaleWatch(),
        watcher: any StageActionWatching = StageActionWatcher(),
        diagnostics: DiagnosticStore? = .shared
    ) {
        self.snapshots = snapshots
        self.pacer = pacer
        self.presenter = presenter
        self.staleWatch = staleWatch
        self.watcher = watcher
        self.diagnostics = diagnostics

        pacer.onEmitMark = { [weak self] released in
            self?.emitReleasedMark(released)
        }
        pacer.onArmWait = { [weak self] spec in
            self?.armWait(spec)
        }
        pacer.onUpdateBeatOpacity = { [weak self] beat, opacity in
            self?.presenter.updateBeatOpacity(beat: beat, opacity: opacity)
        }
        pacer.onClearMarks = { [weak self] fade in
            self?.presenter.clearMarks(fadeDuration: fade)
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
        disarmWatcher()
        staleWatchStarted = false
        staleWatch.stop()
        presenter.dismissImmediately()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pacer.beginTurn(speechActive: speechActiveForTurn, reducedMotion: reduced)
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        activeSubmission = turn
        hasReceivedStageActions = false
        disarmWatcher()
        staleWatchStarted = false
        staleWatch.stop()
        presenter.clearMarks(fadeDuration: StagePacer.interruptFadeDuration)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pacer.beginTurn(speechActive: speechActiveForTurn, reducedMotion: reduced)
    }

    func handle(_ action: OkoAction, context: OkoActionContext) {
        guard activeSubmission == nil || activeSubmission == context.submission else { return }
        if activeSubmission == nil { turnStarted(context.submission) }
        hasReceivedStageActions = true
        pacer.receive(action)
    }

    func onBeatStarted(_ beat: Int, estimatedDuration: Double) {
        pacer.onBeatStarted(beat, estimatedDuration: estimatedDuration)
    }

    func onBeatDurationUpdated(_ beat: Int, actualDuration: Double) {
        pacer.onBeatDurationUpdated(beat, actualDuration: actualDuration)
    }

    func onBeatFallback() {
        pacer.fallbackToReadingClock()
    }

    /// Stops all pending stage beats, disarms any active `wait_for`, and fades active marks.
    func stop() {
        disarmWatcher()
        staleWatch.stop()
        staleWatchStarted = false
        pacer.stop()
    }

    private func emitReleasedMark(_ released: ReleasedStageMark) {
        guard let signature = snapshots.current?.signature else { return }
        ensureStaleWatch()
        presenter.showMark(released, displaySignature: signature)
    }

    private func armWait(_ spec: StageWaitSpec) {
        guard !armedWaitForTurn, let signature = snapshots.current?.signature else { return }
        armedWaitForTurn = true
        ensureStaleWatch()
        staleWatch.suppressClicks = (spec.event == .click)
        onWaitStatusChanged?(spec.pillStatusText)
        let speakResponse = speechActiveForTurn
        watcher.start(spec: spec, displaySignature: signature, speakResponse: speakResponse) { [weak self] outcome in
            guard let self else { return }
            self.staleWatch.suppressClicks = false
            self.onWaitStatusChanged?(nil)
            switch outcome {
            case .matched(let envelope):
                self.staleWatch.stop()
                self.staleWatchStarted = false
                self.presenter.clearMarks(fadeDuration: StagePacer.interruptFadeDuration)
                self.onHostEvent?(envelope)
            case .timedOut:
                self.staleWatch.stop()
                self.staleWatchStarted = false
                self.presenter.clearMarks(fadeDuration: 0.25)
            case .cancelled:
                self.staleWatch.stop()
                self.staleWatchStarted = false
                self.presenter.clearMarks(fadeDuration: StagePacer.interruptFadeDuration)
            }
        }
    }

    private func ensureStaleWatch() {
        guard !staleWatchStarted else { return }
        staleWatchStarted = true
        staleWatch.start(timeout: 0) { [weak self] _ in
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
        onWaitStatusChanged?(nil)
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
