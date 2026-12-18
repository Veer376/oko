// Silero VAD (FluidAudio CoreML, 256 ms chunks): when does it call "speech ended"?
//
//   clip (0.5 s silence before) ─▶ 4096-sample chunks ─▶ processStreamingChunk
//        ─▶ speechStart / speechEnd events, with `minSilence` of quiet needed to end
// Prints one line per clip: speech-end events vs the clip's real end, plus model time per chunk.
// Usage: SileroVAD manifest.json out.json 0.3

import FluidAudio
import Foundation
import TestAudio

struct ClipVad: Codable { let file: String; let speechEnd: Double; let midPause: Double?; let ends: [Double]; let msPerChunk: Double }

let args = CommandLine.arguments
let (root, clips) = try loadManifest(args[1], set: "utterance")
let minSilence = Double(args[3])!
let vad = try await VadManager()
let config = VadSegmentationConfig(minSilenceDuration: minSilence)
let lead = 0.5
var out: [ClipVad] = []
for clip in clips {
    let samples = [Float](repeating: 0, count: Int(lead * sampleRate)) + (try loadSamples(root.appendingPathComponent(clip.file)))
    var state = await vad.makeStreamState()
    var ends: [Double] = []
    var spent = 0.0, chunks = 0
    var i = 0
    while i + VadManager.chunkSize <= samples.count {
        let t0 = ContinuousClock.now
        let r = try await vad.processStreamingChunk(Array(samples[i..<i + VadManager.chunkSize]), state: state, config: config)
        spent += seconds(since: t0); chunks += 1
        state = r.state
        i += VadManager.chunkSize
        if let e = r.event, e.kind == .speechEnd { ends.append(Double(i) / sampleRate - lead) }  // decided once this chunk is in
    }
    out.append(ClipVad(file: clip.file, speechEnd: clip.speech_end, midPause: clip.mid_pause, ends: ends, msPerChunk: 1000 * spent / Double(chunks)))
    print(clip.file, "real end", String(format: "%.2f", clip.speech_end), "VAD ends", ends.map { String(format: "%.2f", $0) })
}
try writeJSON(out, to: args[2])
