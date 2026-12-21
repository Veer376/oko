import AppKit
import AVFoundation
import Foundation

/// AVAudioPCMBuffer is uniquely copied before crossing from the real-time tap
/// into the conversion worker; the worker never mutates a buffer owned by CoreAudio.
private struct AudioPacket: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

/// A CoreAudio tap is called by AVFAudio on its realtime queue, not MainActor.
/// The factory must remain nonisolated and the callback explicitly @Sendable:
/// otherwise Swift 6 inherits @MainActor from MicrophoneCapture.start and
/// traps at runtime in _dispatch_assert_queue_fail on the first audio callback.
enum AudioTapBridge {
    @available(macOS 27.0, *)
    nonisolated static func makeReadOnly(worker: AudioSampleWorker)
        -> @Sendable (AVReadOnlyAudioPCMBuffer, AVAudioTime) -> Void {
        { @Sendable buffer, _ in
            worker.enqueue(AVAudioPCMBuffer(copying: buffer))
        }
    }

    nonisolated static func make(worker: AudioSampleWorker) -> AVAudioNodeTapBlock {
        { @Sendable buffer, _ in
            // CoreAudio owns this input buffer; copy before passing to a worker.
            guard let copy = AVAudioPCMBuffer(
                pcmFormat: buffer.format, frameCapacity: buffer.frameLength
            ) else { return }
            copy.frameLength = buffer.frameLength
            let source = UnsafeMutableAudioBufferListPointer(
                UnsafeMutablePointer(mutating: buffer.audioBufferList)
            )
            let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for i in 0..<min(source.count, destination.count) {
                guard let src = source[i].mData, let dst = destination[i].mData else { continue }
                memcpy(dst, src, Int(min(source[i].mDataByteSize, destination[i].mDataByteSize)))
            }
            worker.enqueue(copy)
        }
    }
}

/// Bounded, noise-floor-gated soft automatic gain normalizer for 16 kHz mono speech.
/// Lifts quiet Bluetooth HFP or distant microphone capture into an optimal STT range
/// without amplifying room silence or hard-clipping sudden loud syllables.
struct AudioInputGainNormalizer: Sendable {
    static let noiseFloorRMS: Float = 0.0025 // ~ -52 dBFS; silence stays untouched
    static let targetRMS: Float = 0.12       // ~ -18.4 dBFS; healthy STT speech level
    static let maxGain: Float = 8.0          // +18 dB ceiling
    private static let attackAlpha: Float = 0.35
    private static let releaseAlpha: Float = 0.12
    private static let idleReleaseAlpha: Float = 0.08
    private static let knee: Float = 0.85

    private(set) var currentGain: Float = 1.0

    /// Moves the gain toward what a chunk this loud asks for.
    mutating func follow(_ rawRMS: Float) {
        if rawRMS < Self.noiseFloorRMS {
            // Relax gain gently back toward unity during silence so background hiss is not amplified.
            currentGain += (1.0 - currentGain) * Self.idleReleaseAlpha
        } else {
            let desired = min(Self.maxGain, max(1.0, Self.targetRMS / rawRMS))
            let alpha = desired < currentGain ? Self.attackAlpha : Self.releaseAlpha
            currentGain += (desired - currentGain) * alpha
        }
    }

    /// Normalizes `samples` in place and returns the post-normalization RMS.
    /// `rawRMS` must be computed before normalization so digital silence never triggers boost.
    mutating func process(_ samples: UnsafeMutableBufferPointer<Float>, rawRMS: Float) -> Float {
        guard !samples.isEmpty else { return 0 }
        follow(rawRMS)
        guard currentGain > 1.001 else { return rawRMS }
        var sumSquares = 0.0
        for i in 0..<samples.count {
            let boosted = samples[i] * currentGain
            let limited = Self.softLimit(boosted)
            samples[i] = limited
            sumSquares += Double(limited) * Double(limited)
        }
        return Float(sqrt(sumSquares / Double(samples.count)))
    }

    private static func softLimit(_ sample: Float) -> Float {
        let magnitude = abs(sample)
        guard magnitude > knee else { return sample }
        let excess = magnitude - knee
        let compressed = knee + (1.0 - knee) * tanh(excess / (1.0 - knee))
        return sample >= 0 ? compressed : -compressed
    }
}

/// All mutable DSP/audio sample state is confined to one serial queue.
/// The hardware audio callback performs only a small buffer copy and enqueue.
final class AudioSampleWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "oko.microphone.samples", qos: .userInitiated)
    private let pendingLock = NSLock()
    private var pending = 0
    private var samples = [Float]()
    private var normalizer = AudioInputGainNormalizer()
    /// Loudness before the boost, since the last streamed chunk.
    private var meter = PCMLevels()
    private var levels = [Float]()
    private var converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let onEvent: @MainActor @Sendable (MicrophoneEvent, Int) -> Void
    private var generation = 0
    private var lastHealthFrames = 0
    private var lastStreamFrames = 0
    private var lastSignal = false
    private var failed = false
    private let diagnosticStore: DiagnosticStore?
    private let diagnosticContext: DiagnosticContext?

    init?(format: AVAudioFormat, diagnostics: DiagnosticStore? = nil, context: DiagnosticContext? = nil,
          onEvent: @escaping @MainActor @Sendable (MicrophoneEvent, Int) -> Void) {
        self.diagnosticStore = diagnostics; self.diagnosticContext = context
        guard let mono = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(WAVEncoding.rate),
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: format, to: mono) else { return nil }
        self.converter = converter
        converter.primeMethod = .none
        self.outputFormat = mono
        self.onEvent = onEvent
        samples.reserveCapacity(WAVEncoding.rate * 10)
    }

    /// Serialized behind already-queued tap buffers, so prior samples are
    /// retained and a new input format never reaches the old converter.
    func reconfigure(format: AVAudioFormat) async -> Int? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let replacement = AVAudioConverter(from: format, to: self.outputFormat) else {
                    continuation.resume(returning: nil)
                    return
                }
                replacement.primeMethod = .none
                // Close the old converter's resampling tail before replacing it.
                // Already-collected PCM stays in the same logical recording.
                if !self.failed { self.drainConverterTail() }
                self.generation += 1
                self.converter = replacement
                self.normalizer = AudioInputGainNormalizer()
                self.failed = false
                continuation.resume(returning: self.generation)
            }
        }
    }

    func enqueue(_ buffer: AVAudioPCMBuffer) {
        let canQueue = pendingLock.withLock { () -> Bool in
            guard pending < 16 else { return false }
            pending += 1
            return true
        }
        guard canQueue else {
            queue.async { self.fail(.overloaded) }
            return
        }
        let packet = AudioPacket(buffer: buffer)
        queue.async {
            defer { self.pendingLock.withLock { self.pending -= 1 } }
            self.process(packet.buffer)
        }
    }

    func clip(lastSeconds: Double?) async -> AudioClip? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard !self.failed, !self.samples.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                let frames = lastSeconds.map { max(1, Int($0 * Double(WAVEncoding.rate))) }
                    ?? self.samples.count
                let slice = self.samples.suffix(frames)
                continuation.resume(returning: WAVEncoding.encode(slice))
            }
        }
    }

    /// Drain the converter only after the input tap has stopped. Its delayed
    /// samples also count as recorded audio when deciding whether a gap occurred.
    func capturedFrameCount(includingConverterTail: Bool = false) async -> Int {
        await withCheckedContinuation { continuation in
            queue.async {
                if includingConverterTail, !self.failed { self.drainConverterTail() }
                continuation.resume(returning: self.samples.count)
            }
        }
    }

    /// The sample-rate converter buffers a short tail (~60 ms on some devices).
    /// Closing its input stream is essential: a snapshot must not be confused
    /// with the *final* capture, which must include the delayed tail samples.
    func finishClip() async -> AudioClip? {
        await withCheckedContinuation { continuation in
            queue.async {
                defer { if let context = self.diagnosticContext { self.diagnosticStore?.finishAudio(context: context, cancelled: self.failed) } }
                if !self.failed { self.drainConverterTail() }
                // Converter-tail failure must not discard earlier valid PCM.
                guard !self.samples.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: WAVEncoding.encode(self.samples[...]))
            }
        }
    }

    /// Call only on the worker's serial queue. It retains valid PCM even if
    /// the old converter cannot flush its last few samples.
    private func drainConverterTail() {
        for _ in 0..<16 {
            guard let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat, frameCapacity: 8_192
            ) else { break }
            var error: NSError?
            let result = converter.convert(to: output, error: &error) { _, status in
                status.pointee = .endOfStream
                return nil
            }
            guard error == nil, result != .error else {
                fail(.converterFailed)
                break
            }
            let frames = Int(output.frameLength)
            if frames > 0, let channel = output.floatChannelData?[0] {
                let offset = samples.count
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: frames))
                captureDiagnosticAudio(samples[offset...], offset: offset)
            }
            if frames == 0 || result != .haveData { break }
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard !failed else { return }
        let estimate = Int(ceil(Double(buffer.frameLength) * outputFormat.sampleRate / buffer.format.sampleRate)) + 128
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(estimate)) else {
            fail(.overloaded)
            return
        }
        var providedInput = false
        var error: NSError?
        let result = converter.convert(to: converted, error: &error) { _, status in
            if !providedInput {
                providedInput = true
                status.pointee = .haveData
                return buffer
            }
            status.pointee = .noDataNow
            return nil
        }
        guard error == nil, result != .error, let channel = converted.floatChannelData?[0] else {
            fail(.interrupted)
            return
        }
        let count = Int(converted.frameLength)
        guard count > 0 else { return }
        let mutableChunk = UnsafeMutableBufferPointer(start: channel, count: count)
        let rawSquared = mutableChunk.reduce(0.0) { $0 + Double($1) * Double($1) }
        let rawRMS = Float(sqrt(rawSquared / Double(count)))
        if rawRMS > 0.00002 { lastSignal = true }
        levels += meter.append(UnsafeBufferPointer(mutableChunk)).map { $0 - MicrophoneScale.plainExcess }
        let rms = normalizer.process(mutableChunk, rawRMS: rawRMS)
        let offset = samples.count
        samples.append(contentsOf: mutableChunk)
        captureDiagnosticAudio(samples[offset...], offset: offset)
        if offset == 0 {
            let epoch = generation
            let retained = samples.count
            Task { @MainActor in onEvent(.captureStarted(frameCount: retained), epoch) }
        }
        if samples.count - lastHealthFrames >= WAVEncoding.rate / 5 {
            lastHealthFrames = samples.count
            let pcm = Data(WAVEncoding.encode(samples[lastStreamFrames..<samples.count]).wav.dropFirst(44))
            lastStreamFrames = samples.count
            let event = MicrophoneEvent.frames(
                duration: Double(samples.count) / Double(WAVEncoding.rate),
                rms: rms,
                hasSignal: lastSignal,
                pcm: pcm,
                levels: levels
            )
            levels = []
            let epoch = generation
            Task { @MainActor in onEvent(event, epoch) }
        }
    }

    private func fail(_ error: MicrophoneError) {
        guard !failed else { return }
        failed = true
        let epoch = generation
        Task { @MainActor in onEvent(.failure(error), epoch) }
    }

    private func captureDiagnosticAudio(_ values: ArraySlice<Float>, offset: Int) {
        // Always-on diagnostics must not silently archive users' microphone audio.
        guard diagnosticStore?.recordsRawAudio == true else { return }
        guard let context = diagnosticContext, let capture = diagnosticStore?.captureSummary, capture.state == .capturing else { return }
        let pcm = Data(WAVEncoding.encode(values).wav.dropFirst(44))
        diagnosticStore?.pcm(pcm, offset: offset, context: context, expectedCaptureID: capture.id)
    }
    func closeDiagnosticAudio() {
        queue.async { [self] in
            if let context = diagnosticContext { diagnosticStore?.finishAudio(context: context, cancelled: true) }
        }
    }
}

@MainActor
final class MicrophoneCapture: VoiceCapturing {
    private let engine: any MicrophoneAudioEngine
    private let onNativeCapture: @MainActor (UUID, Bool) -> Void
    private let permission: @MainActor (InteractionTraceSession?) async -> Bool
    private var trace: InteractionTraceSession?
    private var activeTrace: InteractionTraceSession?
    private var worker: AudioSampleWorker?
    private var activeSessionID: UUID?
    private var tapInstalled = false
    private var tapFormat: AVAudioFormat?
    private var acceptingInput = false
    private var eventHandler: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    private var workerEpoch = 0
    private var engineEpoch = 0
    private var capturedFrames = 0
    private var reportedHealthFrames = false
    private var recoveryAttempts = 0
    private var recoveryTask: Task<Void, Never>?
    private var waitingForRecoveredFrames = false

    init(engine: any MicrophoneAudioEngine = NativeMicrophoneAudioEngine(),
         onNativeCapture: @escaping @MainActor (UUID, Bool) -> Void = { _, _ in },
         permission: @escaping @MainActor (InteractionTraceSession?) async -> Bool = {
             await MicrophoneCapture.requestPermission(trace: $0)
         }) {
        self.engine = engine
        self.onNativeCapture = onNativeCapture
        self.permission = permission
    }

    private static func requestPermission(trace: InteractionTraceSession?) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            trace?.event(.microphonePermissionPrompted)
            return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func attachTrace(_ trace: InteractionTraceSession?) { self.trace = trace }

    func start(sessionID: UUID,
               onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws {
        try Task.checkCancellation()
        guard activeSessionID == nil else { throw MicrophoneError.startFailed }
        let startedWithTrace = trace
        startedWithTrace?.bindRecording(sessionID)
        // Own pending permission/route work too: abort must revoke startup before
        // an await returns, even when its caller did not cancel the Task itself.
        activeSessionID = sessionID
        activeTrace = startedWithTrace
        eventHandler = onEvent
        acceptingInput = true
        workerEpoch = 0
        capturedFrames = 0
        reportedHealthFrames = false
        recoveryAttempts = 0
        waitingForRecoveredFrames = false
        do {
            startedWithTrace?.event(.microphonePermissionChecking)
            let allowed = await permission(startedWithTrace)
            try checkStartup(sessionID: sessionID)
            startedWithTrace?.event(allowed ? .microphonePermissionGranted : .microphonePermissionDenied,
                                   failure: allowed ? nil : .microphoneDenied)
            guard allowed else { throw MicrophoneError.denied }
            onNativeCapture(sessionID, true)
            engine.open()
            observeConfiguration(sessionID: sessionID)
            let format = try await settledInputFormat(sessionID: sessionID)
            try checkStartup(sessionID: sessionID)
            guard let worker = AudioSampleWorker(format: format, diagnostics: startedWithTrace?.diagnosticStore,
                context: startedWithTrace?.diagnosticContext, onEvent: { [weak self] event, epoch in
                self?.receiveWorkerEvent(event, epoch: epoch, sessionID: sessionID)
            }) else { throw MicrophoneError.unavailable }
            self.worker = worker
            activeTrace?.event(.microphoneEngineStarting, audio: diagnostics())
            try installTap(format: format, worker: worker)
            try engine.start()
            activeTrace?.event(.microphoneEngineStarted, audio: diagnostics())
        } catch {
            // A late cancelled startup must not close a new session's native graph.
            guard activeSessionID == sessionID else { throw CancellationError() }
            if !(error is CancellationError) {
                activeTrace?.event(.interactionFailed, failure: .microphoneStartupFailed,
                                   audio: diagnostics(startErrorCode: (error as NSError).code))
            }
            halt(sessionID: sessionID, reason: .startupFailure)
            clearOwnership()
            if error is CancellationError { throw error }
            throw (error as? MicrophoneError) ?? .startFailed
        }
    }

    private func checkStartup(sessionID: UUID) throws {
        try Task.checkCancellation()
        guard acceptingInput, activeSessionID == sessionID else { throw CancellationError() }
    }

    /// Bluetooth route negotiation can change both input and output. Never block
    /// MainActor while it settles: key-up must be able to dispose input immediately.
    /// This bounds readiness, not first-frame latency or physical profile restoration.
    private func settledInputFormat(sessionID: UUID) async throws -> AVAudioFormat {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(1_500))
        var previous: AudioEngineDiagnostic?
        var stableSince = clock.now
        while true {
            try checkStartup(sessionID: sessionID)
            let snapshot = engine.diagnostics()
            let now = clock.now
            if snapshot != previous {
                previous = snapshot
                stableSince = now
            }
            // Only wait for Bluetooth HFP/SCO negotiation when the active capture input
            // itself is Bluetooth; Bluetooth A2DP output with a built-in/USB mic needs no delay.
            let bluetoothInput = snapshot.defaultInput?.transport == .bluetooth
            if let format = engine.inputFormat, format.sampleRate.isFinite,
               format.sampleRate > 0, format.channelCount > 0,
               snapshot.inputHardware == AudioFormatDiagnostic(format),
               snapshot.defaultInput?.alive != false,
               !bluetoothInput || stableSince.duration(to: now) >= .milliseconds(250) {
                return format
            }
            guard now < deadline else { throw MicrophoneError.unavailable }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func snapshot(lastSeconds: Double?) async -> AudioClip? {
        await worker?.clip(lastSeconds: lastSeconds)
    }

    func halt(sessionID: UUID) { halt(sessionID: sessionID, reason: .release) }

    private func halt(sessionID: UUID, reason: AudioCaptureDiagnostic.StopReason) {
        guard activeSessionID == sessionID else { return }
        acceptingInput = false
        recoveryTask?.cancel()
        recoveryTask = nil
        stopEngine(reason: reason)
    }

    func stop(sessionID: UUID) async -> AudioClip? {
        guard activeSessionID == sessionID else { return nil }
        halt(sessionID: sessionID)
        let previousWorker = worker
        let previousTrace = activeTrace
        clearOwnership(closeDiagnostic: false)
        // Only this old worker is drained after the suspension; a new session's
        // engine, tap and worker must never be touched by this completion.
        let clip = await previousWorker?.finishClip()
        previousTrace?.event(.microphoneCaptureDrained)
        return clip
    }

    func abort(sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        halt(sessionID: sessionID, reason: .cancel)
        clearOwnership()
    }

    private func clearOwnership(closeDiagnostic: Bool = true) {
        if closeDiagnostic { worker?.closeDiagnosticAudio() }
        acceptingInput = false
        recoveryTask?.cancel()
        recoveryTask = nil
        stopEngine(reason: .cancel)
        activeSessionID = nil
        worker = nil
        eventHandler = nil
        waitingForRecoveredFrames = false
        activeTrace = nil
    }

    private func installTap(format: AVAudioFormat, worker: AudioSampleWorker) throws {
        try engine.installTap(format: format, worker: worker)
        tapInstalled = true
        tapFormat = format
    }

    private func observeConfiguration(sessionID: UUID) {
        engineEpoch += 1
        let epoch = engineEpoch
        let observedTrace = activeTrace
        engine.observeConfiguration { [weak self] in
            guard let self else { return }
            guard self.engineEpoch == epoch, self.acceptingInput,
                  self.activeSessionID == sessionID else {
                observedTrace?.event(.microphoneConfigurationIgnored)
                return
            }
            self.activeTrace?.event(.microphoneEngineReconfigured, audio: self.diagnostics())
            // The initial async readiness loop owns configuration before tap setup.
            guard self.tapInstalled else { return }
            // Startup can deliver a notification after the engine has already
            // started with its current format. Don't tear down working capture.
            if self.engine.isRunning, let hardware = self.engine.inputFormat,
               let client = self.engine.clientFormat,
               self.tapFormat?.isEqual(hardware) == true,
               self.tapFormat?.isEqual(client) == true {
                self.activeTrace?.event(.microphoneConfigurationContinued, audio: self.diagnostics())
                return // The first-frame watchdog still detects absent samples.
            }
            self.requestRecovery(.interrupted, sessionID: sessionID)
        }
    }

    private func receiveWorkerEvent(_ event: MicrophoneEvent, epoch: Int, sessionID: UUID) {
        guard acceptingInput, activeSessionID == sessionID, workerEpoch == epoch else { return }
        switch event {
        case .failure(.interrupted), .failure(.converterFailed):
            activeTrace?.event(.microphoneConverterFailed, audio: diagnostics())
            requestRecovery(.converterFailed, sessionID: sessionID)
        case .captureStarted(let count):
            guard count > 0 else { return }
            capturedFrames = max(capturedFrames, count)
            activeTrace?.event(.microphoneCaptureReady, audio: diagnostics())
            if waitingForRecoveredFrames {
                waitingForRecoveredFrames = false
                activeTrace?.event(.microphoneRecoverySucceeded, audio: diagnostics())
            }
            eventHandler?(event)
        case .frames(let duration, _, _, _, _):
            let firstFrames = !reportedHealthFrames
            reportedHealthFrames = true
            capturedFrames = max(capturedFrames, Int(duration * Double(WAVEncoding.rate)))
            if firstFrames { activeTrace?.event(.microphoneFramesReceived, audio: diagnostics()) }
            if waitingForRecoveredFrames {
                waitingForRecoveredFrames = false
                activeTrace?.event(.microphoneRecoverySucceeded, audio: diagnostics())
            }
            eventHandler?(event)
        case .recovering, .failure:
            eventHandler?(event)
        }
    }

    private func requestRecovery(_ reason: MicrophoneError, sessionID: UUID) {
        guard acceptingInput, activeSessionID == sessionID else { return }
        guard recoveryTask == nil else { return }
        guard capturedFrames == 0 else {
            // A stopped engine/converter after real frames creates a recording
            // gap. Retrying cannot recover the words lost in that gap.
            activeTrace?.event(.microphoneRecordingGap, audio: diagnostics())
            eventHandler?(.failure(reason))
            return
        }
        guard recoveryAttempts < 2 else {
            activeTrace?.event(.microphoneRecoveryExhausted, audio: diagnostics())
            eventHandler?(.failure(reason))
            return
        }
        recoveryAttempts += 1
        activeTrace?.event(.microphoneRecoveryStarted, audio: diagnostics())
        eventHandler?(.recovering)
        workerEpoch = -1
        recoveryTask = Task { [weak self] in
            await self?.recover(sessionID: sessionID, failure: reason)
        }
    }

    private func recover(sessionID: UUID, failure: MicrophoneError) async {
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled else { return }
        stopEngine(reason: .recovery)
        // The worker can contain sub-batch audio before a .frames event is
        // published. Those samples also cannot be joined across a capture gap.
        let bufferedFrames = await worker?.capturedFrameCount(includingConverterTail: true) ?? 0
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled else { return }
        if bufferedFrames > 0 {
            capturedFrames = bufferedFrames
            activeTrace?.event(.microphoneRecordingGap, audio: diagnostics())
            recoveryTask = nil
            eventHandler?(.failure(failure))
            return
        }
        do { try await Task.sleep(for: .milliseconds(recoveryAttempts == 1 ? 120 : 280)) }
        catch { return }
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled,
              let worker else { return }
        // Retain only this held session's I/O during bounded pre-frame recovery.
        // Release/abort disposes it; the next press always opens a fresh graph.
        do {
            let format = try await settledInputFormat(sessionID: sessionID)
            if let nextEpoch = await worker.reconfigure(format: format) {
                try checkStartup(sessionID: sessionID)
                workerEpoch = nextEpoch
                observeConfiguration(sessionID: sessionID)
                activeTrace?.event(.microphoneEngineStarting, audio: diagnostics())
                try installTap(format: format, worker: worker)
                try engine.start()
                onNativeCapture(sessionID, true)
                waitingForRecoveredFrames = true
                activeTrace?.event(.microphoneEngineStarted, audio: diagnostics())
                recoveryTask = nil
                return
            }
        } catch {
            guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled else { return }
            activeTrace?.event(.microphoneRecoveryStartFailed,
                               audio: diagnostics(startErrorCode: (error as NSError).code))
            // Retain this held session only; terminal exhaustion invokes abort.
            stopEngine(reason: .recovery)
        }
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled else { return }
        recoveryTask = nil
        requestRecovery(failure, sessionID: sessionID)
    }

    private func stopEngine(reason: AudioCaptureDiagnostic.StopReason) {
        let captureID = activeSessionID
        engineEpoch += 1
        engine.observeConfiguration(nil)
        if engine.isOpen {
            activeTrace?.event(.microphoneEngineStopping, audio: diagnostics(stopReason: reason))
            // Also clean up a tap API that failed partway through installation.
            engine.removeTap()
            engine.stop()
            tapInstalled = false
            tapFormat = nil
            if reason != .recovery { engine.dispose() }
            activeTrace?.event(.microphoneEngineStopped, audio: diagnostics(stopReason: reason))
        }
        if let captureID { onNativeCapture(captureID, false) }
    }

    private func diagnostics(stopReason: AudioCaptureDiagnostic.StopReason? = nil,
                             startErrorCode: Int? = nil) -> AudioCaptureDiagnostic {
        AudioCaptureDiagnostic(engine: engine.diagnostics(), engineGeneration: engineEpoch,
            workerGeneration: workerEpoch, recoveryAttempt: recoveryAttempts,
            acceptingInput: acceptingInput, tapInstalled: tapInstalled,
            capturedFrames: capturedFrames, stopReason: stopReason, startErrorCode: startErrorCode)
    }
}
