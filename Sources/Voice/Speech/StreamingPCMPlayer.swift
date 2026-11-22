// File: StreamingPCMPlayer.swift
// Streams 24 kHz mono PCM16 speech buffers through a dedicated `AVAudioEngine` with peak limiting,
// tracking monotonic scheduled/played sample frames to fire beat-boundary callbacks for stage sync.

import AVFoundation
import AudioToolbox
import Foundation

enum PCM16LittleEndian {
    static func writeFloats(_ data: Data, into floats: UnsafeMutablePointer<Float>) throws {
        guard data.count.isMultiple(of: 2) else { throw SpeechFailure.invalidAudio }
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: UInt8.self)
            for index in 0..<(data.count / 2) {
                let bits = UInt16(samples[index * 2])
                    | (UInt16(samples[index * 2 + 1]) << 8)
                floats[index] = Float(Int16(bitPattern: bits)) / 32_768
            }
        }
    }
}

/// Shared graph setup for native playback and offline verification. The Audio Unit
/// owns gain and limiting: PCM is never separately multiplied a second time.
@MainActor
struct SpeechPlaybackProcessing {
    let limiter: AVAudioUnitEffect?
    let drainFrames: Int

    init(engine: AVAudioEngine, player: AVAudioPlayerNode, format: AVAudioFormat, gain: Float) throws {
        guard gain.isFinite, gain > 0, gain <= 100 else { throw SpeechFailure.playback }
        if gain <= 1 {
            limiter = nil
            drainFrames = 0
            player.volume = gain
            engine.connect(player, to: engine.mainMixerNode, format: format)
            return
        }
        let unit = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        for (parameter, value): (AudioUnitParameterID, Float) in [
            (kLimiterParam_PreGain, 20 * log10(gain)),
            (kLimiterParam_AttackTime, 0.012),
            (kLimiterParam_DecayTime, 0.024)
        ] {
            guard AudioUnitSetParameter(unit.audioUnit, parameter, kAudioUnitScope_Global, 0, value, 0) == noErr else {
                throw SpeechFailure.playback
            }
        }
        engine.attach(unit)
        engine.connect(player, to: unit, format: format)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        limiter = unit
        // Feed silence through the unit at natural completion so its lookahead
        // cannot swallow the final syllable. This is not added on interruption.
        let tail = max(0.012 + 0.024, unit.auAudioUnit.latency + unit.auAudioUnit.tailTime)
        guard tail.isFinite, tail <= 1 else { throw SpeechFailure.playback }
        drainFrames = Int(ceil(tail * format.sampleRate))
    }
}

/// A dedicated playback engine: microphone tap ownership remains with the
/// capture subsystem. Completion callbacks only hop to MainActor and never
/// stop/modify AVAudioPlayerNode on CoreAudio's callback thread.
@MainActor
final class StreamingPCMPlayer: SpeechAudioPlaying {
    static let sampleRate = 24_000.0
    private static let maxQueuedFrames = 24_000 * 24 // bounded ~24 s backlog
    private static let packetFrames = 2_400 // 100 ms; input chunks can be smaller

    private let engine: AVAudioEngine
    private var processing: SpeechPlaybackProcessing?
    private var hasScheduledAudio = false
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
        channels: 1, interleaved: false
    )!
    private let onPlaying: @MainActor (Bool) -> Void
    private let onFailure: @MainActor (SpeechFailure) -> Void
    private let onNativePlayback: @MainActor (UUID, Bool) -> Void
    private let playbackID = UUID()
    // Written on MainActor, consumed once by nonisolated deinit; no other
    // thread accesses the observer token.
    nonisolated(unsafe) private var configurationToken: NSObjectProtocol?
    /// Maps each `say()` beat to its starting 24 kHz sample frame and accumulated PCM length.
    private struct BeatMarker {
        let beat: Int
        let startFrame: Int
        let estimatedDuration: Double
        var started = false
        var frames = 0
    }
    private var pendingPCM = Data()
    private var queuedFrames = 0
    private var scheduledFramesTotal = 0
    private var playedFramesTotal = 0
    private var beatMarkers: [BeatMarker] = []
    private var activeBeatMarkerIndex: Int?
    private var onBeatStarted: (@MainActor (Int, Double) -> Void)?
    private var onBeatDurationUpdated: (@MainActor (Int, Double) -> Void)?
    private var played = false
    private var finishedInput = false
    private var stopped = false
    private var generation = 0
    private var diagnosticContext: DiagnosticContext?
    /// Totals for this playback, recorded once with `playbackStopped`.
    private(set) var stats = PlaybackDiagnostic()
    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }

    func observeBeats(
        onStarted: @escaping @MainActor (Int, Double) -> Void,
        onDurationUpdated: @escaping @MainActor (Int, Double) -> Void
    ) {
        self.onBeatStarted = onStarted
        self.onBeatDurationUpdated = onDurationUpdated
    }

    func markBeatStart(_ beatIndex: Int, estimatedDuration: Double) {
        guard !stopped else { return }
        let startFrame: Int
        if let previous = beatMarkers.last, scheduledFramesTotal <= previous.startFrame {
            // If multiple beats queue before TTS delivers PCM for the prior beat, space them
            // by the prior beat's estimated frame span so beats never collide at frame 0.
            let priorSpan = max(Self.packetFrames, Int((previous.estimatedDuration * Self.sampleRate).rounded()))
            startFrame = previous.startFrame + priorSpan
        } else {
            startFrame = scheduledFramesTotal
        }
        beatMarkers.append(BeatMarker(beat: beatIndex, startFrame: startFrame, estimatedDuration: estimatedDuration))
        activeBeatMarkerIndex = beatMarkers.count - 1
        if played { checkBeatTriggers() }
    }

    init(
        gain: Float = 1,
        engine: AVAudioEngine = AVAudioEngine(),
        onPlaying: @escaping @MainActor (Bool) -> Void,
        onFailure: @escaping @MainActor (SpeechFailure) -> Void,
        onNativePlayback: @escaping @MainActor (UUID, Bool) -> Void = { _, _ in }
    ) {
        self.engine = engine
        self.onPlaying = onPlaying
        self.onFailure = onFailure
        self.onNativePlayback = onNativePlayback
        engine.attach(player)
        do {
            processing = try SpeechPlaybackProcessing(engine: engine, player: player, format: format, gain: gain)
        } catch {
            // Player factories are nonthrowing; surface setup failure on first PCM.
            processing = nil
        }
        configurationToken = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped,
                      !self.engine.isInManualRenderingMode || self.engine.manualRenderingMode != .offline else { return }
                self.onFailure(.playback)
            }
        }
    }

    func appendPCM(_ bytes: Data) async throws {
        guard !stopped, !finishedInput else { return }
        guard !bytes.isEmpty else { return }
        let bufferedFrames = (pendingPCM.count + bytes.count) / 2
        guard bufferedFrames <= Self.maxQueuedFrames else { throw SpeechFailure.backlog }
        // Apply backpressure to the WebSocket receive loop rather than dropping
        // sentences when synthesis outruns real-time audio playback.
        while queuedFrames + bufferedFrames > Self.maxQueuedFrames {
            stats.backpressureWaits += 1
            guard !stopped else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard !stopped, !Task.isCancelled else { throw CancellationError() }
        guard processing != nil else { throw SpeechFailure.playback }
        pendingPCM.append(bytes)
        while pendingPCM.count >= Self.packetFrames * 2 {
            let size = Self.packetFrames * 2
            try schedule(Data(pendingPCM.prefix(size)))
            pendingPCM.removeFirst(size)
        }
        // A progress utterance can end before the turn ends. Do not hold its
        // final <100 ms of audio until another message arrives. Preserve only an
        // incomplete PCM16 sample when transport packets split a byte pair.
        let tailBytes = pendingPCM.count - pendingPCM.count % 2
        if tailBytes > 0 {
            try schedule(Data(pendingPCM.prefix(tailBytes)))
            pendingPCM.removeFirst(tailBytes)
        }
    }

    func finish() throws {
        guard !stopped, !finishedInput else { return }
        finishedInput = true
        if !pendingPCM.isEmpty {
            guard pendingPCM.count.isMultiple(of: 2) else { throw SpeechFailure.invalidAudio }
            try schedule(pendingPCM)
            pendingPCM.removeAll()
        }
        if hasScheduledAudio, let frames = processing?.drainFrames, frames > 0 {
            try schedule(Data(repeating: 0, count: frames * 2))
        }
        if queuedFrames == 0 { stop() }
    }

    private func schedule(_ bytes: Data) throws {
        let frames = bytes.count / 2
        guard frames > 0, let buffer = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)
        ), let floats = buffer.floatChannelData?[0] else {
            throw SpeechFailure.invalidAudio
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        try PCM16LittleEndian.writeFloats(bytes, into: floats)
        do {
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            throw SpeechFailure.playback
        }
        hasScheduledAudio = true
        queuedFrames += frames
        scheduledFramesTotal += frames
        if let markerIdx = activeBeatMarkerIndex, markerIdx < beatMarkers.count {
            beatMarkers[markerIdx].frames += frames
            let seconds = Double(beatMarkers[markerIdx].frames) / Self.sampleRate
            onBeatDurationUpdated?(beatMarkers[markerIdx].beat, seconds)
        }
        stats.buffers += 1; stats.frames += frames
        stats.peakQueuedFrames = max(stats.peakQueuedFrames, queuedFrames)
        observeQueue("playbackBuffered")
        let current = generation
        // An offline engine has no device playback clock. Native completion
        // still waits for dataPlayedBack, including downstream output latency.
        let completion: AVAudioPlayerNodeCompletionCallbackType =
            engine.isInManualRenderingMode && engine.manualRenderingMode == .offline ? .dataRendered : .dataPlayedBack
        player.scheduleBuffer(buffer, completionCallbackType: completion) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == current, !self.stopped else { return }
                self.queuedFrames = max(0, self.queuedFrames - frames)
                self.playedFramesTotal += frames
                self.checkBeatTriggers()
                self.observeQueue("playbackBufferDrained")
                if self.queuedFrames == 0 {
                    if self.finishedInput { self.stop() }
                    else if self.played {
                        self.stats.gaps += 1
                        self.played = false
                        self.onNativePlayback(self.playbackID, false)
                        self.onPlaying(false)
                    }
                }
            }
        }
        if !played {
            played = true
            onNativePlayback(playbackID, true)
            player.play()
            onPlaying(true)
            checkBeatTriggers()
        }
    }

    private func checkBeatTriggers() {
        for idx in beatMarkers.indices where !beatMarkers[idx].started {
            if playedFramesTotal >= beatMarkers[idx].startFrame {
                beatMarkers[idx].started = true
                onBeatStarted?(beatMarkers[idx].beat, beatMarkers[idx].estimatedDuration)
            }
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        generation += 1 // invalidates callbacks already queued on MainActor
        pendingPCM.removeAll()
        queuedFrames = 0
        scheduledFramesTotal = 0
        playedFramesTotal = 0
        beatMarkers.removeAll()
        activeBeatMarkerIndex = nil
        player.stop() // unschedules all old audio before next recording starts
        engine.stop()
        if let diagnosticContext {
            DiagnosticStore.shared.emit("playbackStopped", subsystem: .playback, context: diagnosticContext,
                                        details: .init(frameCount: 0, running: engine.isRunning, playback: stats))
        }
        if played {
            played = false
            onNativePlayback(playbackID, false)
            onPlaying(false)
        }
    }

    deinit {
        if let configurationToken { NotificationCenter.default.removeObserver(configurationToken) }
    }
    /// Keeps the live status current without a record per 100 ms buffer.
    /// `playbackStopped` carries the totals.
    private func observeQueue(_ event: String) {
        if let diagnosticContext {
            DiagnosticStore.shared.observe(event, subsystem: .playback, context: diagnosticContext,
                                           details: .init(frameCount: queuedFrames, running: engine.isRunning))
        }
    }
}
