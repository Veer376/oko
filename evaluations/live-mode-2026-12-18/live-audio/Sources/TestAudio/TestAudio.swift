// Shared helpers for the live-audio tests: the clip manifest, WAV loading, and a
// clock that feeds audio at real-time speed.
//
//   manifest.json ─▶ Clip ─▶ samples [Float] 16 kHz mono ─▶ 100 ms chunks ─▶ engine
//                                                    (wall clock waits for audio time)

import AVFoundation
import Foundation

public struct Clip: Codable, Sendable {
    public let file: String
    public let set: String
    public let voice: String
    public let text: String
    public let wake: String?
    public let mid_pause: Double?
    public let duration: Double
    public let speech_start: Double
    public let speech_end: Double
}

public struct TimedText: Codable, Sendable {
    public let t: Double        // seconds since the first chunk was fed
    public let audio: Double    // seconds of audio fed at that moment
    public let kind: String     // engine-specific: volatile, final, partial, eou, ...
    public let text: String
    public init(t: Double, audio: Double, kind: String, text: String) {
        self.t = t; self.audio = audio; self.kind = kind; self.text = text
    }
}

public struct ClipResult: Codable, Sendable {
    public let clip: Clip
    public let events: [TimedText]
    public let transcript: String
    public let setupSeconds: Double
    public let finishSeconds: Double   // after the last chunk, until the engine finished
    public init(clip: Clip, events: [TimedText], transcript: String, setupSeconds: Double, finishSeconds: Double) {
        self.clip = clip; self.events = events; self.transcript = transcript
        self.setupSeconds = setupSeconds; self.finishSeconds = finishSeconds
    }
}

public func loadManifest(_ path: String, set: String) throws -> (URL, [Clip]) {
    let url = URL(fileURLWithPath: path)
    let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: url)).filter { $0.set == set }
    return (url.deletingLastPathComponent(), clips)
}

/// 16 kHz mono Float32 samples of a WAV file.
public func loadSamples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    precondition(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

public let sampleRate = 16_000.0
public let monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!

public func pcmBuffer(_ samples: ArraySlice<Float>) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: AVAudioFrameCount(samples.count))!
    b.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    return b
}

/// Feeds `samples` in chunks; with `realtime`, each chunk waits until its audio time has passed.
public func feed(_ samples: [Float], chunkSeconds: Double = 0.1, realtime: Bool, start: ContinuousClock.Instant,
                 _ body: (ArraySlice<Float>, Double) async throws -> Void) async throws {
    let step = Int(chunkSeconds * sampleRate)
    var i = 0
    while i < samples.count {
        let end = min(i + step, samples.count)
        let audioEnd = Double(end) / sampleRate
        if realtime {
            let due = start + .milliseconds(Int(audioEnd * 1000))
            if due > .now { try await Task.sleep(until: due, clock: .continuous) }
        }
        try await body(samples[i..<end], audioEnd)
        i = end
    }
}

public func seconds(since start: ContinuousClock.Instant) -> Double {
    let d = ContinuousClock.now - start
    return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
}

public func writeJSON<T: Encodable>(_ value: T, to path: String) throws {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(value).write(to: URL(fileURLWithPath: path))
}
