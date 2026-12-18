import Foundation

/// Tells speech from silence in 16 kHz mono PCM16, 20 ms at a time, by loudness above a
/// noise floor it learns from the room. It runs on the audio the microphone already
/// delivers, so it adds no model and no latency of its own.
///
///   level (dBFS) per 20 ms window
///   floor: starts at no more than -50 dBFS, falls at once to quieter windows, rises about 1 dB a second
///   speech: level ≥ floor + 10 dB and ≥ -55 dBFS, for two windows in a row (a click is one)
///
/// All times are audio time (samples heard), not wall-clock time.
struct SpeechActivity {
    static let sampleRate = 16_000
    static let window = 320 // 20 ms
    static let margin: Float = 10
    static let quietest: Float = -55
    /// The floor before the room is heard: someone already talking must not become the floor.
    static let assumedFloor: Float = -50

    // Counted in samples, so durations add up exactly.
    private var heardSamples = 0
    private var lastSpeechSample: Int?
    private var speechSamples = 0
    private var floor: Float?
    private var run = 0
    private var carry = [Int16]()

    var heard: TimeInterval { Self.seconds(heardSamples) }
    /// Audio time at the end of the last speech window; nil until speech is heard.
    var lastSpeech: TimeInterval? { lastSpeechSample.map(Self.seconds) }
    /// Total speech heard, so a cough alone does not count as a turn.
    var speech: TimeInterval { Self.seconds(speechSamples) }
    /// Time since the last speech, or nil when nothing has been said yet.
    var silence: TimeInterval? { lastSpeechSample.map { Self.seconds(heardSamples - $0) } }

    private static func seconds(_ samples: Int) -> TimeInterval { Double(samples) / Double(sampleRate) }

    mutating func append(_ pcm: Data) {
        var samples = carry
        samples.reserveCapacity(carry.count + pcm.count / 2)
        pcm.withUnsafeBytes { raw in
            for index in stride(from: 0, to: raw.count - 1, by: 2) {
                samples.append(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index, as: Int16.self)))
            }
        }
        var start = 0
        while start + Self.window <= samples.count {
            measure(samples[start..<start + Self.window])
            start += Self.window
        }
        carry = Array(samples[start...])
    }

    private mutating func measure(_ window: ArraySlice<Int16>) {
        let energy = window.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(window.count)
        let level = Float(10 * log10(max(energy, 1) / (32768.0 * 32768.0)))
        heardSamples += Self.window
        let current = floor ?? min(level, Self.assumedFloor)
        floor = level < current ? level : current + 0.02
        let loud = level >= current + Self.margin && level >= Self.quietest
        run = loud ? run + 1 : 0
        guard run >= 2 else { return }
        // The first loud window of a run counts once the second confirms it.
        speechSamples += Self.window * (run == 2 ? 2 : 1)
        lastSpeechSample = heardSamples
    }
}
