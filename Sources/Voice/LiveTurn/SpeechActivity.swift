import Foundation

/// What is known of the voice of the person at the Mac before they speak. Oko tells it from
/// others in the room by its loudness, in dBFS on the `MicrophoneScale`.
struct PersonsVoice: Equatable, Sendable {
    /// What its loud parts reached in their last turn; nil until they have had one.
    var loudness: Float?
    /// No voice fainter than this is theirs.
    var faintest: Float = SpeechActivity.quietest

    /// How much softer than last time they may speak, and what is theirs however loud they were.
    private static let softer: Float = 8, certain: Float = -34

    /// What a voice has to reach to be taken for theirs.
    var threshold: Float { loudness.map { min(Self.certain, max(faintest, $0 - Self.softer)) } ?? faintest }
}

/// Follows the voice of the person talking to Oko, 20 ms at a time, by loudness alone. It runs on
/// the audio the microphone already delivers, so it adds no model and no latency of its own.
///
/// A room with other people in it never goes quiet. But the person is nearer to the Mac than
/// anyone else, so what counts is how loud the loud parts of their voice are. They have paused
/// when nothing comes near that any more, and the nearer the rest of the room comes to it, the
/// longer that has to last before the pause is believed:
///
///     0 dB  the person ▂▆▇▅▇▆▂▅▇▆▃
///    -9 dB ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄  everything stays below this: enough after 2.2 s
///   -16 dB ┄┄ others     ▂▄▂▃▅▃▂▄▃▂▄▃  or below this: after 1 s
///   -20 dB ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄  or below this: as soon as the words allow
///
/// This needs a microphone whose gain stays put. One that turns itself up in the pauses makes
/// everyone as loud as the person.
///
/// All times are audio time (samples heard), not wall-clock time.
struct SpeechActivity {
    /// The person may have finished: nothing has come near the loudness of their voice since `end`.
    struct Pause: Equatable, Sendable {
        /// Where their voice was last heard.
        let end: TimeInterval
        let quiet: TimeInterval
        /// How far below their voice everything has stayed since, in dB, and how long that has to
        /// last.
        let below: Float
        let enough: TimeInterval
    }

    /// How far below the person's voice the room has stayed, in dB, and how long it has to.
    /// Shorter waits cut in on people who get softer while they talk.
    static let steps: [(below: Float, enough: TimeInterval)] = [(20, 0), (16, 1), (12, 1.5), (9, 2.2), (6, 3.5), (4, 6)]
    /// A sound is speech only when it stands out of the background by this much, and is this loud.
    /// Some microphones deliver a voice right in front of them at -50 dBFS.
    static let margin: Float = 10
    static let quietest: Float = -62
    /// The background before the room is heard: someone already talking must not become it.
    static let assumedFloor: Float = -50
    /// Seconds of loudness that are remembered. More than any pause takes.
    static let memory = 15.0

    /// Syllables come and go: a level counts as held when 4 of 10 windows in a row reach it.
    private static let span = 10, held = 4
    /// Speech shorter than this is a cough or a click.
    private static let shortest = 0.25
    /// Loud for this long in all is as loud as the person gets; one emphatic word is not.
    private static let loudPart = 0.6

    private struct Window {
        let level: Float
        /// The loudest level that `held` of the last `span` windows reached.
        let held: Float
        /// What a sound had to reach to be speech in this room.
        let audible: Float

        func holds(_ level: Float) -> Bool { held >= max(level, audible) }
    }

    /// The level a voice has to reach for the person to have begun.
    private let threshold: Float
    private var windows = [Window]()
    /// Index of the first remembered window, counted from the first one heard.
    private var first = 0
    private var floor: Float?
    private var meter = PCMLevels()

    init(person: PersonsVoice = .init()) { threshold = person.threshold }

    var heard: TimeInterval { Self.seconds(first + windows.count) }
    /// When the person began to speak, from their first loud sound; nil while they have not.
    private(set) var began: TimeInterval?
    /// How loud the loud parts of their voice are, in dBFS; nil until they speak.
    private(set) var person: Float?

    mutating func append(_ pcm: Data) { append(levels: meter.append(pcm)) }

    /// Loudness in dBFS of the next 20 ms windows.
    mutating func append(levels: [Float]) {
        for level in levels { measure(level) }
        let extra = windows.count - Int(Self.memory / PCMLevels.duration)
        if extra > 0 { windows.removeFirst(extra); first += extra }
        notice()
    }

    /// Where the person may have finished, from the pause that would show in the quietest room to
    /// the one that only stands out from a loud one. Empty while they are talking.
    var pauses: [Pause] {
        guard began != nil, let person else { return [] }
        var pauses = [Pause]()
        for step in Self.steps {
            let near = person - step.below
            guard let last = windows.lastIndex(where: { $0.holds(near) }) else { continue }
            // `held` lags behind the voice: it ends at the last window that was that loud itself.
            let loud = windows[...last].lastIndex { $0.level >= max(near, $0.audible) } ?? last
            let end = Self.seconds(first + loud + 1)
            guard end < heard else { continue }
            pauses.append(.init(end: end, quiet: heard - end, below: step.below, enough: step.enough))
        }
        return pauses
    }

    /// What was heard up to `end` was no speech: neither it nor its loudness counts.
    mutating func forget(upTo end: TimeInterval) {
        let forgotten = min(windows.count, max(0, Int((end / PCMLevels.duration).rounded()) - first))
        windows.removeFirst(forgotten)
        first += forgotten
        began = nil
        person = nil
        notice()
    }

    private mutating func measure(_ level: Float) {
        let current = floor ?? min(level, Self.assumedFloor)
        floor = level < current ? level : current + 0.02 // Rises about 1 dB a second.
        let recent = windows.suffix(Self.span - 1).map(\.level) + [level]
        let held = recent.count < Self.held ? -120 : recent.sorted(by: >)[Self.held - 1]
        windows.append(.init(level: level, held: held, audible: max(current + Self.margin, Self.quietest)))
    }

    /// Whether the person has begun to speak, and how loud they are.
    private mutating func notice() {
        let needed = Int(Self.shortest / PCMLevels.duration)
        if began == nil {
            // Over one second, so that stray louder syllables of others do not add up to a person.
            let start = max(0, windows.count - Int(1 / PCMLevels.duration))
            let loud = windows.indices[start...].filter { windows[$0].holds(threshold) }
            guard loud.count >= needed else { return }
            began = Self.seconds(first + loud[0])
        }
        guard let began else { return }
        let start = min(windows.count, max(0, Int((began / PCMLevels.duration).rounded()) - first))
        let levels = windows[start...].lazy.filter { $0.holds(-120) }.map(\.held).sorted(by: >)
        guard !levels.isEmpty else { return }
        // A short request has few loud parts, so there the loudest two fifths of it count.
        person = levels[min(levels.count - 1, min(Int(Self.loudPart / PCMLevels.duration), levels.count * 2 / 5))]
    }

    private static func seconds(_ windows: Int) -> TimeInterval { Double(windows) * PCMLevels.duration }
}

/// Loudness of 16 kHz mono audio: one level in dBFS for each 20 ms window. Samples that do
/// not fill a window wait for the next chunk, so chunk sizes do not change the result.
struct PCMLevels {
    static let sampleRate = 16_000
    static let window = 320
    static let duration = 0.02
    private var energy = 0.0
    private var filled = 0

    mutating func append(_ pcm: Data) -> [Float] {
        pcm.withUnsafeBytes { raw in
            append(stride(from: 0, to: raw.count - 1, by: 2).lazy.map {
                Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0, as: Int16.self))) / 32_768
            })
        }
    }

    mutating func append(_ samples: UnsafeBufferPointer<Float>) -> [Float] { append(samples.lazy.map(Double.init)) }

    private mutating func append(_ samples: some Sequence<Double>) -> [Float] {
        var levels = [Float]()
        for sample in samples {
            energy += sample * sample
            filled += 1
            guard filled == Self.window else { continue }
            levels.append(Float(10 * log10(max(energy / Double(Self.window), 1e-12))))
            energy = 0
            filled = 0
        }
        return levels
    }
}
