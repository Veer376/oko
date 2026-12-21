import Foundation

/// Why a hands-free turn ended, and how long after the last speech that was decided.
struct LiveTurnEnd: Sendable, Equatable {
    enum Reason: Sendable, Equatable {
        /// The judge heard a finished request at a pause.
        case judged
        /// It stayed quiet for as long as the words asked for.
        case silence
        /// Nothing was said; the listening ends without a request.
        case nothingSaid
    }
    let reason: Reason
    /// Audio time from the end of the last speech to the decision.
    let afterSpeech: TimeInterval
}

/// Decides when a person talking hands-free has finished, from the audio they send it.
///
///   speech … quiet ≥ 0.3 s ──► the words so far
///     ├─ none ─► it was a noise: keep listening
///     └─ some ─► how they end sets the quiet that ends the turn
///                  question 0.6 s · statement 0.9 s · unsure 1.2 s · unfinished 2 s
///                with a judge: SEND ends the turn at once, anything else waits for 2 s
///   60 s without words ──► end (nothing said)
///
/// The waits can be short because ending a turn early costs little: the answer takes about a
/// second to be heard, and a person who goes on before then only adds to their request.
/// Speech after a reading makes it stale; the next pause is read again. Times are audio time,
/// so a slow reading never shortens a pause.
@MainActor
final class LiveTurnDetector {
    struct Timing: Sendable, Equatable {
        /// Quiet after which the words so far are read.
        var pause: TimeInterval = 0.3
        var question: TimeInterval = 0.6
        var statement: TimeInterval = 0.9
        /// Also where the words could not be read.
        var unsure: TimeInterval = 1.2
        var unfinished: TimeInterval = 2.0
        /// Less speech than this is not read.
        var minimumSpeech: TimeInterval = 0.25
        var nothingSaid: TimeInterval = 60
    }

    /// The words at the current pause: being read, or read and asking for this much quiet.
    private struct Reading {
        let lastSpeech: TimeInterval
        let task: Task<Void, Never>
        var quietNeeded: TimeInterval?
    }

    private let timing: Timing
    private let judge: any TurnJudging
    private let judged: Bool
    private let transcribe: @MainActor () async throws -> String
    private let onEnd: @MainActor (LiveTurnEnd) -> Void
    private var activity = SpeechActivity()
    /// How much of the speech heard so far turned out to hold no words.
    private var noise: TimeInterval = 0
    private var reading: Reading?
    private var ended = false

    init(timing: Timing = .init(), judge: any TurnJudging,
         transcribe: @escaping @MainActor () async throws -> String,
         onEnd: @escaping @MainActor (LiveTurnEnd) -> Void) {
        self.timing = timing
        self.judge = judge
        judged = judge.isAvailable
        self.transcribe = transcribe
        self.onEnd = onEnd
        if judged { Task { await judge.prepare() } }
    }

    /// Feeds the next microphone PCM (16 kHz mono PCM16) and decides whether the turn is over.
    func receive(_ pcm: Data) {
        guard !ended else { return }
        activity.append(pcm)
        evaluate()
    }

    func cancel() {
        ended = true
        forgetReading()
    }

    private func evaluate() {
        guard !ended else { return }
        guard let last = activity.lastSpeech, let quiet = activity.silence,
              activity.speech - noise >= timing.minimumSpeech else {
            if activity.heard >= timing.nothingSaid { finish(.nothingSaid, afterSpeech: activity.silence ?? 0) }
            return
        }
        // They spoke again: those words are no longer the end.
        if let reading, reading.lastSpeech != last { forgetReading() }
        guard quiet >= timing.pause else { return }
        guard let reading else { read(upTo: last); return }
        if let needed = reading.quietNeeded, quiet >= needed { finish(.silence, afterSpeech: quiet) }
    }

    private func read(upTo last: TimeInterval) {
        let task = Task { [weak self, judge, judged, transcribe] in
            let text = try? await transcribe()
            guard let self, !Task.isCancelled else { return }
            let ending = text.map(RequestEnding.init) ?? .unsure
            guard ending != .nothing else {
                noise = activity.speech
                forgetReading()
                return
            }
            settle(for: judged ? timing.unfinished : wait(after: ending))
            guard judged, let text, await judge.verdict(on: text) == .send, !Task.isCancelled else { return }
            finish(.judged, afterSpeech: activity.silence ?? 0)
        }
        reading = Reading(lastSpeech: last, task: task)
    }

    private func settle(for quiet: TimeInterval) {
        reading?.quietNeeded = quiet
        evaluate()
    }

    private func wait(after ending: RequestEnding) -> TimeInterval {
        switch ending {
        case .question: timing.question
        case .statement: timing.statement
        case .unfinished: timing.unfinished
        case .unsure, .nothing: timing.unsure
        }
    }

    private func forgetReading() {
        reading?.task.cancel()
        reading = nil
    }

    private func finish(_ reason: LiveTurnEnd.Reason, afterSpeech: TimeInterval) {
        guard !ended else { return }
        cancel()
        onEnd(.init(reason: reason, afterSpeech: afterSpeech))
    }
}
