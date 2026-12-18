// FluidAudio's streaming Parakeet model with an end-of-utterance (EOU) head
// (nvidia parakeet_realtime_eou_120m, CoreML, 160 ms chunks).
//
//   clip ─▶ 100 ms chunks (real time) ─▶ manager.process ─▶ partial text every 160 ms chunk
//                                                        └▶ EOU callback (first end of turn,
//                                                           after `--debounce` ms without new words)
// Usage: ParakeetEOU manifest.json <utterance|wake> out.json [--realtime] [--debounce 0] [--lead 0.5]
// --lead puts that many seconds of silence before the clip, as a live microphone would;
// event times stay relative to the clip's own start.

import FluidAudio
import Foundation
import TestAudio

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [TimedText] = []
    var start = ContinuousClock.now
    var fed = 0.0
    func add(_ kind: String, _ text: String) {
        lock.lock(); defer { lock.unlock() }
        events.append(TimedText(t: seconds(since: start), audio: fed, kind: kind, text: text))
    }
    func take() -> [TimedText] { lock.lock(); defer { lock.unlock(); events = [] }; return events }
}

let args = CommandLine.arguments
let (root, clips) = try loadManifest(args[1], set: args[2])
let realtime = args.contains("--realtime")
let debounce = args.firstIndex(of: "--debounce").map { Int(args[$0 + 1])! } ?? 0
let lead = args.firstIndex(of: "--lead").map { Double(args[$0 + 1])! } ?? 0

let manager = StreamingEouAsrManager(chunkSize: .ms160, eouDebounceMs: debounce)
let loadStart = ContinuousClock.now
try await manager.loadModels()
print(String(format: "models loaded in %.1f s", seconds(since: loadStart)))
let recorder = Recorder()
await manager.setPartialCallback { recorder.add("partial", $0) }
await manager.setEouCallback { recorder.add("eou", $0) }

var results: [ClipResult] = []
for clip in clips {
    let samples = [Float](repeating: 0, count: Int(lead * sampleRate)) + (try loadSamples(root.appendingPathComponent(clip.file)))
    let setupStart = ContinuousClock.now
    await manager.reset()
    let setup = seconds(since: setupStart)
    let feedStart = ContinuousClock.now
    recorder.start = feedStart + .milliseconds(Int(lead * 1000))
    try await feed(samples, realtime: realtime, start: feedStart) { chunk, audioEnd in
        recorder.fed = audioEnd - lead
        _ = try await manager.process(audioBuffer: pcmBuffer(chunk))
    }
    let fedAll = seconds(since: recorder.start)
    let transcript = try await manager.finish()
    results.append(ClipResult(clip: clip, events: recorder.take(), transcript: transcript,
                              setupSeconds: setup, finishSeconds: seconds(since: recorder.start) - fedAll))
    print("\(clip.file): \(transcript)")
}
try writeJSON(results, to: args[3])
