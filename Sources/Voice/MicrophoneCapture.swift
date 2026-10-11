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

/// All mutable DSP/audio sample state is confined to one serial queue.
/// The hardware audio callback performs only a small buffer copy and enqueue.
final class AudioSampleWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "companion.microphone.samples", qos: .userInitiated)
    private let pendingLock = NSLock()
    private var pending = 0
    private var samples = [Float]()
    private var converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let onEvent: @MainActor @Sendable (MicrophoneEvent, Int) -> Void
    private var generation = 0
    private var lastHealthFrames = 0
    private var lastStreamFrames = 0
    private var lastSignal = false
    private var failed = false

    init?(format: AVAudioFormat, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent, Int) -> Void) {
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

    /// The sample-rate converter buffers a short tail (~60 ms on some devices).
    /// Closing its input stream is essential: a snapshot must not be confused
    /// with the *final* capture, which must include the delayed tail samples.
    func finishClip() async -> AudioClip? {
        await withCheckedContinuation { continuation in
            queue.async {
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
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: frames))
            }
            if frames == 0 || result != .haveData { break }
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard !failed else { return }
        if samples.count >= WAVEncoding.rate * WAVEncoding.maxSeconds {
            fail(.tooLong)
            return
        }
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
        let chunk = UnsafeBufferPointer(start: channel, count: count)
        let squared = chunk.reduce(0.0) { $0 + Double($1) * Double($1) }
        let rms = Float(sqrt(squared / Double(count)))
        if rms > 0.00002 { lastSignal = true }
        samples.append(contentsOf: chunk)
        if samples.count - lastHealthFrames >= WAVEncoding.rate / 5 {
            lastHealthFrames = samples.count
            let pcm = Data(WAVEncoding.encode(samples[lastStreamFrames..<samples.count]).wav.dropFirst(44))
            lastStreamFrames = samples.count
            let event = MicrophoneEvent.frames(
                duration: Double(samples.count) / Double(WAVEncoding.rate),
                rms: rms,
                hasSignal: lastSignal,
                pcm: pcm
            )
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
}

@MainActor
final class MicrophoneCapture: VoiceCapturing {
    private var trace: InteractionTraceSession?
    private var activeTrace: InteractionTraceSession?
    private var engine: AVAudioEngine?
    private var worker: AudioSampleWorker?
    private var notificationToken: NSObjectProtocol?
    private var activeSessionID: UUID?
    private var tapInstalled = false
    private var acceptingInput = false
    private var eventHandler: (@MainActor @Sendable (MicrophoneEvent) -> Void)?
    private var workerEpoch = 0
    private var engineEpoch = 0
    private var recoveryAttempts = 0
    private var recoveryTask: Task<Void, Never>?
    private var waitingForRecoveredFrames = false

    func attachTrace(_ trace: InteractionTraceSession?) {
        self.trace = trace
    }

    func start(
        sessionID: UUID,
        onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void
    ) async throws {
        guard engine == nil else { throw MicrophoneError.startFailed }
        let startedWithTrace = trace
        let allowed: Bool
        startedWithTrace?.event(.microphonePermissionChecking)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: allowed = true
        case .notDetermined:
            startedWithTrace?.event(.microphonePermissionPrompted)
            allowed = await AVCaptureDevice.requestAccess(for: .audio)
        default: allowed = false
        }
        startedWithTrace?.event(allowed ? .microphonePermissionGranted : .microphonePermissionDenied,
                     failure: allowed ? nil : .microphoneDenied)
        guard allowed else { throw MicrophoneError.denied }
        try Task.checkCancellation()
        guard engine == nil else { throw MicrophoneError.startFailed }

        startedWithTrace?.event(.microphoneEngineStarting)
        let candidate = AVAudioEngine()
        let input = candidate.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.unavailable }
        guard let worker = AudioSampleWorker(format: format, onEvent: { [weak self] event, epoch in
            self?.receiveWorkerEvent(event, epoch: epoch, sessionID: sessionID)
        }) else {
            throw MicrophoneError.unavailable
        }
        eventHandler = onEvent
        acceptingInput = true
        workerEpoch = 0
        recoveryAttempts = 0
        waitingForRecoveredFrames = false
        self.worker = worker
        self.engine = candidate
        self.activeSessionID = sessionID
        activeTrace = startedWithTrace
        observeConfiguration(candidate, sessionID: sessionID)
        input.installTap(
            onBus: 0, bufferSize: 1024, format: format,
            block: AudioTapBridge.make(worker: worker)
        )
        tapInstalled = true
        candidate.prepare()
        do {
            try candidate.start()
            startedWithTrace?.event(.microphoneEngineStarted)
        } catch {
            startedWithTrace?.event(.interactionFailed, failure: .microphoneStartupFailed)
            abort(sessionID: sessionID)
            throw MicrophoneError.startFailed
        }
    }

    func snapshot(lastSeconds: Double?) async -> AudioClip? {
        await worker?.clip(lastSeconds: lastSeconds)
    }

    func halt(sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        acceptingInput = false
        recoveryTask?.cancel()
        recoveryTask = nil
        stopEngine()
    }

    func stop(sessionID: UUID) async -> AudioClip? {
        guard activeSessionID == sessionID else { return nil }
        halt(sessionID: sessionID)
        let previousWorker = worker
        clearOwnership()
        return await previousWorker?.finishClip()
    }

    func abort(sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        halt(sessionID: sessionID)
        clearOwnership()
    }

    private func clearOwnership() {
        acceptingInput = false
        recoveryTask?.cancel()
        recoveryTask = nil
        stopEngine()
        activeSessionID = nil
        tapInstalled = false
        worker = nil
        engine = nil
        eventHandler = nil
        waitingForRecoveredFrames = false
        activeTrace = nil
    }

    private func observeConfiguration(_ candidate: AVAudioEngine, sessionID: UUID) {
        engineEpoch += 1
        let epoch = engineEpoch
        notificationToken = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: candidate, queue: .main
        ) { [weak self] _ in
            // Audio notifications may be delivered from arbitrary threads.
            // Never disconnect nodes inside the notification callback itself.
            Task { @MainActor [weak self] in
                guard let self, self.engineEpoch == epoch else { return }
                self.activeTrace?.event(.microphoneEngineReconfigured)
                self.requestRecovery(.interrupted, sessionID: sessionID)
            }
        }
    }

    private func receiveWorkerEvent(_ event: MicrophoneEvent, epoch: Int, sessionID: UUID) {
        guard acceptingInput, activeSessionID == sessionID, workerEpoch == epoch else { return }
        switch event {
        case .failure(.interrupted), .failure(.converterFailed):
            activeTrace?.event(.microphoneConverterFailed)
            requestRecovery(.converterFailed, sessionID: sessionID)
        case .frames:
            if waitingForRecoveredFrames {
                waitingForRecoveredFrames = false
                activeTrace?.event(.microphoneRecoverySucceeded)
            }
            eventHandler?(event)
        case .recovering, .failure:
            eventHandler?(event)
        }
    }

    private func requestRecovery(_ reason: MicrophoneError, sessionID: UUID) {
        guard acceptingInput, activeSessionID == sessionID else { return }
        guard recoveryTask == nil else { return }
        guard recoveryAttempts < 2 else {
            activeTrace?.event(.microphoneRecoveryExhausted)
            eventHandler?(.failure(reason))
            return
        }
        recoveryAttempts += 1
        activeTrace?.event(.microphoneRecoveryStarted)
        eventHandler?(.recovering)
        workerEpoch = -1 // invalidate callbacks already enqueued by the old converter
        recoveryTask = Task { [weak self] in
            await self?.recover(sessionID: sessionID, failure: reason)
        }
    }

    private func recover(sessionID: UUID, failure: MicrophoneError) async {
        // A cancelled task may start executing after a newer PTT session has
        // installed its engine. Never tear down that replacement session.
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled else { return }
        stopEngine()
        // Device routing and channel layouts can settle asynchronously.
        // The work is cancellable by key-up, session replacement, or reset.
        do { try await Task.sleep(for: .milliseconds(recoveryAttempts == 1 ? 120 : 280)) }
        catch { return }
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled,
              let worker else { return }
        let candidate = AVAudioEngine()
        let input = candidate.inputNode
        let format = input.outputFormat(forBus: 0)
        if format.sampleRate > 0, format.channelCount > 0,
           let nextEpoch = await worker.reconfigure(format: format),
           acceptingInput, activeSessionID == sessionID, !Task.isCancelled {
            workerEpoch = nextEpoch
            engine = candidate
            observeConfiguration(candidate, sessionID: sessionID)
            input.installTap(onBus: 0, bufferSize: 1024, format: format,
                             block: AudioTapBridge.make(worker: worker))
            tapInstalled = true
            candidate.prepare()
            do {
                try candidate.start()
                waitingForRecoveredFrames = true
                activeTrace?.event(.microphoneEngineStarted)
                recoveryTask = nil
                return
            } catch {
                stopEngine()
            }
        }
        guard acceptingInput, activeSessionID == sessionID, !Task.isCancelled else { return }
        recoveryTask = nil
        requestRecovery(failure, sessionID: sessionID)
    }

    private func stopEngine() {
        engineEpoch += 1 // reject late config-change notifications
        if let notificationToken { NotificationCenter.default.removeObserver(notificationToken) }
        notificationToken = nil
        if let engine {
            if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
            engine.stop()
            activeTrace?.event(.microphoneEngineStopped)
        }
        tapInstalled = false
        engine = nil
    }
}
