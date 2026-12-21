import Foundation

/// Immutable, self-contained audio input. Bytes are standard 16-kHz mono PCM16 WAV.
struct AudioClip: Sendable {
    let wav: Data
    let duration: TimeInterval
    let rms: Float
    let frameCount: Int

    static let minimumUsableFrames = WAVEncoding.rate / 5
    var hasSignal: Bool { rms > 0.00002 }
    var isUsable: Bool { frameCount >= Self.minimumUsableFrames && hasSignal }
}

enum MicrophoneError: Error, Equatable, Sendable {
    case denied
    case unavailable
    case noSamples
    case noSignal
    case interrupted
    case converterFailed
    case overloaded
    case startFailed

    var message: String {
        switch self {
        case .denied: "Microphone access denied. Enable it in System Settings."
        case .unavailable: "No usable microphone input is available."
        case .noSamples: "The microphone did not deliver audio. Check your input device."
        case .noSignal: "No microphone signal detected. Check mute or input volume."
        case .interrupted: "Microphone recording was interrupted. Please repeat."
        case .converterFailed: "Microphone audio conversion failed. Please retry."
        case .overloaded: "Audio buffers could not be processed fast enough."
        case .startFailed: "The microphone could not start. Please retry."
        }
    }
}

/// One scale for both kinds of microphone, so a voice is as loud in the next turn as in the last.
enum MicrophoneScale {
    /// The plain microphone delivers a voice this many dB louder than the voice-processing unit
    /// does with its automatic gain off: 36 and 24 dB over the raw microphone (built-in, MacBook
    /// Air, 21 Dec 2026). Other microphones may differ, so nothing may depend on it alone.
    static let plainExcess: Float = 12

    /// The faintest voice that can belong to the person at the Mac. Into the built-in microphone
    /// people across the room reached -48 dBFS at most (MacBook Air, 21 Dec 2026); without this
    /// limit Oko answered them when nobody at the Mac spoke. How loud a near voice is on other
    /// microphones is not known, so there anything that stands out of the room may be it.
    static func faintestVoice(on microphone: AudioDeviceDiagnostic.Transport?) -> Float {
        microphone == .builtIn ? -45 : SpeechActivity.quietest
    }
}

enum MicrophoneEvent: Sendable {
    /// First live converted samples are retained; silence also establishes readiness.
    case captureStarted(frameCount: Int)
    /// `rms` is for the display. `levels` is how loud each 20 ms was before Oko's boost, on the
    /// `MicrophoneScale`: the boost makes someone across the room as loud as the person at the
    /// Mac. It is nil when `pcm` was not boosted.
    case frames(duration: TimeInterval, rms: Float, hasSignal: Bool, pcm: Data = Data(), levels: [Float]? = nil)
    case recovering
    case failure(MicrophoneError)
}

@MainActor
protocol VoiceCapturing: AnyObject {
    func attachTrace(_ trace: InteractionTraceSession?)
    func start(sessionID: UUID, onEvent: @escaping @MainActor @Sendable (MicrophoneEvent) -> Void) async throws
    func snapshot(lastSeconds: Double?) async -> AudioClip?
    /// Synchronously release hardware on key-up, before any awaits.
    func halt(sessionID: UUID)
    func stop(sessionID: UUID) async -> AudioClip?
    func abort(sessionID: UUID)
}

extension VoiceCapturing {
    func attachTrace(_ trace: InteractionTraceSession?) {}
}

enum WAVEncoding {
    static let rate = 16_000

    /// All samples have already been converted to 16-kHz, mono, Float32.
    static func encode(_ samples: ArraySlice<Float>) -> AudioClip {
        let count = samples.count
        let rms = count > 0
            ? Float(sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(count)))
            : 0
        var pcm = [Int16]()
        pcm.reserveCapacity(count)
        for sample in samples {
            let limited = max(-1.0, min(1.0, sample))
            pcm.append(Int16((limited * 32_767).rounded()).littleEndian)
        }
        return AudioClip(
            wav: pcm.withUnsafeBytes(wrapPCM16),
            duration: Double(count) / Double(rate),
            rms: rms,
            frameCount: count
        )
    }

    static func wrapPCM16(_ pcm: UnsafeRawBufferPointer) -> Data {
        var data = Data(capacity: 44 + pcm.count)
        data.append(contentsOf: "RIFF".utf8)
        data.appendLE(UInt32(36 + pcm.count))
        data.append(contentsOf: "WAVEfmt ".utf8)
        data.appendLE(UInt32(16))
        data.appendLE(UInt16(1))
        data.appendLE(UInt16(1))
        data.appendLE(UInt32(rate))
        data.appendLE(UInt32(rate * 2))
        data.appendLE(UInt16(2))
        data.appendLE(UInt16(16))
        data.append(contentsOf: "data".utf8)
        data.appendLE(UInt32(pcm.count))
        data.append(pcm.bindMemory(to: UInt8.self))
        return data
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ number: T) {
        var value = number.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
