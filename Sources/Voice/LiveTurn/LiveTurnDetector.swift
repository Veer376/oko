import Foundation

/// Why a hands-free turn ended, and how long after the last speech that was decided. Recorded in
/// the diagnostics as it is: numbers, never words.
struct LiveTurnEnd: Codable, Sendable, Equatable {
    enum Reason: String, Codable, Sendable {
        /// The judge heard a finished request at a pause.
        case judged
        /// The person stayed quiet for as long as their words and the room asked for.
        case silence
        /// The sound never let up. What was heard is sent rather than kept waiting.
        case endless
        /// Nothing was said; the listening ends without a request.
        case nothingSaid
    }
    let reason: Reason
    /// Audio time from the end of the last speech to the decision.
    let afterSpeech: TimeInterval
    /// The part of the recording that holds the person's words. What others said before and
    /// after them is not part of the request.
    var words: Range<TimeInterval>?
    /// How loud the person was, in dBFS, and how long a pause the room asked for: together with
    /// `afterSpeech` they explain a wait.
    var person: Float?
    var room: TimeInterval?
}

/// Decides when a person talking hands-free has finished, from the audio they send it.
///
///   the person's voice … a pause ≥ 0.3 s ──► the words up to it
///     ├─ none ─► it was a noise: keep listening
///     └─ some ─► how they end sets the quiet that ends the turn
///                  question 0.6 s · statement 0.9 s · unsure 1.2 s · unfinished 2 s
///                or more in a room that is not quiet itself (`SpeechActivity.Pause.enough`)
///                with a judge: SEND ends the turn at once, anything else waits for 2 s
///   20 s without a single breath, or 120 s in all ──► end (endless)
///   60 s without the person ──► end (nothing said)
///
/// The waits can be short because ending a turn early costs little: the answer takes about a
/// second to be heard, and a person who goes on before then only adds to their request.
/// When they speak again after a reading, the next pause is read anew. Times are audio time,
/// so a slow reading never shortens a pause.
///
/// `onPause` tells that the words up to a pause are about to be read. That is 0.3 s before the
/// turn can end at the earliest, which is time to prepare what the request needs.
@MainActor
final class LiveTurnDetector {
    struct Timing: Sendable, Equatable {
        /// Quiet after which the words so far are read.
        var pause: TimeInterval = 0.3
        var question: TimeInterval = 0.6
        var statement: TimeInterval = 0.9
        /// Also where the words could not be read, or not within `reading`.
        var unsure: TimeInterval = 1.2
        var unfinished: TimeInterval = 2.0
        var reading: TimeInterval = 3
        /// People stop for breath more often than this: a voice that never does is the room.
        var unbroken: TimeInterval = 20
        /// A room that does pause, but never for long enough, must not keep the microphone open.
        var longest: TimeInterval = 120
        var nothingSaid: TimeInterval = 60
    }

    /// The words up to one pause.
    private struct Reading {
        let end: TimeInterval
        let part: Range<TimeInterval>
        let asked: TimeInterval
        /// The quiet they ask for, once they have been read.
        var quietNeeded: TimeInterval?
    }

    /// Audio kept around the person's words. They may begin much softer than they go on.
    private static let leadIn: TimeInterval = 3, tail: TimeInterval = 0.4
    /// Pauses that begin this close together are the same one.
    private static let sameEnd: TimeInterval = 0.3
    /// A long pause is read this much before it is enough, so its words are there in time.
    private static let ahead: TimeInterval = 0.6
    /// While the person takes a breath, even a loud room is this much softer than they are, in dB.
    private static let breath: Float = 9

    private let timing: Timing
    private let judge: any TurnJudging
    private let judged: Bool
    /// The words in a part of the recording.
    private let transcribe: @MainActor (Range<TimeInterval>) async throws -> String
    private let onPause: @MainActor () -> Void
    private let onEnd: @MainActor (LiveTurnEnd) -> Void
    /// Whether the person's voice was known before this turn, so that others can be told apart
    /// even before they speak.
    private let knowsPerson: Bool
    private var activity: SpeechActivity
    private var readings = [Reading]()
    /// The reading in progress, with the judge's verdict on it.
    private var running: (end: TimeInterval, task: Task<Void, Never>)?
    private var lastPause: TimeInterval = 0
    private var ended = false

    init(person: PersonsVoice = .init(), timing: Timing = .init(), judge: any TurnJudging,
         transcribe: @escaping @MainActor (Range<TimeInterval>) async throws -> String,
         onPause: @escaping @MainActor () -> Void = {},
         onEnd: @escaping @MainActor (LiveTurnEnd) -> Void) {
        activity = SpeechActivity(person: person)
        knowsPerson = person.loudness != nil
        self.timing = timing
        self.judge = judge
        judged = judge.isAvailable
        self.transcribe = transcribe
        self.onPause = onPause
        self.onEnd = onEnd
        if judged { Task { await judge.prepare() } }
    }

    /// How loud the person's voice was in this turn; nil until they spoke.
    var person: Float? { activity.person }

    /// Feeds the next microphone PCM (16 kHz mono PCM16) and decides whether the turn is over.
    func receive(_ pcm: Data) {
        guard !ended else { return }
        activity.append(pcm)
        evaluate()
    }

    /// The same for audio whose loudness has been measured already, in dBFS per 20 ms.
    func receive(levels: [Float]) {
        guard !ended else { return }
        activity.append(levels: levels)
        evaluate()
    }

    func cancel() {
        ended = true
        running?.task.cancel()
        running = nil
    }

    private func evaluate() {
        guard !ended else { return }
        guard let began = activity.began else {
            if activity.heard >= timing.nothingSaid { finish(.nothingSaid, afterSpeech: activity.heard) }
            return
        }
        let stops = activity.pauses.filter { $0.quiet >= timing.pause }
        if stops.contains(where: { $0.below >= Self.breath }) { lastPause = activity.heard }
        let pauses = stops.filter { $0.quiet >= $0.enough - Self.ahead }
        // They spoke again: words being read for an earlier pause are no longer the end.
        if let running, !pauses.contains(where: { Self.same($0.end, running.end) }) {
            running.task.cancel()
            self.running = nil
            readings.removeAll { $0.end == running.end }
        }
        for pause in pauses {
            guard let reading = readings.last(where: { Self.same($0.end, pause.end) }) else {
                if running == nil { read(upTo: pause.end) }
                continue
            }
            let late = activity.heard - reading.asked >= timing.reading
            guard let needed = reading.quietNeeded ?? (late ? timing.unsure : nil),
                  pause.quiet >= quiet(for: needed, in: pause) else { continue }
            finish(.silence, afterSpeech: pause.quiet, words: reading.part, room: pause.enough)
            return
        }
        if activity.heard - max(lastPause, began) >= timing.unbroken || activity.heard - began >= timing.longest {
            finish(.endless, afterSpeech: pauses.first?.quiet ?? 0, words: words(upTo: activity.heard))
        }
    }

    /// What the words ask for or what the room does, whichever is longer. Words that break off
    /// ask for both: the person may only have gone on softer.
    private func quiet(for words: TimeInterval, in pause: SpeechActivity.Pause) -> TimeInterval {
        words >= timing.unfinished ? words + pause.enough : max(words, pause.enough)
    }

    private static func same(_ one: TimeInterval, _ other: TimeInterval) -> Bool { abs(one - other) < sameEnd }

    /// From just before the person began to just after `end`.
    private func words(upTo end: TimeInterval) -> Range<TimeInterval> {
        let start = knowsPerson ? max(0, (activity.began ?? 0) - Self.leadIn) : 0
        return start..<max(start, min(end + Self.tail, activity.heard))
    }

    private func read(upTo end: TimeInterval) {
        let part = words(upTo: end)
        readings.append(.init(end: end, part: part, asked: activity.heard))
        if readings.count > 8 { readings.removeFirst() }
        running = (end, Task { [weak self, judge, judged, transcribe] in
            let text = try? await transcribe(part)
            guard let self, !Task.isCancelled else { return }
            let ending = text.map(RequestEnding.init) ?? .unsure
            guard ending != .nothing else {
                activity.forget(upTo: end)
                readings = []
                running = nil
                evaluate()
                return
            }
            readings[readings.count - 1].quietNeeded = judged ? timing.unfinished : wait(after: ending)
            if judged, let text {
                let verdict = await judge.verdict(on: text)
                guard !Task.isCancelled else { return }
                if verdict == .send {
                    finish(.judged, afterSpeech: activity.heard - end, words: part)
                    return
                }
            }
            running = nil
            evaluate()
        })
        onPause()
    }

    private func wait(after ending: RequestEnding) -> TimeInterval {
        switch ending {
        case .question: timing.question
        case .statement: timing.statement
        case .unfinished: timing.unfinished
        case .unsure, .nothing: timing.unsure
        }
    }

    private func finish(_ reason: LiveTurnEnd.Reason, afterSpeech: TimeInterval, words: Range<TimeInterval>? = nil,
                        room: TimeInterval? = nil) {
        guard !ended else { return }
        cancel()
        onEnd(.init(reason: reason, afterSpeech: afterSpeech, words: words, person: person, room: room))
    }
}
