import Foundation

/// Hears a person start talking in echo-cancelled 16 kHz mono PCM16 while Oko itself is
/// speaking. Echo cancellation leaves blips of Oko's voice behind; a person near the Mac
/// is louder and lasts longer.
///
///   level (dBFS) per 20 ms window
///   talking: 8 of the last 15 windows (0.16 s within 0.3 s) at -45 dBFS or more
///
/// Measured on 18 Dec 2026 (MacBook speakers at 25% volume, nobody talking): what was left
/// of a spoken sentence reached -45 dBFS in at most 2 windows of 350.
struct SpeechOnset {
    static let threshold: Float = -45
    static let span = 15
    static let needed = 8
    /// How long before the talking was confirmed it can have begun.
    static let confirmation = Double(span * PCMLevels.window) / Double(PCMLevels.sampleRate)

    private var levels = PCMLevels()
    private var recent = [Bool]()

    /// True when a person was talking at some point in this audio.
    mutating func append(_ pcm: Data) -> Bool {
        var talking = false
        for level in levels.append(pcm) {
            recent.append(level >= Self.threshold)
            if recent.count > Self.span { recent.removeFirst() }
            if recent.lazy.filter({ $0 }).count >= Self.needed { talking = true }
        }
        return talking
    }
}
