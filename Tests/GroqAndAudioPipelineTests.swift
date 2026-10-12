import AVFoundation
import Foundation
import XCTest
@testable import MacVoiceCompanion

final class GroqProviderTests: XCTestCase {
    private var audio: AudioClip {
        WAVEncoding.encode(ArraySlice(repeating: 0.18, count: 16_000))
    }

    func testMultipartRequestUsesWAVAndParsesText() async throws {
        let transport = SimulatedHTTP(status: 200, data: Data(#"{"text":"  Hello world.  "}"#.utf8))
        let provider = GroqWhisperProvider(apiKey: "test-only-secret", transport: transport)
        let result = try await provider.transcribe(audio, purpose: .preview, language: nil)
        XCTAssertEqual(result, "Hello world.")
        let request = await transport.lastRequest()
        XCTAssertEqual(request?.url?.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.timeoutInterval, 10)
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer test-only-secret")
        XCTAssertTrue(request?.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data") == true)
        XCTAssertTrue(request?.httpBody?.contains(Data("RIFF".utf8)) == true)
        XCTAssertTrue(request?.httpBody?.contains(Data("whisper-large-v3-turbo".utf8)) == true)
        XCTAssertFalse(request?.httpBody?.contains(Data("name=\"language\"".utf8)) == true)
    }

    func testHTTPRateLimitAndTimeoutAreTyped() async {
        let transport = SimulatedHTTP(status: 429, data: Data(), headers: ["Retry-After": "21"])
        let provider = GroqWhisperProvider(apiKey: "dummy", transport: transport)
        do {
            _ = try await provider.transcribe(audio, purpose: .preview, language: nil)
            XCTFail("Expected rate-limit failure")
        } catch let error as TranscriptionError {
            XCTAssertEqual(error, .rateLimited(retryAfter: 21))
        } catch {
            XCTFail("Unexpected error type: \(type(of: error))")
        }
    }

    func testCloudflare403IsNetworkNotBadKey() async {
        let transport = SimulatedHTTP(status: 403, data: Data("<html>Cloudflare Error 1010</html>".utf8))
        let provider = GroqWhisperProvider(apiKey: "dummy", transport: transport)
        do {
            _ = try await provider.transcribe(audio, purpose: .final, language: nil)
            XCTFail("Expected network classification")
        } catch let error as TranscriptionError {
            XCTAssertEqual(error, .network)
        } catch {
            XCTFail("Unexpected error")
        }
    }

    func testMalformedJSONIsNotSuccess() async {
        let transport = SimulatedHTTP(status: 200, data: Data(#"{"unexpected":"value"}"#.utf8))
        let provider = GroqWhisperProvider(apiKey: "dummy", transport: transport)
        do {
            _ = try await provider.transcribe(audio, purpose: .final, language: nil)
            XCTFail("Expected bad response")
        } catch let error as TranscriptionError {
            XCTAssertEqual(error, .invalidResponse)
        } catch {
            XCTFail("Unexpected error")
        }
    }

    func testUnavailableKeyFailsBeforeNetwork() async {
        let transport = SimulatedHTTP(status: 200, data: Data(#"{"text":"hello"}"#.utf8))
        let provider = GroqWhisperProvider(apiKey: nil, transport: transport)
        do {
            _ = try await provider.transcribe(audio, purpose: .preview, language: nil)
            XCTFail("Expected missing key")
        } catch let error as TranscriptionError {
            XCTAssertEqual(error, .notConfigured)
        } catch {
            XCTFail("Unexpected error")
        }
        let request = await transport.lastRequest()
        XCTAssertNil(request)
    }

    func testLocalRateBudgetReservesFinalSlots() async throws {
        let budget = GroqRequestBudget()
        for _ in 0..<16 { try await budget.admit(.preview) }
        do {
            try await budget.admit(.preview)
            XCTFail("Expected local preview budget limit")
        } catch let error as TranscriptionError {
            if case .rateLimited = error { } else { XCTFail("Wrong error") }
        }
        for _ in 0..<3 { try await budget.admit(.final) }
        do {
            try await budget.admit(.final)
            XCTFail("Expected final budget limit")
        } catch let error as TranscriptionError {
            if case .rateLimited = error { } else { XCTFail("Wrong error") }
        }
    }
}

private actor SimulatedHTTP: TranscriptionHTTPTransport {
    let status: Int
    let result: Data
    let headers: [String: String]
    private var last: URLRequest?

    init(status: Int, data: Data, headers: [String: String] = [:]) {
        self.status = status
        self.result = data
        self.headers = headers
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        last = request
        return (
            result,
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        )
    }

    func lastRequest() -> URLRequest? { last }
}

final class AudioPipelineTests: XCTestCase {
    func testConverterReconfigurationPreservesEarlierSamples() async throws {
        guard let first = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let second = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let worker = AudioSampleWorker(format: first, onEvent: { _, _ in }) else {
            return XCTFail("Cannot create synthetic converter fixture")
        }
        func makeSamples(_ format: AVAudioFormat, count: Int) throws -> AVAudioPCMBuffer {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(count)
            ))
            buffer.frameLength = AVAudioFrameCount(count)
            let floats = try XCTUnwrap(buffer.floatChannelData?[0])
            for index in 0..<count { floats[index] = 0.27 }
            return buffer
        }
        worker.enqueue(try makeSamples(first, count: 4_800))
        let beforeClip = await worker.clip(lastSeconds: nil)
        let before = try XCTUnwrap(beforeClip)
        XCTAssertGreaterThan(before.frameCount, 1_300)
        let epoch = await worker.reconfigure(format: second)
        XCTAssertEqual(epoch, 1)
        worker.enqueue(try makeSamples(second, count: 4_410))
        let afterClip = await worker.finishClip()
        let after = try XCTUnwrap(afterClip)
        XCTAssertGreaterThan(after.frameCount, before.frameCount + 1_300,
                             "New converter must append rather than reset captured speech")
    }

    func testSupportedHardwareRatesPreserveDuration() async {
        for (rate, channels) in [(44_100.0, AVAudioChannelCount(2)), (96_000.0, AVAudioChannelCount(1))] {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)),
                  let worker = AudioSampleWorker(format: format, onEvent: { _, _ in })
            else { return XCTFail("Couldn't create \(rate) Hz fixture") }
            buffer.frameLength = AVAudioFrameCount(rate)
            for channel in 0..<Int(channels) {
                guard let pointer = buffer.floatChannelData?[channel] else {
                    return XCTFail("Missing channel samples")
                }
                for i in 0..<Int(rate) {
                    pointer[i] = 0.25 * sin(Float(i) * 2 * .pi * 370 / Float(rate))
                }
            }
            worker.enqueue(buffer)
            guard let clip = await worker.finishClip() else {
                return XCTFail("No final converted samples at \(rate)")
            }
            XCTAssertEqual(clip.duration, 1.0, accuracy: 0.015, "\(rate) Hz")
            XCTAssertGreaterThan(clip.rms, 0.04)
        }
    }

    func test48kStereoConvertsTo16kMono() async {
        guard let source = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 48_000)
        else { return XCTFail("Couldn't create synthetic audio buffer") }
        buffer.frameLength = 48_000
        for channel in 0..<2 {
            guard let samples = buffer.floatChannelData?[channel] else {
                return XCTFail("Expected float samples")
            }
            for i in 0..<48_000 {
                samples[i] = 0.22 * sin(Float(i) * 2 * .pi * 440 / 48_000)
            }
        }
        guard let worker = AudioSampleWorker(format: source, onEvent: { _, _ in }) else {
            return XCTFail("Converter initialization failed")
        }
        worker.enqueue(buffer)
        guard let clip = await worker.finishClip() else {
            return XCTFail("Converter produced no WAV")
        }
        XCTAssertGreaterThan(clip.frameCount, 15_800)
        XCTAssertLessThan(clip.frameCount, 16_200)
        XCTAssertEqual(clip.duration, 1, accuracy: 0.015)
        XCTAssertTrue(clip.isUsable)
        XCTAssertEqual(clip.wav.count, 44 + clip.frameCount * 2)
    }

    func testSmallHardwareBuffersDoNotLoseSpeechAtEveryBoundary() async {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let worker = AudioSampleWorker(format: format, onEvent: { _, _ in })
        else { return XCTFail("Couldn't create sample converter") }
        var supplied = 0
        var batch = 0
        while supplied < 48_000 {
            let frameCount = min(1_024, 48_000 - supplied)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)
            ) else { return XCTFail("Couldn't create sample buffer") }
            buffer.frameLength = AVAudioFrameCount(frameCount)
            guard let channel = buffer.floatChannelData?[0] else {
                return XCTFail("Missing float samples")
            }
            for i in 0..<frameCount {
                channel[i] = 0.20 * sin(Float(i + supplied) * 2 * .pi * 300 / 48_000)
            }
            worker.enqueue(buffer)
            supplied += frameCount
            batch += 1
            // Simulate processing time between device callbacks without
            // flooding the intentionally bounded queue in a zero-time loop.
            if batch.isMultiple(of: 8) {
                _ = await worker.clip(lastSeconds: 0.05)
            }
        }
        guard let clip = await worker.finishClip() else {
            return XCTFail("No final audio")
        }
        XCTAssertEqual(clip.duration, 1.0, accuracy: 0.025)
        XCTAssertGreaterThan(clip.rms, 0.05)
    }
}

/// AVAudioNodeTapBlock must execute on CoreAudio's realtime thread even when
/// created by @MainActor MicrophoneCapture.start. Swift 6 used to trap in
/// _dispatch_assert_queue_fail before the first buffer could be received.
private struct BackgroundTapFixture: @unchecked Sendable {
    let callback: AVAudioNodeTapBlock
    let buffer: AVAudioPCMBuffer
    let time: AVAudioTime
}

@MainActor
final class AudioTapIsolationTests: XCTestCase {
    func testReadOnlyTapCopiesAndConvertsOffMainThread() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Read-only tap requires macOS 27") }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 19_200))
        source.frameLength = 19_200
        let channel = try XCTUnwrap(source.floatChannelData?[0])
        for index in 0..<19_200 { channel[index] = 0.25 }
        let readOnly = AVReadOnlyAudioPCMBuffer(copying: source)
        // The original native buffer may be reused as soon as the callback ends.
        for index in 0..<19_200 { channel[index] = 0 }
        let worker = try XCTUnwrap(AudioSampleWorker(format: format, onEvent: { _, _ in }))
        let callback = AudioTapBridge.makeReadOnly(worker: worker)
        let time = AVAudioTime(sampleTime: 0, atRate: 48_000)
        let delivered = expectation(description: "Sendable tap works off MainActor")
        DispatchQueue.global(qos: .userInitiated).async {
            XCTAssertFalse(Thread.isMainThread)
            callback(readOnly, time)
            delivered.fulfill()
        }
        await fulfillment(of: [delivered], timeout: 5)
        let finished = await worker.finishClip()
        let clip = try XCTUnwrap(finished)
        XCTAssertEqual(clip.duration, 0.4, accuracy: 0.01)
        XCTAssertEqual(clip.rms, 0.25, accuracy: 0.01)
    }

    func testAudioTapCallbackWorksOffMainThread() async {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_288),
              let worker = AudioSampleWorker(format: format, onEvent: { _, _ in })
        else { return XCTFail("Audio fixture allocation failed") }
        buffer.frameLength = 12_288
        guard let input = buffer.floatChannelData?[0] else {
            return XCTFail("Missing input samples")
        }
        for index in 0..<Int(buffer.frameLength) {
            input[index] = 0.25 * sin(Float(index) * 2 * .pi * 240 / 48_000)
        }
        let packet = BackgroundTapFixture(
            callback: AudioTapBridge.make(worker: worker),
            buffer: buffer,
            time: AVAudioTime(sampleTime: 0, atRate: 48_000)
        )
        let delivered = expectation(description: "Realtime-style off-main callback")
        DispatchQueue.global(qos: .userInitiated).async {
            XCTAssertFalse(Thread.isMainThread)
            packet.callback(packet.buffer, packet.time)
            delivered.fulfill()
        }
        await fulfillment(of: [delivered], timeout: 5)
        guard let clip = await worker.finishClip() else {
            return XCTFail("Tap callback did not deliver PCM")
        }
        XCTAssertGreaterThan(clip.rms, 0.04)
        XCTAssertGreaterThan(clip.frameCount, 3_200)
    }
}
