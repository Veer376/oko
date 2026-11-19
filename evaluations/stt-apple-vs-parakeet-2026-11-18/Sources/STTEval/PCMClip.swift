import AVFoundation
import Foundation

/// 16 kHz mono 16-bit PCM: the format Oko's capture worker streams to its transcriber.
public struct PCMClip: Sendable {
    public static let sampleRate = 16_000
    /// Oko's capture worker publishes a frames event for every 200 ms of converted audio.
    public static let chunkFrames = sampleRate / 5

    public let id: String
    public let samples: [Int16]

    public init(id: String, samples: [Int16]) {
        self.id = id
        self.samples = samples
    }

    public var duration: Double { Double(samples.count) / Double(Self.sampleRate) }

    public static func load(_ url: URL) throws -> PCMClip {
        let name = url.lastPathComponent
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = file.processingFormat
        guard format.sampleRate == Double(sampleRate), format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
        else { throw ProbeError.unsupportedClip(name) }
        try file.read(into: buffer)
        guard let channel = buffer.int16ChannelData?[0] else { throw ProbeError.unsupportedClip(name) }
        return PCMClip(id: url.deletingPathExtension().lastPathComponent,
                       samples: Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))))
    }

    /// Capture-order chunks, as Oko enqueues them while the shortcut is held.
    public func chunks() -> [ArraySlice<Int16>] {
        stride(from: 0, to: samples.count, by: Self.chunkFrames).map {
            samples[$0..<min($0 + Self.chunkFrames, samples.count)]
        }
    }

    /// Same clamping and rounding as `WAVEncoding.encode` in Sources/Voice/Capture/AudioModels.swift.
    public static func quantize(_ samples: some Sequence<Float>) -> [Int16] {
        samples.map { Int16((max(-1, min(1, $0)) * 32_767).rounded()) }
    }

    /// Same header as `WAVEncoding.wrapPCM16`, so the helper reads what Oko writes.
    public static func wav(_ samples: ArraySlice<Int16>) -> Data {
        let bytes = samples.count * 2
        var data = Data(capacity: 44 + bytes)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + bytes))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(bytes))
        for sample in samples { append(sample) }
        return data
    }
}

public enum ProbeError: Error, CustomStringConvertible {
    case unsupportedClip(String)
    case helper(String)
    case assetsNotInstalled(String)
    case unknownArm(String)
    case notStarted
    case microphone(String)

    public var description: String {
        switch self {
        case .unsupportedClip(let name): "\(name) is not 16 kHz mono 16-bit WAV"
        case .helper(let reason): "Parakeet helper: \(reason)"
        case .assetsNotInstalled(let arm): "\(arm): speech assets are not installed; not downloading them"
        case .unknownArm(let arm): "unknown arm \(arm)"
        case .notStarted: "session not started"
        case .microphone(let reason): "microphone: \(reason)"
        }
    }
}
