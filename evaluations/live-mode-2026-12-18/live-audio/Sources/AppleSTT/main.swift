// Apple's on-device live transcriber (SpeechAnalyzer + SpeechTranscriber, macOS 26+).
//
//   clip ─▶ 100 ms chunks (real time) ─▶ SpeechAnalyzer ─▶ volatile results (live guesses)
//                                                       └▶ final results (settled text)
// Usage: AppleSTT manifest.json <utterance|wake> out.json [--realtime] [--context Oko]

import AVFoundation
import Foundation
import Speech
import TestAudio

let args = CommandLine.arguments
let (root, clips) = try loadManifest(args[1], set: args[2])
let realtime = args.contains("--realtime")
let contextWords: [String] = args.firstIndex(of: "--context").map { args[$0 + 1].split(separator: ",").map(String.init) } ?? []

func makeTranscriber() -> SpeechTranscriber {
    SpeechTranscriber(locale: Locale(identifier: "en-US"), transcriptionOptions: [],
                      reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
}

// Make sure the English model is installed before timing anything.
if let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber()]) {
    print("installing speech assets…"); try await request.downloadAndInstall()
}

var results: [ClipResult] = []
for clip in clips {
    let samples = try loadSamples(root.appendingPathComponent(clip.file))
    let setupStart = ContinuousClock.now
    let transcriber = makeTranscriber()
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    if !contextWords.isEmpty {
        let context = AnalysisContext()
        context.contextualStrings[.general] = contextWords
        try await analyzer.setContext(context)
    }
    let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) ?? monoFormat
    try await analyzer.prepareToAnalyze(in: format)
    let converter = AVAudioConverter(from: monoFormat, to: format)
    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    try await analyzer.start(inputSequence: stream)
    let setup = seconds(since: setupStart)

    let start = ContinuousClock.now
    let fed = FedClock()
    let collector = Task { () -> [TimedText] in
        var events: [TimedText] = []
        for try await r in transcriber.results {
            events.append(TimedText(t: seconds(since: start), audio: await fed.value,
                                    kind: r.isFinal ? "final" : "volatile", text: String(r.text.characters)))
        }
        return events
    }
    try await feed(samples, realtime: realtime, start: start) { chunk, audioEnd in
        var buffer = pcmBuffer(chunk)
        if let converter, format != monoFormat {
            let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(chunk.count) * format.sampleRate / sampleRate) + 32)!
            var given = false
            try converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return buffer
            }
            buffer = out
        }
        await fed.set(audioEnd)
        input.yield(AnalyzerInput(buffer: buffer))
    }
    let fedAll = seconds(since: start)
    input.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    let events = try await collector.value
    let transcript = events.filter { $0.kind == "final" }.map(\.text).joined()
    results.append(ClipResult(clip: clip, events: events, transcript: transcript,
                              setupSeconds: setup, finishSeconds: seconds(since: start) - fedAll))
    print("\(clip.file): \(transcript.trimmingCharacters(in: .whitespaces))")
}
try writeJSON(results, to: args[3])

actor FedClock {
    var value = 0.0
    func set(_ v: Double) { value = v }
}
