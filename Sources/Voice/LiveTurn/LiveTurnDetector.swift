import Foundation

/// Why a hands-free turn ended, and how long after the last speech that was decided.
struct LiveTurnEnd: Sendable, Equatable {
    enum Reason: Sendable, Equatable {
        /// The judge heard a finished request at a pause.
        case judged
        /// The silence ran long enough to send without a verdict.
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
///   speech … pause ≥ 0.3 s ──► transcript of all audio so far ──► judge
///                                                                  ├─ SEND, no speech since ─► end (judged)
///                                                                  └─ WAIT / no verdict ─────► keep listening
///   silence ≥ 2 s after speech ────────────────────────────────────────────────────────────► end (silence)
///   no judge on this Mac: silence ≥ 1.2 s ─────────────────────────────────────────────────► end (silence)
///   8 s heard and under 0.25 s of it speech ───────────────────────────────────────────────► end (nothing said)
///
/// A verdict that returns after the person spoke again is stale and ignored; the next pause
/// asks again. Times are audio time, so a slow verdict never shortens a pause.
@MainActor
final class LiveTurnDetector {
    struct Timing: Sendable, Equatable {
        var pause: TimeInterval = 0.3
        var fallback: TimeInterval = 2.0
        var unjudgedPause: TimeInterval = 1.2
        var minimumSpeech: TimeInterval = 0.25
        var nothingSaid: TimeInterval = 8
    }

    private let timing: Timing
    private let judge: any TurnJudging
    private let judged: Bool
    private let transcribe: @MainActor () async throws -> String
    private let onEnd: @MainActor (LiveTurnEnd) -> Void
    private var activity = SpeechActivity()
    private var check: Task<Void, Never>?
    /// The last speech time the running check was asked about.
    private var checkedSpeech: TimeInterval?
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
        check?.cancel()
        check = nil
    }

    private func evaluate() {
        guard let last = activity.lastSpeech, let silence = activity.silence,
              activity.speech >= timing.minimumSpeech else {
            if activity.heard >= timing.nothingSaid { finish(.nothingSaid, afterSpeech: activity.silence ?? 0) }
            return
        }
        if let checked = checkedSpeech, checked != last {
            // They spoke again: the running check judges words that are no longer the end.
            check?.cancel(); check = nil; checkedSpeech = nil
        }
        guard judged else {
            if silence >= timing.unjudgedPause { finish(.silence, afterSpeech: silence) }
            return
        }
        if silence >= timing.fallback { finish(.silence, afterSpeech: silence); return }
        guard silence >= timing.pause, checkedSpeech == nil else { return }
        checkedSpeech = last
        check = Task { [weak self, judge, transcribe] in
            guard let text = try? await transcribe(), !Task.isCancelled else { return }
            let verdict = await judge.verdict(on: text)
            guard let self, !Task.isCancelled, !self.ended, self.activity.lastSpeech == last, verdict == .send else { return }
            self.finish(.judged, afterSpeech: self.activity.silence ?? 0)
        }
    }

    private func finish(_ reason: LiveTurnEnd.Reason, afterSpeech: TimeInterval) {
        guard !ended else { return }
        cancel()
        onEnd(.init(reason: reason, afterSpeech: afterSpeech))
    }
}
