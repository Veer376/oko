import Foundation
import XCTest
@testable import MacVoiceCompanion

final class ElevenLabsSpeechProviderTests: XCTestCase {
    func testRequestUsesWebSocketPCMFlashAndHeaderAuthentication() throws {
        let config = ElevenLabsSpeechConfiguration(
            apiKey: "test-key-not-real", voiceID: "JBFqnCBsd6RMkjVDRZzb",
            modelID: "eleven_flash_v2_5"
        )
        let request = try config.request()
        XCTAssertEqual(request.url?.scheme, "wss")
        XCTAssertEqual(request.url?.host, "api.elevenlabs.io")
        XCTAssertTrue(request.url!.path.hasSuffix("/JBFqnCBsd6RMkjVDRZzb/stream-input"))
        let parameters = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(parameters?.first(where: { $0.name == "output_format" })?.value, "pcm_24000")
        XCTAssertEqual(parameters?.first(where: { $0.name == "model_id" })?.value, "eleven_flash_v2_5")
        XCTAssertEqual(parameters?.first(where: { $0.name == "inactivity_timeout" })?.value, "180")
        XCTAssertEqual(request.value(forHTTPHeaderField: "xi-api-key"), "test-key-not-real")
        XCTAssertFalse(request.url!.absoluteString.contains("test-key-not-real"))
    }

    func testInvalidVoiceIDCannotInjectURLPathOrParameters() {
        let config = ElevenLabsSpeechConfiguration(
            apiKey: "test", voiceID: "../other?token=bad", modelID: "eleven_flash_v2_5"
        )
        XCTAssertThrowsError(try config.request()) { error in
            XCTAssertEqual(error as? SpeechFailure, .notConfigured)
        }
    }

    func testOutboundJSONHandlesUnicodeAndEscapedText() throws {
        let json = try ElevenLabsSpeechProvider.encode([
            "text": "Hello \"world\" नमस्ते ",
            "flush": true
        ])
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(fields["text"] as? String, "Hello \"world\" नमस्ते ")
        XCTAssertEqual(fields["flush"] as? Bool, true)
    }

    func testDecodesAudioAndFinalEventsInOrder() throws {
        let bytes = Data([0, 127, 255, 1, 3]) // fragments may split 16-bit PCM samples
        let json = try ElevenLabsSpeechProvider.encode([
            "audio": bytes.base64EncodedString(), "is_final": true
        ])
        XCTAssertEqual(try ElevenLabsFrameDecoder.decode(Data(json.utf8)),
                       [.audio(bytes), .finished])
        XCTAssertEqual(try ElevenLabsFrameDecoder.decode(Data(#"{"is_final":false}"#.utf8)), [])
    }

    func testRejectsMalformedBase64AndRemoteErrorsWithoutLeakingServerDetails() throws {
        XCTAssertThrowsError(
            try ElevenLabsFrameDecoder.decode(Data(#"{"audio":"not-base64!!"}"#.utf8))
        ) { XCTAssertEqual($0 as? SpeechFailure, .invalidAudio) }
        XCTAssertThrowsError(
            try ElevenLabsFrameDecoder.decode(Data(#"{"error":{"secret":"untrusted"}}"#.utf8))
        ) { XCTAssertEqual($0 as? SpeechFailure, .connection) }
        XCTAssertThrowsError(
            try ElevenLabsFrameDecoder.decode(Data(#"{"audio": "x""#.utf8))
        )
    }
}
