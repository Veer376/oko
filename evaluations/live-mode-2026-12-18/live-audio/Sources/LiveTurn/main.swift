// The joined live turn, timed in one process at real-time speed:
//
//   mic audio (20 ms chunks) ─▶ Parakeet EOU 120M ─▶ live text (new words every 80 ms decode)
//        no new words for `pause` s ─▶ Apple on-device judge (SEND / WAIT) on that text
//              SEND, and no new words meanwhile ─▶ "sent"
//              WAIT ─▶ keep listening; new words restart the pause clock
//        still silent `fallback` s after the last word ─▶ "sent" anyway
//   --no-judge sends at the pause itself (baseline: plain silence timeout).
//
// Every time is in seconds from the clip's own start; the clip's real speech end is in the manifest.
// Usage: LiveTurn manifest.json out.json [--pause 0.3] [--fallback 2.0] [--no-judge] [--instructions file]

import FluidAudio
import Foundation
import FoundationModels
import TestAudio

let defaultInstructions = """
You judge whether a person talking to a voice assistant has finished speaking. \
You get the live transcript at a moment when they paused. \
Answer SEND if what they said is a complete request, question or statement the assistant can answer now. \
Answer WAIT if they are probably in the middle of a thought: the sentence is cut off, it ends on a word like \
"and", "the", "to", "or", "because", a filler like "um" or "so", or they announced more is coming. \
Answer with exactly one word: SEND or WAIT.
"""

struct Judgement: Codable { let text: String; let askedAt: Double; let answeredAt: Double; let answer: String; let stale: Bool }
struct TurnResult: Codable {
    let file: String; let text: String; let speechEnd: Double; let midPause: Double?
    let lastWordAt: Double?; let sentAt: Double?; let sentBy: String; let sentText: String
    let judgements: [Judgement]
}

/// Live state shared by the feed loop, the transcriber callback and the judge task.
final class Turn: @unchecked Sendable {
    private let lock = NSLock()
    let start: ContinuousClock.Instant
    private(set) var text = ""
    private(set) var version = 0
    private(set) var lastWordAt: Double?
    var judgedVersion = -1          // version last sent to the judge
    var waitVersion = -1            // version the judge said WAIT to
    var judging = false
    var sentAt: Double?
    var sentBy = "never"
    var sentText = ""
    var judgements: [Judgement] = []
    init(start: ContinuousClock.Instant) { self.start = start }
    func now() -> Double { seconds(since: start) }
    func locked<T>(_ body: (Turn) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
    func newText(_ t: String) {
        locked { s in
            guard t != s.text else { return }
            s.text = t; s.version += 1; s.lastWordAt = s.now()
        }
    }
}

let args = CommandLine.arguments
let (root, clips) = try loadManifest(args[1], set: "utterance")
func flag(_ name: String) -> Double? { args.firstIndex(of: name).map { Double(args[$0 + 1])! } }
let pause = flag("--pause") ?? 0.3
let fallback = flag("--fallback") ?? 2.0
let useJudge = !args.contains("--no-judge")
let instructions = args.firstIndex(of: "--instructions").flatMap { try? String(contentsOfFile: args[$0 + 1], encoding: .utf8) } ?? defaultInstructions
let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 4)
let lead = 0.5, tail = 2.5

let asr = StreamingEouAsrManager(chunkSize: .ms160, eouDebounceMs: 100_000)
try await asr.loadModels()
// Wake the on-device model once so the first clip doesn't pay the load.
_ = try? await LanguageModelSession(instructions: instructions).respond(to: "Transcript: \"hello\"", options: options)

var results: [TurnResult] = []
for clip in clips {
    let samples = [Float](repeating: 0, count: Int(lead * sampleRate))
        + (try loadSamples(root.appendingPathComponent(clip.file)))
        + [Float](repeating: 0, count: Int(tail * sampleRate))
    await asr.reset()
    let feedStart = ContinuousClock.now
    let turn = Turn(start: feedStart + .milliseconds(Int(lead * 1000)))
    await asr.setPartialCallback { turn.newText($0) }

    try await feed(samples, chunkSeconds: 0.02, realtime: true, start: feedStart) { chunk, _ in
        _ = try await asr.process(audioBuffer: pcmBuffer(chunk))
        let now = turn.now()
        // Decide what this moment calls for, under the lock; act on it outside.
        enum Step { case none, send(String, String), judge(String, Int) }
        let step: Step = turn.locked { s in
            guard s.sentAt == nil, let last = s.lastWordAt, !s.text.isEmpty else { return .none }
            let silent = now - last
            if silent >= fallback { return .send(s.text, "fallback") }
            guard silent >= pause else { return .none }
            if !useJudge { return .send(s.text, "pause") }
            if !s.judging && s.judgedVersion != s.version {
                s.judging = true; s.judgedVersion = s.version
                return .judge(s.text, s.version)
            }
            return .none
        }
        switch step {
        case .none: break
        case let .send(text, by):
            turn.locked { s in if s.sentAt == nil { s.sentAt = now; s.sentBy = by; s.sentText = text } }
        case let .judge(text, version):
            Task {
                let asked = turn.now()
                let raw = (try? await LanguageModelSession(instructions: instructions)
                    .respond(to: "Transcript: \"\(text)\"", options: options).content) ?? "?"
                let answer = raw.uppercased().contains("WAIT") ? "WAIT" : "SEND"
                turn.locked { s in
                    let answered = s.now()
                    let stale = s.version != version
                    s.judgements.append(Judgement(text: text, askedAt: asked, answeredAt: answered, answer: answer, stale: stale))
                    s.judging = false
                    guard !stale, s.sentAt == nil else { return }
                    if answer == "SEND" { s.sentAt = answered; s.sentBy = "judge"; s.sentText = text }
                    else { s.waitVersion = version }
                }
            }
        }
    }
    try await Task.sleep(for: .milliseconds(600))   // let a last judge call land
    let r = turn.locked { s in
        TurnResult(file: clip.file, text: clip.text, speechEnd: clip.speech_end, midPause: clip.mid_pause,
                   lastWordAt: s.lastWordAt, sentAt: s.sentAt, sentBy: s.sentBy, sentText: s.sentText, judgements: s.judgements)
    }
    results.append(r)
    let lag = r.sentAt.map { String(format: "%+.2f s", $0 - clip.speech_end) } ?? "never"
    print("\(clip.file.split(separator: "/").last!): sent \(lag) after speech end, by \(r.sentBy): \(r.sentText)")
}
try writeJSON(results, to: args[2])
