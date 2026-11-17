import FluidAudio
import Foundation

private struct Clip: Decodable {
    let id: String
    let path: String
    let scope: String
    let scoped: [String]
    let broad: [String]
}

private struct Variant {
    let name: String
    let terms: [String]
    var conservative = false
    var minTermLength = 3
}

private struct Pass: Encodable {
    let text: String
    let addedMs: Double
    let ctcRan: Bool
    let tokenizedHints: Int
    let replacements: [String]
}

private struct Row: Encodable {
    let id: String
    let seconds: Double
    let baseline: String
    let baselineMs: Double
    let timingCount: Int
    let variants: [String: Pass]
}

private let clock = ContinuousClock()
private func ms(since start: ContinuousClock.Instant) -> Double {
    let dt = start.duration(to: clock.now).components
    return Double(dt.seconds) * 1_000 + Double(dt.attoseconds) / 1e15
}

@main
struct Probe {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 3 else { fatalError("usage: Probe ULTRA_DIR CTC_DIR MANIFEST_JSON") }
        let tdtDirectory = URL(fileURLWithPath: args[0], isDirectory: true)
        let ctcDirectory = URL(fileURLWithPath: args[1], isDirectory: true)
        let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))

        let version = AsrModelVersion.ultra
        let asrStart = clock.now
        let manager = AsrManager(config: ASRConfig(
            tdtConfig: TdtConfig(blankId: version.blankId), encoderHiddenSize: version.encoderHiddenSize))
        try await manager.loadModels(AsrModels.loadLocal(from: tdtDirectory, version: version))
        let decoderLayers = await manager.decoderLayerCount
        FileHandle.standardError.write(Data("Ultra load: \(ms(since: asrStart)) ms\n".utf8))

        let ctcStart = clock.now
        let ctc = try await CtcModels.loadDirect(from: ctcDirectory, variant: .ctc110m)
        let tokenizer = try await CtcTokenizer.load(from: ctcDirectory)
        let spotter = CtcKeywordSpotter(models: ctc, blankId: ctc.vocabulary.count)
        FileHandle.standardError.write(Data("CTC load plus initial tokenizer: \(ms(since: ctcStart)) ms\n".utf8))
        let converter = AudioConverter()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        // Warm both model paths before reporting latency. Interleave arm order afterwards.
        for (index, clip) in (Array(clips.prefix(3)) + clips).enumerated() {
            let start = clock.now
            let samples = try converter.resampleAudioFile(URL(fileURLWithPath: clip.path))
            var state = TdtDecoderState.make(decoderLayers: decoderLayers)
            let plain = try await manager.transcribe(samples, decoderState: &state)
            let elapsed = ms(since: start)
            let timings = plain.tokenTimings ?? []

            var arms = [Variant(name: "scoped", terms: clip.scoped),
                        Variant(name: "broad", terms: clip.broad),
                        Variant(name: "conservative", terms: clip.scoped, conservative: true)]
            if clip.scope == "yes-no" {
                arms.append(Variant(name: "short-card", terms: clip.scoped, minTermLength: 2))
            }
            var output: [String: Pass] = [:]
            for offset in arms.indices {
                let arm = arms[(offset + index) % arms.count]
                let addedStart = clock.now
                let terms = arm.terms.map { CustomVocabularyTerm(text: $0, ctcTokenIds: tokenizer.encode($0)) }
                precondition(terms.allSatisfy { !($0.ctcTokenIds ?? []).isEmpty })
                let vocabulary = CustomVocabularyContext(terms: terms, minTermLength: arm.minTermLength)
                let defaults = ContextBiasingConstants.rescorerConfig(forVocabSize: terms.count)
                let cbw: Float = arm.conservative ? 0 : defaults.cbw
                let similarity = max(vocabulary.minSimilarity, arm.conservative ? 0.7 : defaults.minSimilarity)

                // Same spotter and rescorer as VocabularyBoostingSession.rescore at this pin.
                // Its initializer assumes the default tokenizer directory; using these public
                // APIs keeps all benchmark assets in the supplied directory.
                var replacementText = plain.text
                var replacements: [String] = []
                var ctcRan = false
                if !timings.isEmpty {
                    let rescorer = try await VocabularyRescorer.create(
                        spotter: spotter, vocabulary: vocabulary,
                        config: arm.conservative ? .init(spotterRescueEnabled: false) : .default,
                        ctcModelDirectory: ctcDirectory)
                    if !arm.conservative || rescorer.hasCTCRescoringCandidates(
                        transcript: plain.text, tokenTimings: timings, minSimilarity: similarity) {
                        let spot = try await spotter.spotKeywordsWithLogProbs(
                            audioSamples: samples, customVocabulary: vocabulary)
                        precondition(!spot.logProbs.isEmpty, "Empty CTC features for \(clip.id)")
                        ctcRan = true
                        let scored = rescorer.ctcTokenRescore(
                            transcript: plain.text, tokenTimings: timings, logProbs: spot.logProbs,
                            frameDuration: spot.frameDuration, cbw: cbw,
                            marginSeconds: VocabularyBoostingSession.Thresholds.default.marginSeconds,
                            minSimilarity: similarity)
                        if scored.wasModified { replacementText = scored.text }
                        replacements = scored.replacements.compactMap { replacement in
                            guard replacement.shouldReplace, let to = replacement.replacementWord else { return nil }
                            return "\(replacement.originalWord) → \(to)"
                        }
                    }
                }
                output[arm.name] = Pass(text: replacementText, addedMs: ms(since: addedStart), ctcRan: ctcRan,
                                        tokenizedHints: terms.count, replacements: replacements)
            }
            guard index >= min(3, clips.count) else { continue }
            let row = Row(id: clip.id, seconds: Double(samples.count) / 16_000, baseline: plain.text,
                          baselineMs: elapsed, timingCount: timings.count, variants: output)
            FileHandle.standardOutput.write(try encoder.encode(row) + Data([0x0A]))
        }
    }
}
