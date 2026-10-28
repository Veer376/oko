import AVFoundation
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

/// A dedicated playback engine: microphone tap ownership remains with the
/// capture subsystem. Completion callbacks only hop to MainActor and never
/// stop/modify AVAudioPlayerNode on CoreAudio's callback thread.
@MainActor
final class StreamingPCMPlayer: SpeechAudioPlaying {
    static let sampleRate = 24_000.0
    private static let maxQueuedFrames = 24_000 * 24 // bounded ~24 s backlog
    private static let packetFrames = 2_400 // 100 ms; input chunks can be smaller

    private let engine = AVAudioEngine()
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
    private var pendingPCM = Data()
    private var queuedFrames = 0
    private var played = false
    private var finishedInput = false
    private var stopped = false
    private var generation = 0
    private var diagnosticContext: DiagnosticContext?
    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }

    init(
        onPlaying: @escaping @MainActor (Bool) -> Void,
        onFailure: @escaping @MainActor (SpeechFailure) -> Void,
        onNativePlayback: @escaping @MainActor (UUID, Bool) -> Void = { _, _ in }
    ) {
        self.onPlaying = onPlaying
        self.onFailure = onFailure
        self.onNativePlayback = onNativePlayback
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        configurationToken = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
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
            diagnostic("playbackBackpressure")
            guard !stopped else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard !stopped, !Task.isCancelled else { throw CancellationError() }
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
        queuedFrames += frames
        diagnostic("playbackBuffered")
        let current = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == current, !self.stopped else { return }
                self.queuedFrames = max(0, self.queuedFrames - frames)
                self.diagnostic("playbackBufferDrained")
                if self.queuedFrames == 0 {
                    if self.finishedInput { self.stop() }
                    else if self.played {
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
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        generation += 1 // invalidates callbacks already queued on MainActor
        pendingPCM.removeAll()
        queuedFrames = 0
        player.stop() // unschedules all old audio before next recording starts
        engine.stop()
        diagnostic("playbackStopped")
        if played {
            played = false
            onNativePlayback(playbackID, false)
            onPlaying(false)
        }
    }

    deinit {
        if let configurationToken { NotificationCenter.default.removeObserver(configurationToken) }
    }
    private func diagnostic(_ event: String) {
        if let diagnosticContext {
            DiagnosticStore.shared.emit(event, subsystem: .playback, context: diagnosticContext,
                                        details: .init(frameCount: queuedFrames, running: engine.isRunning))
        }
    }
}
