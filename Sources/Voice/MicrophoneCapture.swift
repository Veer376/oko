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
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let onEvent: @MainActor @Sendable (MicrophoneEvent) -> Void
    private var lastHealthFrames = 0
    private var lastStreamFrames = 0
    private var lastSignal = false
    private var failed = false

    init?(format: AVAudioFormat, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) {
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
                for _ in 0..<16 {
                    guard let output = AVAudioPCMBuffer(
                        pcmFormat: self.outputFormat, frameCapacity: 8_192
                    ) else { break }
                    var error: NSError?
                    let result = self.converter.convert(to: output, error: &error) { _, status in
                        status.pointee = .endOfStream
                        return nil
                    }
                    guard error == nil, result != .error else {
                        self.fail(.interrupted)
                        break
                    }
                    let frames = Int(output.frameLength)
                    if frames > 0, let channel = output.floatChannelData?[0] {
                        self.samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: frames))
                    }
                    if frames == 0 || result != .haveData { break }
                }
                guard !self.failed, !self.samples.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: WAVEncoding.encode(self.samples[...]))
            }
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
            Task { @MainActor in onEvent(event) }
        }
    }

    private func fail(_ error: MicrophoneError) {
        guard !failed else { return }
        failed = true
        Task { @MainActor in onEvent(.failure(error)) }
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
        guard let worker = AudioSampleWorker(format: format, onEvent: onEvent) else {
            throw MicrophoneError.unavailable
        }
        self.worker = worker
        self.engine = candidate
        self.activeSessionID = sessionID
        activeTrace = startedWithTrace
        // The notification observes *this* engine, never an unrelated app's engine.
        notificationToken = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: candidate, queue: .main
        ) { _ in
            Task { @MainActor in onEvent(.failure(.interrupted)) }
        }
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
        guard activeSessionID == sessionID, let candidate = engine, tapInstalled else { return }
        candidate.inputNode.removeTap(onBus: 0)
        candidate.stop()
        tapInstalled = false
        activeTrace?.event(.microphoneEngineStopped)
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
        if let notificationToken {
            NotificationCenter.default.removeObserver(notificationToken)
        }
        notificationToken = nil
        activeSessionID = nil
        tapInstalled = false
        worker = nil
        engine = nil
        activeTrace = nil
    }
}
