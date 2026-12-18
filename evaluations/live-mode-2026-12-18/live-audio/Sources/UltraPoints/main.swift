// Oko's current recogniser (Parakeet Ultra, whole-clip TDT, as in Workers/Speech) run the way a
// hands-free turn would use it: at each pause point, transcribe all audio so far in one pass.
//
//   points-parakeet.json ids "clip.wav@3.40" ─▶ audio from 0 to 3.40 s (+0.3 s silence before,
//   like a mic that opened early) ─▶ Ultra ─▶ text + milliseconds ─▶ points-ultra.json
// Usage: UltraPoints manifest.json points-parakeet.json points-ultra.json <ultra model folder>

import FluidAudio
import Foundation
import TestAudio

struct Point: Codable { let id, text, label, kind, size, style: String; let words: Int; var ms: Double? }

let args = CommandLine.arguments
let (root, clips) = try loadManifest(args[1], set: "utterance")
var points = try JSONDecoder().decode([Point].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
let version = AsrModelVersion.ultra
let models = try AsrModels.loadLocal(from: URL(fileURLWithPath: args[4], isDirectory: true), version: version)
let manager = AsrManager(config: ASRConfig(tdtConfig: TdtConfig(blankId: version.blankId), encoderHiddenSize: version.encoderHiddenSize))
try await manager.loadModels(models)
func transcribe(_ audio: [Float]) async throws -> (String, Double) {
    var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
    let start = ContinuousClock.now
    let text = try await manager.transcribe(audio, decoderState: &state).text
    return (text, seconds(since: start) * 1000)
}
_ = try await transcribe([Float](repeating: 0, count: 16_000))  // warm-up, not timed

let lead = [Float](repeating: 0, count: Int(0.3 * sampleRate))
for i in points.indices {
    let parts = points[i].id.split(separator: "@")
    let file = String(parts[0]), t = Double(parts[1])!
    let clip = clips.first { $0.file.hasSuffix("/" + file) }!
    let samples = try loadSamples(root.appendingPathComponent(clip.file))
    let audio = lead + Array(samples.prefix(min(samples.count, Int(t * sampleRate))))
    let (text, ms) = try await transcribe(audio)
    points[i] = Point(id: points[i].id, text: text, label: points[i].label, kind: points[i].kind, size: points[i].size,
                      style: "ultra", words: text.split(separator: " ").count, ms: ms)
    print(String(format: "%6.0f ms  %@  %@", ms, points[i].id, text))
}
try writeJSON(points, to: args[3])
