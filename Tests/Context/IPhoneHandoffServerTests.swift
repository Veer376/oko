import XCTest
import Network
@testable import Oko

final class IPhoneHandoffServerTests: XCTestCase {
    func testParseHeadNormalizesPathHeadersAndExpectContinue() {
        let req = Data(
            "POST /handoff/screenshot/?from=iphone HTTP/1.1\r\nHost: mac.local:48721\r\nx-oko-token: tok123\r\nExpect: 100-Continue\r\nContent-Length: 4\r\n\r\nBODY"
                .utf8
        )
        guard case .parsed(let head) = IPhoneHandoffHTTP.parseHead(req) else {
            return XCTFail("Expected parsed head")
        }
        XCTAssertEqual(head.method, "POST")
        XCTAssertEqual(head.normalizedPath, "/handoff/screenshot")
        XCTAssertEqual(head.authToken, "tok123")
        XCTAssertTrue(head.expectsContinue)
        XCTAssertEqual(head.contentLength, 4)
        XCTAssertEqual(req.subdata(in: head.bodyStartOffset..<req.count), Data("BODY".utf8))
    }

    func testParseHeadBearerFallbackAndOversizedHeaders() {
        let bearerReq = Data("POST /handoff/screenshot HTTP/1.1\nAuthorization: Bearer secret999\nContent-Length: 0\n\n".utf8)
        guard case .parsed(let head) = IPhoneHandoffHTTP.parseHead(bearerReq) else {
            return XCTFail("Expected parsed head")
        }
        XCTAssertEqual(head.authToken, "secret999")
        XCTAssertEqual(head.contentLength, 0)

        let oversized = Data(repeating: 0x41, count: IPhoneHandoffHTTP.maxHeaderBytes + 16)
        XCTAssertEqual(IPhoneHandoffHTTP.parseHead(oversized), .invalid(status: 431, code: "headers_too_large"))
    }

    func testConstantTimeEquals() {
        XCTAssertTrue(IPhoneHandoffHTTP.constantTimeEquals("deadbeef", "deadbeef"))
        XCTAssertFalse(IPhoneHandoffHTTP.constantTimeEquals("deadbeef", "deadbeee"))
        XCTAssertFalse(IPhoneHandoffHTTP.constantTimeEquals("deadbeef", "deadbee"))
    }

    func testDecodeChunkedBody() {
        let chunked = Data("4;ext=1\r\nWiki\r\n5\r\npedia\r\n0\r\nX-Trailer: ok\r\n\r\n".utf8)
        XCTAssertEqual(IPhoneHandoffHTTP.decodeChunkedBody(chunked), .complete(Data("Wikipedia".utf8)))
        XCTAssertEqual(IPhoneHandoffHTTP.decodeChunkedBody(Data("5\r\nHel".utf8)), .incomplete)
        XCTAssertEqual(
            IPhoneHandoffHTTP.decodeChunkedBody(Data("10\r\n0123456789abcdef\r\n0\r\n\r\n".utf8), maxBytes: 8),
            .payloadTooLarge
        )
    }

    func testExtractMultipartImagePayload() {
        let body = Data((
            "--my-boundary\r\nContent-Disposition: form-data; name=\"note\"\r\n\r\nhello\r\n" +
            "--my-boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"shot.jpg\"\r\nContent-Type: image/jpeg\r\n\r\nJPEGDATA\r\n" +
            "--my-boundary--\r\n"
        ).utf8)
        let extracted = IPhoneHandoffHTTP.extractImagePayload(
            body: body,
            contentType: "multipart/form-data; boundary=\"my-boundary\""
        )
        XCTAssertEqual(extracted, Data("JPEGDATA".utf8))
    }

    func testConfigPreservesTokenAndPermissions() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("oko-handoff-test-\(UUID().uuidString)")
        let cfgURL = tmpDir.appendingPathComponent("handoff.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let c1 = IPhoneHandoffConfig.loadOrCreate(url: cfgURL, port: 48721, hostName: "TestMac")
        XCTAssertEqual(c1.token.count, 64)
        XCTAssertEqual(c1.bonjourHost, "TestMac.local")
        XCTAssertEqual(c1.endpoint, "http://TestMac.local:48721/handoff/screenshot")

        let c2 = IPhoneHandoffConfig.loadOrCreate(url: cfgURL, port: 48721, hostName: "TestMac.local")
        XCTAssertEqual(c1.token, c2.token)
        let perms = (try? FileManager.default.attributesOfItem(atPath: cfgURL.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)
    }
}
