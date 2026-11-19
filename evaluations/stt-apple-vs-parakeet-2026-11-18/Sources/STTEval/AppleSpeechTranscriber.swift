import AVFoundation
import Foundation
import Speech

/// One `SpeechAnalyzer` per recording, fed the same 200 ms chunks and finalized
/// at release. `.processLifetime` retention keeps the model loaded between
/// presses, as an app-lifetime provider would.
public actor AppleSpeechTranscriber: StreamingTranscriber {
    public enum Module: String, Sendable { case speech, dictation }
    /// The analyzer's inference runs in this per-client XPC service.
    public static let serviceName = "localspeechrecognition"

    public nonisolated let arm: String
    private let module: Module
    private let locale: Locale
    private let variant: String
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<String, Error>?
    private var baseline: Set<pid_t>?
    private var service: [pid_t] = []

    /// `variant`: "" is the push-to-talk candidate (live partials); "final" drops
    /// partials; "fast" adds `.fastResults` (speech); "short" drops partials (dictation).
    public init(arm: String, module: Module, locale: Locale, variant: String) {
        self.arm = arm
        self.module = module
        self.locale = locale
        self.variant = variant
    }

    public func prepare() async throws {
        if baseline == nil { baseline = Set(ProcessUsage.pids(named: Self.serviceName)) }
        let modules = [makeModule().module]
        guard await AssetInventory.status(forModules: modules) != .installed else { return }
        // Returns nil when the assets are already on this Mac; it also reserves the locale.
        // Never download here: a missing asset is a finding, not a setup step.
        if try await AssetInventory.assetInstallationRequest(supporting: modules) != nil {
            throw ProbeError.assetsNotInstalled(arm)
        }
    }

    public func begin(onText: @escaping @Sendable (String) -> Void) async throws {
        let transcriber = makeModule()
        let analyzer = SpeechAnalyzer(modules: [transcriber.module],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        try await analyzer.prepareToAnalyze(in: Self.format())
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        results = transcriber.collect(onText: onText)
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        input = continuation
    }

    public func send(_ samples: ArraySlice<Int16>) throws {
        guard let input, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format(),
                                                       frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData?[0] else { throw ProbeError.notStarted }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        input.yield(AnalyzerInput(buffer: buffer))
    }

    public func finish() async throws -> String {
        input?.finish()
        input = nil
        defer { analyzer = nil; results = nil }
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        return try await results?.value ?? ""
    }

    public func inferenceProcesses() -> [pid_t] {
        let running = ProcessUsage.pids(named: Self.serviceName)
        if service.isEmpty || !service.allSatisfy(running.contains) {
            let mine = Set(running).subtracting(baseline ?? [])
            // If no new instance appeared, an existing one served us; sample them all.
            service = mine.isEmpty ? running : Array(mine).sorted()
        }
        return service
    }

    public func close() async {
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }

    /// Both modules list 16 kHz mono Int16 first among compatible formats: Oko's PCM as is.
    private static func format() -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(PCMClip.sampleRate),
                      channels: 1, interleaved: true)!
    }

    private func makeModule() -> AppleModule {
        switch (module, variant) {
        case (.speech, "final"): .speech(SpeechTranscriber(locale: locale, preset: .transcription))
        case (.speech, "fast"): .speech(SpeechTranscriber(locale: locale, preset: .progressiveTranscription))
        case (.speech, _): .speech(SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                                     reportingOptions: [.volatileResults], attributeOptions: []))
        case (.dictation, "short"): .dictation(DictationTranscriber(locale: locale, preset: .shortDictation))
        case (.dictation, _): .dictation(DictationTranscriber(locale: locale, preset: .progressiveShortDictation))
        }
    }
}

private enum AppleModule {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    var module: any SpeechModule {
        switch self {
        case .speech(let transcriber): transcriber
        case .dictation(let transcriber): transcriber
        }
    }

    func collect(onText: @escaping @Sendable (String) -> Void) -> Task<String, Error> {
        switch self {
        case .speech(let transcriber):
            let results = transcriber.results
            return Task {
                var transcript = TranscriptAssembly()
                for try await result in results {
                    transcript.add(String(result.text.characters), isFinal: result.isFinal)
                    if !transcript.text.isEmpty { onText(transcript.text) }
                }
                return transcript.text
            }
        case .dictation(let transcriber):
            let results = transcriber.results
            return Task {
                var transcript = TranscriptAssembly()
                for try await result in results {
                    transcript.add(String(result.text.characters), isFinal: result.isFinal)
                    if !transcript.text.isEmpty { onText(transcript.text) }
                }
                return transcript.text
            }
        }
    }
}
