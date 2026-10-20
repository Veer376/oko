import Foundation
import CryptoKit
import MoonshineVoice

struct MoonshineConfiguration: Sendable {
    let model: URL
    var idleSeconds: Double = 30
    var loadTimeout: Double = 30
    var operationTimeout: Double = 10
    static let files = ["adapter.ort", "cross_kv.ort", "decoder_kv.ort", "encoder.ort",
                        "frontend.weights.ort", "frontend.model.ort", "streaming_config.json", "tokenizer.bin"]
    static func development() -> Self {
        let path = ProcessInfo.processInfo.environment["COMPANION_MOONSHINE_MODEL"]
            ?? NSHomeDirectory() + "/Library/Application Support/Companion/Transcription/Moonshine/medium-streaming-en/quantized_26_08_21"
        return Self(model: URL(fileURLWithPath: path))
    }
    var installed: Bool {
        FileManager.default.isReadableFile(atPath: model.appendingPathComponent("installation.json").path) && Self.files.allSatisfy {
            let path = model.appendingPathComponent($0).path
            return FileManager.default.isReadableFile(atPath: path) &&
                ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0) > 0
        }
    }
    /// Hashing is off-main and once per cold load, never in the capture callback.
    func verifyInstallation() throws {
        guard installed else { throw TranscriptionError.localModelMissing }
        let receipt = model.appendingPathComponent("installation.json")
        struct Installation: Decodable { let sdk: String; let revision: String; let sha256: [String: String] }
        do {
            let metadata = try JSONDecoder().decode(Installation.self, from: Data(contentsOf: receipt))
            guard metadata.sdk == "0.1.5", metadata.revision == "quantized_26_08_21" else { throw TranscriptionError.localModelLoad }
            for name in Self.files {
                let handle = try FileHandle(forReadingFrom: model.appendingPathComponent(name))
                defer { try? handle.close() }
                var hash = SHA256()
                while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
                let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
                guard actual == metadata.sha256[name] else { throw TranscriptionError.localModelLoad }
            }
        } catch { throw TranscriptionError.localModelLoad }
    }
}

/// Only the serial inference queue may create, call or release this boundary.
protocol MoonshineRecognizing: AnyObject {
    func start(onSnapshot: @escaping @Sendable (LiveTranscriptSnapshot) -> Void) throws
    func addPCM(_ bytes: Data) throws
    func finish() throws -> LiveTranscriptionResult
    func cancel()
}

struct MoonshineTranscript {
    struct Line: Equatable { let text: String; let complete: Bool }
    private var order = [UInt64]()
    private var lines = [UInt64: Line]()
    private var revision: UInt64 = 0
    private var failed = false
    var text: String { order.compactMap { lines[$0]?.text }.filter { !$0.isEmpty }.joined(separator: " ") }
    mutating func fail() { failed = true }
    func result(final: Bool = false) throws -> LiveTranscriptionResult {
        if failed { throw TranscriptionError.localInference }
        if final, lines.values.contains(where: { !$0.complete && !$0.text.isEmpty }) {
            throw TranscriptionError.localInference
        }
        return text.isEmpty ? .noSpeech : .transcript(text)
    }
    mutating func update(id: UInt64, text: String, complete: Bool) -> LiveTranscriptSnapshot? {
        let line = Line(text: text.trimmingCharacters(in: .whitespacesAndNewlines), complete: complete)
        guard lines[id] != line else { return nil }
        if lines[id] == nil { order.append(id) }
        lines[id] = line; revision += 1
        return .init(text: self.text, provisional: lines.values.contains { !$0.complete && !$0.text.isEmpty }, revision: revision)
    }
}

/// SDK references and listener state are confined to MoonshineInferenceQueue.
/// Use explicit streams: the SDK's cached default stream retains its transcriber.
final class NativeMoonshineRecognizer: MoonshineRecognizing {
    private let model: Transcriber
    private var stream: MoonshineVoice.Stream?
    private var transcript = MoonshineTranscript()

    init(configuration: MoonshineConfiguration) throws {
        try configuration.verifyInstallation()
        do {
            model = try Transcriber(modelPath: configuration.model.path, modelArch: .mediumStreaming,
                options: [TranscriberOption(name: "return_audio_data", value: "false"),
                          TranscriberOption(name: "identify_speakers", value: "false"),
                          TranscriberOption(name: "word_timestamps", value: "false"),
                          TranscriberOption(name: "log_api_calls", value: "false"),
                          TranscriberOption(name: "log_output_text", value: "false")])
        } catch { throw TranscriptionError.localModelLoad }
    }
    func start(onSnapshot: @escaping @Sendable (LiveTranscriptSnapshot) -> Void) throws {
        cancel(); transcript = MoonshineTranscript()
        let next = try model.createStream(updateInterval: 0.5)
        stream = next
        next.addListener { [weak self] event in
            guard let self else { return }
            if event is TranscriptError { transcript.fail(); return }
            let line = event.line
            if let snapshot = transcript.update(id: line.lineId, text: line.text, complete: line.isComplete) {
                onSnapshot(snapshot)
            }
        }
        try next.start()
    }
    func addPCM(_ bytes: Data) throws {
        guard let stream, stream.isActive(), bytes.count.isMultiple(of: 2) else { throw TranscriptionError.localInference }
        let data = [UInt8](bytes)
        let samples = stride(from: 0, to: data.count, by: 2).map {
            Float(Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8)) / 32768
        }
        if !samples.isEmpty { try stream.addAudio(samples, sampleRate: 16_000) }
        _ = try transcript.result()
    }
    func finish() throws -> LiveTranscriptionResult {
        guard let stream else { throw TranscriptionError.localInference }
        defer { cancel() }
        try stream.stop()
        // stop() catches its forced-update failure and emits TranscriptError.
        return try transcript.result(final: true)
    }
    func cancel() {
        stream?.removeAllListeners()
        // ARC invokes SDK close exactly once, on the inference queue. Never call
        // close explicitly then let its unguarded deinit call close a second time.
        stream = nil
    }
}
