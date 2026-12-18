// End-of-turn judge on Apple's on-device model (FoundationModels).
//
// For each transcript in cases.json:
//   new session (instructions) ─▶ prewarm ─▶ 0.4 s "user still talking"
//   ─▶ t0 ─▶ respond(transcript) ─▶ t1    latency = t1 - t0
// The answer is one word, SEND or WAIT, read with greedy sampling.
//
// Usage: ./judge cases.json out.json [--no-prewarm] [--instructions file]

import Foundation
import FoundationModels

struct Case: Codable { let id, text, label, kind, size, style: String; let words: Int }
struct Result: Codable {
    let id, text, label, kind, size, style: String
    let words: Int
    let answer, raw: String
    let ms: Double
    let correct: Bool
}

let defaultInstructions = """
You judge whether a person talking to a voice assistant has finished speaking. \
You get the live transcript at a moment when they paused. \
Answer SEND if what they said is a complete request, question or statement the assistant can answer now. \
Answer WAIT if they are probably in the middle of a thought: the sentence is cut off, it ends on a word like \
"and", "the", "to", "or", "because", a filler like "um" or "so", or they announced more is coming. \
Answer with exactly one word: SEND or WAIT.
"""

let args = CommandLine.arguments
// Optional: --instructions <file> replaces the default instructions.
let instructions: String = {
    if let i = args.firstIndex(of: "--instructions"), i + 1 < args.count,
       let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) { return text }
    return defaultInstructions
}()
let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let prewarm = !args.contains("--no-prewarm")
let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 4)

var results: [Result] = []
for c in cases {
    let session = LanguageModelSession(instructions: instructions)
    if prewarm {
        session.prewarm()
        try await Task.sleep(for: .milliseconds(400))
    }
    let t0 = ContinuousClock.now
    var raw = ""
    do {
        raw = try await session.respond(to: "Transcript: \"\(c.text)\"", options: options).content
    } catch {
        raw = "ERROR: \(error)"
    }
    let elapsed = ContinuousClock.now - t0
    let millis = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    let upper = raw.uppercased()
    let answer = upper.contains("WAIT") ? "WAIT" : upper.contains("SEND") ? "SEND" : "?"
    let r = Result(id: c.id, text: c.text, label: c.label, kind: c.kind, size: c.size, style: c.style,
                   words: c.words, answer: answer, raw: raw, ms: millis, correct: answer == c.label)
    results.append(r)
    print(String(format: "%@ %5.0f ms  %@ (want %@)  %@", r.correct ? "ok " : "XX ", r.ms, r.answer, r.label,
                 String(c.text.prefix(70))))
}
let enc = JSONEncoder(); enc.outputFormatting = .prettyPrinted
try enc.encode(results).write(to: URL(fileURLWithPath: args[2]))
