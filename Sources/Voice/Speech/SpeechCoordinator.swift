// File: SpeechCoordinator.swift
// Owns a single turn's TTS synthesis session and audio playback lifecycle, including
// beat-indexed `say()` speech queuing and turn-fenced beat callbacks for `StagePacer`.

import Foundation

private enum SpeechCommand: Sendable {
    case phrase(SpeechPhrase, flush: Bool)
    case beat(Int, SpeechPhrase, estimatedDuration: Double, flush: Bool)
    case messageBoundary
    case complete
}

/// Owns exactly one answer-to-audio turn. The input queue is serialized independently
/// of the worker's audio receive loop; synthesis does not block model deltas.
/// A new PTT press invalidates all callbacks before stopping old playback.
@MainActor
final class SpeechCoordinator {
    private let diagnostics: DiagnosticStore
    private let makeProvider: @MainActor () -> any SpeechStreamingProvider
    private let makePlayer: @MainActor (
        Float,
        @escaping @MainActor (Bool) -> Void,
        @escaping @MainActor (SpeechFailure) -> Void
    ) -> any SpeechAudioPlaying
    private let onPlaying: @MainActor (Bool) -> Void
    private let onWarning: @MainActor (String?) -> Void
    private let onFinished: @MainActor () -> Void
    private let firstAudioWait: @MainActor (Double) async throws -> Void
    private let outputRouteMonitor: any AudioOutputRouteMonitoring
    private var initialOutputRoute: AudioOutputRouteKind?

    private(set) var automaticSubmissionID: UUID?
    private(set) var failure: SpeechFailure?
    private var omittedPrefix = ""
    private(set) var turnID: UUID?
    /// What this turn has handed to the voice so far.
    private var voicedText = ""
    private var audibleSince: ContinuousClock.Instant?
    private var quietSince: ContinuousClock.Instant?
    /// What a microphone may hear of this answer.
    var ownVoice: OkosVoice {
        .init(text: voicedText, speakingFor: playbackActive ? audibleSince.map { $0.duration(to: .now) / .seconds(1) } : nil)
    }
    private var input: AsyncStream<SpeechCommand>.Continuation?
    private var senderTask: Task<Void, Never>?
    private var wordTimer: Task<Void, Never>?
    private var firstAudioTimer: Task<Void, Never>?
    private var synthesisEndTimer: Task<Void, Never>?
    private var session: (any SpeechTextSession)?
    private var player: (any SpeechAudioPlaying)?
    private var text = SpeechTextSegmenter()
    private var messageID: String?
    private var completedMessages: Set<String> = []
    private var messageMode = false
    private var inputCharacters = 0
    private var preservingTags: Set<String> = []
    private var firstPhraseSent = false
    private var receivedAudio = false
    private var finalizing = false
    private var synthesisCompleted = false
    private var playbackActive = false
    private var lengthWarningSent = false
    private var diagnosticContext: DiagnosticContext?
    private var playbackGain: Float = 1
    private var firstAudioTimeout: Double?
    /// Set while someone may be talking over the answer. It belongs to the listening, not to one
    /// turn, so speech that begins meanwhile waits too.
    private(set) var isHeld = false
    private var holdLimit: Task<Void, Never>?
    /// Nothing stays held longer than this, so a listener that never answers cannot silence Oko.
    private let longestHold: Double
    /// Buffers beat marks queued before the first PCM chunk constructs `StreamingPCMPlayer`.
    private var pendingBeatMarks: [(beat: Int, estimatedDuration: Double)] = []
    var onBeatStarted: (@MainActor (Int, Double) -> Void)?
    var onBeatDurationUpdated: (@MainActor (Int, Double) -> Void)?
    var onBeatFallback: (@MainActor () -> Void)?
    var isPlaying: Bool { playbackActive }
    var isBusy: Bool { turnID != nil }

    init(
        makeProvider: @escaping @MainActor () -> any SpeechStreamingProvider = {
            PhononSpeechProvider()
        },
        makePlayer: @escaping @MainActor (
            Float,
            @escaping @MainActor (Bool) -> Void,
            @escaping @MainActor (SpeechFailure) -> Void
        ) -> any SpeechAudioPlaying = { gain, onPlaying, onFailure in
            StreamingPCMPlayer(gain: gain, onPlaying: onPlaying, onFailure: onFailure)
        },
        outputRouteMonitor: any AudioOutputRouteMonitoring = CoreAudioOutputRouteMonitor(),
        onPlaying: @escaping @MainActor (Bool) -> Void,
        onWarning: @escaping @MainActor (String?) -> Void,
        onFinished: @escaping @MainActor () -> Void = {},
        firstAudioWait: @escaping @MainActor (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        longestHold: Double = 4,
        diagnostics: DiagnosticStore = .shared
    ) {
        self.diagnostics = diagnostics
        self.makeProvider = makeProvider
        self.makePlayer = makePlayer
        self.outputRouteMonitor = outputRouteMonitor
        self.onPlaying = onPlaying
        self.onWarning = onWarning
        self.onFinished = onFinished
        self.firstAudioWait = firstAudioWait
        self.longestHold = longestHold
    }

    func begin(context: DiagnosticContext? = nil, preload: Bool = false, automaticSubmissionID: UUID? = nil, omittingPrefix: String = "") {
        cancel()
        self.automaticSubmissionID = automaticSubmissionID; failure = nil; omittedPrefix = omittingPrefix
        messageID = nil; completedMessages = []; messageMode = false; inputCharacters = 0; voicedText = ""
        let id = UUID()
        turnID = id
        diagnosticContext = context; diagnosticContext?.playbackID = id
        diagnostic("synthesisStarted", outcome: .started)
        initialOutputRoute = outputRouteMonitor.currentRoute
        outputRouteMonitor.start { [weak self] nextRoute in
            self?.handleOutputRouteChange(to: nextRoute, id: id)
        }
        if let diagnosticContext { diagnostics.span("SpeechFirstAudio", context: diagnosticContext, begin: true) }
        let provider = makeProvider()
        playbackGain = provider.playbackGain
        firstAudioTimeout = provider.firstAudioTimeout
        preservingTags = provider.supportedTextTags
        text = SpeechTextSegmenter(policy: provider.segmentationPolicy, preservingTags: provider.supportedTextTags)
        onWarning(nil)
        let (stream, continuation) = AsyncStream<SpeechCommand>.makeStream()
        input = continuation
        senderTask = Task { [weak self] in
            guard let self else { return }
            do {
                let sink = try await provider.connect(
                    onAudio: { [weak self] data in await self?.acceptAudio(data, id: id) },
                    onFinished: { [weak self] in self?.synthesisFinished(id: id) },
                    onFailure: { [weak self] reason in self?.fail(reason, id: id) }
                )
                guard turnID == id, !Task.isCancelled else {
                    sink.cancel()
                    return
                }
                session = sink
                sink.setDiagnosticContext(diagnosticContext)
                diagnostic("synthesisConnected")
                if preload {
                    try await sink.prepare()
                    guard turnID == id, !Task.isCancelled else { return }
                    diagnostic("speechPreparationCompleted")
                }
                for await command in stream {
                    guard turnID == id, !Task.isCancelled else { break }
                    switch command {
                    case .phrase(let phrase, let flush):
                        if flush { diagnostic("speechFirstPhraseSendStarted") }
                        try await sink.send(phrase, flush: flush)
                    case .beat(let beatIndex, let phrase, let estimatedDuration, let flush):
                        if flush { diagnostic("speechFirstPhraseSendStarted") }
                        self.recordBeatStart(beatIndex, estimatedDuration: estimatedDuration)
                        try await sink.send(phrase, flush: flush)
                    case .messageBoundary:
                        try await sink.flushMessage()
                    case .complete:
                        try await sink.finish()
                        guard self.turnID == id, !Task.isCancelled else { return }
                        if !self.synthesisCompleted { self.watchForSynthesisStall(id: id) }
                        return // receive loop continues until is_final
                    }
                }
            } catch is CancellationError {
                // Expected on key-down, reset and replacement turns.
            } catch {
                fail(error as? SpeechFailure ?? .connection, id: id)
            }
        }
    }

    /// Oko's voice fades to silence and waits there. Its answer keeps arriving, and `resume` goes
    /// on from where the voice is; `cancel` ends it instead.
    func hold() {
        guard !isHeld else { return }
        isHeld = true
        player?.hold()
        holdLimit = Task { [weak self, longestHold] in
            do { try await Task.sleep(for: .seconds(longestHold)) } catch { return }
            self?.resume()
        }
    }

    func resume() {
        guard isHeld else { return }
        isHeld = false
        holdLimit?.cancel()
        holdLimit = nil
        player?.resume()
    }

    func receive(delta: String) {
        guard let id = turnID, !finalizing else { return }
        let hadFormattingFallback = text.usedConservativeFallback
        let before = text.sourceText.count
        let segments = text.append(delta)
        inputCharacters += text.sourceText.count - before
        if !hadFormattingFallback, text.usedConservativeFallback { diagnostic("speechFormattingFallback") }
        emit(segments)
        if !lengthWarningSent,
           inputCharacters >= SpeechTextSegmenter.maximumInputCharacters {
            lengthWarningSent = true
            // Speech has a fixed per-turn budget; never keep buffering unbounded LLM output.
            onWarning("Spoken response is limited in length. The full text remains available.")
        }
        guard text.policy == .adaptive else { return }
        if !segments.isEmpty {
            wordTimer?.cancel()
            wordTimer = nil
        } else if wordTimer == nil {
            wordTimer = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
                guard let self, self.turnID == id, !self.finalizing else { return }
                self.wordTimer = nil
                if let partial = self.text.flushAtWordBoundary() {
                    self.emit([partial])
                }
            }
        }
    }

    /// Message completion flushes only this formatter/phrase planner. The provider
    /// and serialized command stream remain open across tool-work gaps.
    func receive(message: AgentNarrationMessage) {
        guard turnID != nil, !finalizing else { return }
        let key = message.turnID + ":" + message.itemID
        guard !completedMessages.contains(key) else { return }
        if messageID != key {
            if messageMode, let messageID { closeMessage(messageID) }
            messageMode = true; messageID = key
            text = SpeechTextSegmenter(policy: text.policy, preservingTags: preservingTags,
                inputLimit: SpeechTextSegmenter.maximumInputCharacters - inputCharacters)
        }
        receive(delta: message.delta)
        if message.completed { closeMessage(key) }
    }

    private func closeMessage(_ key: String) {
        guard completedMessages.insert(key).inserted else { return }
        wordTimer?.cancel(); wordTimer = nil
        emit(text.complete(finalText: text.sourceText))
        if firstPhraseSent { input?.yield(.messageBoundary) }
    }

    func completeTurn(fallbackFinalText: String) {
        guard messageMode else { complete(finalText: fallbackFinalText); return }
        if let messageID { closeMessage(messageID) }
        if !fallbackFinalText.isEmpty {
            receive(message: .init(turnID: "fallback", itemID: "final", phase: "final_answer",
                delta: fallbackFinalText, completed: true))
        }
        finishInput()
    }

    func complete(finalText: String) {
        guard turnID != nil, !finalizing else { return }
        wordTimer?.cancel()
        wordTimer = nil
        let spokenText: String
        if omittedPrefix.isEmpty { spokenText = finalText }
        else if finalText.hasPrefix(omittedPrefix) { spokenText = String(finalText.dropFirst(omittedPrefix.count)) }
        else { spokenText = text.sourceText } // A revised/multi-message final cannot replay pre-steer speech.
        let hadFormattingFallback = text.usedConservativeFallback
        emit(text.complete(finalText: spokenText))
        if !hadFormattingFallback, text.usedConservativeFallback { diagnostic("speechFormattingFallback") }
        finishInput()
    }

    private func finishInput() {
        guard turnID != nil, !finalizing else { return }
        finalizing = true
        guard firstPhraseSent else {
            cancel() // no speakable text (e.g. decorative emoji or an empty answer)
            return
        }
        input?.yield(.complete)
        input?.finish()
        input = nil
    }

    /// Queues a frozen `say()` beat into the serialized speech stream and marks its
    /// audio boundary on `StreamingPCMPlayer` so `StagePacer` stays frame-synced.
    func enqueueBeat(_ beatIndex: Int, text rawText: String) {
        guard let id = turnID, !finalizing else { return }
        let frozen = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !frozen.isEmpty else { return }
        let isFirst = !firstPhraseSent
        firstPhraseSent = true
        let estimated = StagePacer.estimateReadingDuration(for: frozen)
        if isFirst { diagnostic("speechFirstPhraseReady", bytes: frozen.utf8.count) }
        voicedText += frozen + " "
        input?.yield(.beat(beatIndex, SpeechPhrase(text: frozen, boundary: .sentence), estimatedDuration: estimated, flush: isFirst))
        if isFirst, let timeout = firstAudioTimeout {
            let wait = firstAudioWait
            firstAudioTimer = Task { [weak self] in
                do { try await wait(timeout) }
                catch { return }
                guard let self, self.turnID == id, !self.receivedAudio else { return }
                self.fail(.timedOut, id: id)
            }
        }
    }

    private func recordBeatStart(_ beatIndex: Int, estimatedDuration: Double) {
        if let player {
            player.markBeatStart(beatIndex, estimatedDuration: estimatedDuration)
        } else {
            pendingBeatMarks.append((beat: beatIndex, estimatedDuration: estimatedDuration))
        }
    }

    private func emit(_ phrases: [SpeechTextSegmenter.Phrase]) {
        guard let id = turnID else { return }
        for phrase in phrases {
            let isFirst = !firstPhraseSent
            firstPhraseSent = true
            if isFirst { diagnostic("speechFirstPhraseReady", bytes: phrase.text.utf8.count) }
            voicedText += phrase.text + " "
            // The first sentence forces prompt audio; later phrases use the
            // provider's continuity schedule until final completion.
            input?.yield(.phrase(phrase, flush: isFirst))
            if isFirst, let timeout = firstAudioTimeout {
                let wait = firstAudioWait
                firstAudioTimer = Task { [weak self] in
                    do { try await wait(timeout) }
                    catch { return }
                    guard let self, self.turnID == id, !self.receivedAudio else { return }
                    self.fail(.timedOut, id: id)
                }
            }
        }
    }

    private func acceptAudio(_ pcm: Data, id: UUID) async {
        guard turnID == id else { return }
        if CoreAudioOutputRouteMonitor.shouldPauseForPrivacy(
            from: initialOutputRoute,
            to: outputRouteMonitor.currentRoute
        ) {
            handleOutputRouteChange(to: outputRouteMonitor.currentRoute, id: id)
            return
        }
        if !receivedAudio {
            diagnostic("speechFirstAudio", bytes: pcm.count)
            if let diagnosticContext { diagnostics.span("SpeechFirstAudio", context: diagnosticContext, begin: false) }
        }
        receivedAudio = true
        firstAudioTimer?.cancel()
        firstAudioTimer = nil
        if player == nil {
            // Create the audio engine only after the worker delivers PCM.
            player = makePlayer(
                playbackGain,
                { [weak self] active in
                    guard let self, self.turnID == id else { return }
                    self.setAudible(active)
                    self.diagnostic(active ? "playbackStarted" : "playbackDrained")
                    if !active && self.synthesisCompleted { self.endTurn(completed: true) }
                    self.onPlaying(active)
                },
                { [weak self] reason in self?.fail(reason, id: id) }
            )
            if isHeld { player?.hold() }
            player?.setDiagnosticContext(diagnosticContext)
            player?.observeBeats(
                onStarted: { [weak self] beat, duration in
                    guard let self, self.turnID == id else { return }
                    self.onBeatStarted?(beat, duration)
                },
                onDurationUpdated: { [weak self] beat, duration in
                    guard let self, self.turnID == id else { return }
                    self.onBeatDurationUpdated?(beat, duration)
                }
            )
            for marker in pendingBeatMarks {
                player?.markBeatStart(marker.beat, estimatedDuration: marker.estimatedDuration)
            }
            pendingBeatMarks.removeAll()
        }
        do {
            try await player?.appendPCM(pcm)
            // Long answers can exceed 75 seconds of continuous synthesis.
            // Time out on silence/stalls, not total synthesis duration.
            if turnID == id, finalizing, !synthesisCompleted {
                watchForSynthesisStall(id: id)
            }
        }
        catch is CancellationError { /* The old session was interrupted. */ }
        catch { fail(error as? SpeechFailure ?? .playback, id: id) }
    }

    private func watchForSynthesisStall(id: UUID) {
        synthesisEndTimer?.cancel()
        synthesisEndTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(75)) }
            catch { return }
            guard let self, self.turnID == id, !self.synthesisCompleted else { return }
            self.fail(.timedOut, id: id)
        }
    }

    private func synthesisFinished(id: UUID) {
        guard turnID == id else { return }
        synthesisEndTimer?.cancel()
        synthesisEndTimer = nil
        guard finalizing, receivedAudio else {
            fail(.invalidAudio, id: id)
            return
        }
        synthesisCompleted = true
        diagnostic("synthesisCompleted", outcome: .completed)
        do { try player?.finish() }
        catch { fail(error as? SpeechFailure ?? .playback, id: id) }
    }

    private func fail(_ failure: SpeechFailure, id: UUID) {
        guard turnID == id else { return }
        if failure == .playback,
           CoreAudioOutputRouteMonitor.shouldPauseForPrivacy(
               from: initialOutputRoute,
               to: outputRouteMonitor.currentRoute
           ) {
            handleOutputRouteChange(to: outputRouteMonitor.currentRoute, id: id)
            return
        }
        diagnostic("speechFailed", outcome: .failed)
        let code: Int
        switch failure {
        case .connection: code = 2
        case .invalidAudio: code = 3
        case .playback: code = 4
        case .timedOut: code = 5
        case .backlog: code = 6
        case .localNotConfigured: code = 7
        case .localSynthesis: code = 8
        }
        if let diagnosticContext {
            diagnostics.emit("speechFailureClassified", subsystem: .speech, context: diagnosticContext,
                                        details: .init(outcome: .failed, code: code))
        }
        cancel()
        self.failure = failure
        onBeatFallback?()
        onWarning(failure.userMessage)
    }

    /// Stop playback synchronously before retiring the worker.
    func cancel() { endTurn(completed: false) }

    private func endTurn(completed: Bool) {
        let wasBusy = turnID != nil
        if let diagnosticContext { diagnostics.span("SpeechFirstAudio", context: diagnosticContext, begin: false) }
        turnID = nil
        outputRouteMonitor.stop()
        initialOutputRoute = nil
        input?.finish()
        input = nil
        wordTimer?.cancel()
        wordTimer = nil
        firstAudioTimer?.cancel()
        firstAudioTimer = nil
        synthesisEndTimer?.cancel()
        synthesisEndTimer = nil
        senderTask?.cancel()
        senderTask = nil
        if completed { session?.playbackFinished() } else { session?.cancel() }
        session = nil
        player?.stop()
        player = nil
        pendingBeatMarks.removeAll()
        if playbackActive {
            setAudible(false)
            onPlaying(false)
        }
        firstPhraseSent = false
        receivedAudio = false
        finalizing = false
        synthesisCompleted = false
        lengthWarningSent = false
        if wasBusy { diagnostic(completed ? "speechPlaybackCompleted" : "speechCancelled",
                                outcome: completed ? .completed : .cancelled) }
        diagnosticContext = nil
        if wasBusy { onFinished() }
    }

    /// Phrases follow each other with short gaps; those do not begin a new stretch of speaking.
    private func setAudible(_ active: Bool) {
        playbackActive = active
        if active {
            if audibleSince == nil || (quietSince?.duration(to: .now) ?? .zero) > .seconds(1) { audibleSince = .now }
            quietSince = nil
        } else {
            quietSince = .now
        }
    }

    private func handleOutputRouteChange(to nextRoute: AudioOutputRouteKind?, id: UUID) {
        guard turnID == id else { return }
        if CoreAudioOutputRouteMonitor.shouldPauseForPrivacy(from: initialOutputRoute, to: nextRoute) {
            diagnostic("speechPausedForOutputDisconnect")
            cancel()
            onBeatFallback?()
            onWarning("Audio paused — headphones disconnected.")
            return
        }
        initialOutputRoute = nextRoute
    }
    private func diagnostic(_ name: String, outcome: DiagnosticOutcome? = nil, bytes: Int? = nil) {
        guard let context = diagnosticContext else { return }
        diagnostics.emit(name, subsystem: .speech, context: context,
                                    details: .init(outcome: outcome, byteCount: bytes, running: playbackActive))
    }
}
