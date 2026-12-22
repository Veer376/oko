// File: StreamingPCMPlayer.swift
// Streams 24 kHz mono PCM16 speech buffers through a dedicated `AVAudioEngine` with peak limiting,
// tracking monotonic scheduled/played sample frames to fire beat-boundary callbacks for stage sync.

import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Coarse classification of macOS default audio output routes for privacy-aware
/// disconnect handling (e.g., pausing speech when Bluetooth earbuds power off
/// instead of unexpectedly speaking through built-in MacBook speakers).
enum AudioOutputRouteKind: Equatable, Sendable {
    case privateAudio
    case builtInSpeaker
    case externalOther
}

@MainActor
protocol AudioOutputRouteMonitoring: AnyObject {
    var currentRoute: AudioOutputRouteKind? { get }
    func start(onChange: @escaping @MainActor (AudioOutputRouteKind?) -> Void)
    func stop()
}

@MainActor
final class CoreAudioOutputRouteMonitor: AudioOutputRouteMonitoring {
    private static let builtInHeadphonesSource: UInt32 = 0x6864706E // 'hdpn'
    private static let builtInSpeakersSource: UInt32 = 0x6973706B // 'ispk'

    /// Thread-safe bridge for CoreAudio's `@convention(c)` listener callback. Passing a
    /// fixed C function pointer plus this object's exact pointer to both
    /// `AudioObjectAddPropertyListener` and `AudioObjectRemovePropertyListener` avoids
    /// Swift's closure-to-block re-boxing pitfall where removal silently fails.
    private final class ListenerContext: @unchecked Sendable {
        private let lock = NSLock()
        private var onNotify: (@MainActor () -> Void)?

        init(onNotify: @escaping @MainActor () -> Void) {
            self.onNotify = onNotify
        }

        func invalidate() {
            lock.withLock { onNotify = nil }
        }

        func notify() {
            let handler = lock.withLock { onNotify }
            guard let handler else { return }
            Task { @MainActor in handler() }
        }
    }

    private nonisolated static let propertyListenerProc: AudioObjectPropertyListenerProc = { _, _, _, clientData in
        guard let clientData else { return noErr }
        let context = Unmanaged<ListenerContext>.fromOpaque(clientData).takeUnretainedValue()
        context.notify()
        return noErr
    }

    private var onChange: (@MainActor (AudioOutputRouteKind?) -> Void)?
    // Written on MainActor, torn down in stop() / nonisolated deinit after listeners are removed.
    nonisolated(unsafe) private var listenerContext: ListenerContext?
    nonisolated(unsafe) private var listenerClientData: UnsafeMutableRawPointer?
    nonisolated(unsafe) private var observedBuiltInDeviceID: AudioDeviceID?

    var currentRoute: AudioOutputRouteKind? {
        Self.resolveCurrentOutputRoute()
    }

    static func shouldPauseForPrivacy(
        from previous: AudioOutputRouteKind?,
        to current: AudioOutputRouteKind?
    ) -> Bool {
        previous == .privateAudio && current == .builtInSpeaker
    }

    static func resolveCurrentOutputRoute() -> AudioOutputRouteKind? {
        guard let device = AudioDeviceDiagnostic.defaultDevice(input: false) else { return nil }
        switch device.transport {
        case .bluetooth:
            return .privateAudio
        case .builtIn:
            if isBuiltInHeadphoneJack(deviceID: device.id) {
                return .privateAudio
            }
            return .builtInSpeaker
        default:
            return .externalOther
        }
    }

    private static func isBuiltInHeadphoneJack(deviceID: AudioDeviceID) -> Bool {
        var dataSourceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var source: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(deviceID, &dataSourceAddress, 0, nil, &size, &source) == noErr {
            if source == builtInHeadphonesSource { return true }
            if source == builtInSpeakersSource { return false }
        }
        // On Apple Silicon Macs, wired External Headphones can appear as a dedicated
        // `.builtIn` CoreAudio device that omits `kAudioDevicePropertyDataSource` and
        // exposes `kAudioDevicePropertyJackIsConnected` instead.
        var jackAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyJackIsConnected,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var connected: UInt32 = 0
        var jackSize = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(deviceID, &jackAddress, 0, nil, &jackSize, &connected) == noErr {
            return connected != 0
        }
        return false
    }

    func start(onChange: @escaping @MainActor (AudioOutputRouteKind?) -> Void) {
        stop()
        self.onChange = onChange
        let context = ListenerContext { [weak self] in
            self?.handleCoreAudioChange()
        }
        let clientData = Unmanaged.passUnretained(context).toOpaque()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            Self.propertyListenerProc,
            clientData
        )
        if status == noErr {
            listenerContext = context
            listenerClientData = clientData
            syncBuiltInDataSourceListener()
        } else {
            context.invalidate()
            self.onChange = nil
        }
    }

    func stop() {
        onChange = nil
        removeListeners()
    }

    private func handleCoreAudioChange() {
        guard let onChange else { return }
        syncBuiltInDataSourceListener()
        onChange(Self.resolveCurrentOutputRoute())
    }

    /// Watches `kAudioDevicePropertyDataSource` on the active `.builtIn` default output
    /// device so unplugging wired 3.5 mm headphones (which switches `'hdpn'` -> `'ispk'`
    /// without changing `kAudioHardwarePropertyDefaultOutputDevice`) triggers privacy pause.
    private func syncBuiltInDataSourceListener() {
        guard let clientData = listenerClientData else { return }
        let activeBuiltInID: AudioDeviceID? = {
            guard let device = AudioDeviceDiagnostic.defaultDevice(input: false),
                  device.transport == .builtIn else { return nil }
            return device.id
        }()
        if observedBuiltInDeviceID == activeBuiltInID { return }
        if let previousID = observedBuiltInDeviceID {
            var dataSourceAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListener(
                previousID, &dataSourceAddress, Self.propertyListenerProc, clientData
            )
            observedBuiltInDeviceID = nil
        }
        if let nextID = activeBuiltInID {
            var dataSourceAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectAddPropertyListener(
                nextID, &dataSourceAddress, Self.propertyListenerProc, clientData
            ) == noErr {
                observedBuiltInDeviceID = nextID
            }
        }
    }

    nonisolated private func removeListeners() {
        guard let clientData = listenerClientData else { return }
        listenerContext?.invalidate()
        if let builtInID = observedBuiltInDeviceID {
            var dataSourceAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListener(
                builtInID, &dataSourceAddress, Self.propertyListenerProc, clientData
            )
            observedBuiltInDeviceID = nil
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            Self.propertyListenerProc,
            clientData
        )
        listenerClientData = nil
        listenerContext = nil
    }

    deinit {
        removeListeners()
    }
}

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
/// owns gain and limiting: PCM is never separately multiplied a second time. The fade comes
/// last and is apart from the gain, so it always returns to the same level.
///
///   gain up to 1    player (volume) ──────────────────────► fade ─► mixer
///   gain above 1    player ─► limiter (gain, then limit) ─► fade ─► mixer
@MainActor
struct SpeechPlaybackProcessing {
    let limiter: AVAudioUnitEffect?
    let fade: SpeechFade
    let drainFrames: Int

    init(engine: AVAudioEngine, player: AVAudioPlayerNode, format: AVAudioFormat, gain: Float) throws {
        guard gain.isFinite, gain > 0, gain <= 100 else { throw SpeechFailure.playback }
        let fading = SpeechFade.makeNode()
        guard let fade = fading.auAudioUnit as? SpeechFade else { throw SpeechFailure.playback }
        self.fade = fade
        engine.attach(fading)
        engine.connect(fading, to: engine.mainMixerNode, format: format)
        if gain <= 1 {
            limiter = nil
            drainFrames = 0
            player.volume = gain
            engine.connect(player, to: fading, format: format)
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
        engine.connect(unit, to: fading, format: format)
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
    private var held = false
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
        if !played, !held { beginPlaying() }
    }

    private func beginPlaying() {
        played = true
        onNativePlayback(playbackID, true)
        player.play()
        onPlaying(true)
        checkBeatTriggers()
    }

    /// Speaks on while its voice falls silent, then keeps its place; audio that arrives meanwhile
    /// waits in the queue. Speech that has not begun yet does not begin.
    func hold() {
        guard !stopped, !held else { return }
        held = true
        if player.isPlaying { processing?.fade.lower() }
    }

    /// Its voice comes back and goes on with the next sample, or starts what was queued meanwhile.
    func resume() {
        guard !stopped, held else { return }
        held = false
        processing?.fade.raise()
        if !played, queuedFrames > 0 { beginPlaying() }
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
