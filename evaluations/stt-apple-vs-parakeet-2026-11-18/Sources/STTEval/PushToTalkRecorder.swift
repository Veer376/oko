import AVFoundation
import Foundation

/// A line of the recording script: what to say and the terms scored separately.
public struct Prompt: Sendable {
    public let id: String
    public let text: String
    public let terms: String

    /// Tab-separated `id`, `text`, `terms` with a header row.
    public static func read(_ url: URL) throws -> [Prompt] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").dropFirst().compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2, !fields[0].isEmpty else { return nil }
            return Prompt(id: fields[0], text: fields[1], terms: fields.count > 2 ? fields[2] : "")
        }
    }
}

/// Records the evaluation corpus the way a held shortcut does: Return starts a clip,
/// Return ends it. Audio is converted with AVAudioConverter to 16 kHz mono Float32
/// (prime method none, as Oko's capture worker does), then quantized like Oko.
/// The person runs this themselves; it is never started by an agent.
public final class PushToTalkRecorder {
    private let engine = AVAudioEngine()
    private let sink = CaptureSink()

    public init() {}

    public func run(prompts: [Prompt], into directory: URL) async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw ProbeError.microphone("access denied") }
        default: throw ProbeError.microphone("access denied; allow this terminal in System Settings › Privacy › Microphone")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ProbeError.microphone("no input device") }
        input.installTap(onBus: 0, bufferSize: 1_024, format: format, block: CaptureSink.tap(sink))
        engine.prepare()
        try engine.start()
        defer { engine.stop(); input.removeTap(onBus: 0) }
        let device = AVCaptureDevice.default(for: .audio)?.localizedName ?? "default input"
        let info = "\(device), \(format.sampleRate) Hz, \(format.channelCount) ch, \(Date.now.ISO8601Format())\n"
        try info.write(to: directory.appendingPathComponent("recording-info.txt"), atomically: true, encoding: .utf8)
        print("Microphone: \(info)Speak each line the way you talk to Oko.")

        var index = 0
        while index < prompts.count {
            let prompt = prompts[index]
            print("\n[\(index + 1)/\(prompts.count)] \(prompt.id)  “\(prompt.text)”")
            ask("  Return: start · s: skip · q: quit")
            let command = readLine()?.lowercased() ?? "q"
            if command == "q" { break }
            if command == "s" { index += 1; continue }
            sink.start()
            ask("  ● recording… Return: stop")
            _ = readLine()
            let samples = try Self.convert(sink.stop(), from: format)
            guard samples.count >= PCMClip.sampleRate * 3 / 10 else {
                print("  Too short (Oko ignores clips under 0.3 s). Again.")
                continue
            }
            let peak = samples.map { abs(Float($0)) }.max() ?? 0
            ask(String(format: "  %.1f s, peak %.0f dBFS. Return: keep · r: redo",
                       Double(samples.count) / Double(PCMClip.sampleRate), 20 * log10(max(peak, 1) / 32_767)))
            if readLine()?.lowercased() == "r" { continue }
            try PCMClip.wav(samples[...]).write(to: directory.appendingPathComponent("\(prompt.id).wav"), options: .atomic)
            try Self.saveReference(prompt, in: directory)
            index += 1
        }
        print("\nSaved clips and references.tsv in \(directory.path). Edit a reference there if you said something different.")
    }

    /// Converts captured device buffers in order, then drains the converter tail.
    public static func convert(_ buffers: [AVAudioPCMBuffer], from format: AVAudioFormat) throws -> [Int16] {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(PCMClip.sampleRate),
                                       channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: mono) else { throw ProbeError.microphone("no converter") }
        converter.primeMethod = .none
        var queue = buffers[...]
        var output: [Float] = []
        while true {
            guard let chunk = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 8_192) else { break }
            var error: NSError?
            let status = converter.convert(to: chunk, error: &error) { _, state in
                guard let next = queue.popFirst() else {
                    state.pointee = .endOfStream
                    return nil
                }
                state.pointee = .haveData
                return next
            }
            if let error { throw error }
            if let channel = chunk.floatChannelData?[0] {
                output.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(chunk.frameLength)))
            }
            if status != .haveData { break }
        }
        return PCMClip.quantize(output)
    }

    /// A prompt without a newline must be flushed before `readLine` blocks.
    private func ask(_ text: String) {
        print(text, terminator: " ")
        fflush(stdout)
    }

    private static func saveReference(_ prompt: Prompt, in directory: URL) throws {
        let file = directory.appendingPathComponent("references.tsv")
        var rows = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").map(String.init)
            ?? ["id\ttext\tterms"]
        rows.removeAll { $0.hasPrefix(prompt.id + "\t") }
        rows.append([prompt.id, prompt.text, prompt.terms].joined(separator: "\t"))
        try (rows.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Buffers copied from the input tap while a clip is being recorded. Each buffer
/// is a fresh copy owned by the sink until `stop` hands the list to the caller.
final class CaptureSink: @unchecked Sendable {
    private let lock = NSLock()
    private var recording = false
    private var buffers: [AVAudioPCMBuffer] = []

    func start() {
        lock.withLock { recording = true; buffers = [] }
    }

    func stop() -> [AVAudioPCMBuffer] {
        lock.withLock {
            defer { recording = false; buffers = [] }
            return buffers
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { if recording { buffers.append(buffer) } }
    }

    /// Nonisolated so the tap never inherits an actor; it only copies and appends.
    nonisolated static func tap(_ sink: CaptureSink) -> AVAudioNodeTapBlock {
        { @Sendable buffer, _ in
            guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return }
            copy.frameLength = buffer.frameLength
            let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
            let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for index in 0..<min(source.count, target.count) {
                guard let from = source[index].mData, let to = target[index].mData else { continue }
                memcpy(to, from, Int(min(source[index].mDataByteSize, target[index].mDataByteSize)))
            }
            sink.append(copy)
        }
    }
}
