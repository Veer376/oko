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

    func testStartsOffOnANewMacAndStaysOnWhereAPhoneWasAlreadySetUp() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("oko-handoff-test-\(UUID().uuidString)")
        let cfgURL = tmpDir.appendingPathComponent("handoff.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fresh = IPhoneHandoffConfig.loadOrCreate(url: cfgURL, port: 48721, hostName: "TestMac")
        XCTAssertFalse(fresh.enabled, "Nothing listens until the user turns it on")
        let on = IPhoneHandoffConfig.setEnabled(true, in: fresh, url: cfgURL)
        XCTAssertTrue(IPhoneHandoffConfig.loadOrCreate(url: cfgURL, port: 48721, hostName: "TestMac").enabled, "The switch is saved")
        XCTAssertEqual(on.token, fresh.token)
        XCTAssertFalse(IPhoneHandoffConfig.regenerate(url: cfgURL, port: 48721, hostName: "TestMac", enabled: false).enabled,
                       "A new token does not turn it on")

        // A settings file written before the switch existed: that Mac already has a phone set up.
        let earlier = #"{"bonjourHost":"TestMac.local","endpoint":"http://TestMac.local:48721/handoff/screenshot","healthEndpoint":"http://TestMac.local:48721/handoff/health","port":48721,"token":"0123456789abcdef0123456789abcdef"}"#
        try Data(earlier.utf8).write(to: cfgURL)
        let kept = IPhoneHandoffConfig.loadOrCreate(url: cfgURL, port: 48721, hostName: "TestMac")
        XCTAssertTrue(kept.enabled)
        XCTAssertEqual(kept.token, "0123456789abcdef0123456789abcdef")
    }

    func testOnlyCallersOnALocalNetworkAreAnswered() {
        func peer(_ address: String) -> NWEndpoint { .hostPort(host: NWEndpoint.Host(address), port: 50000) }
        for local in ["192.168.1.20", "10.0.0.5", "172.20.10.2", "172.31.255.1", "169.254.10.1", "127.0.0.1",
                      "100.64.0.1", "100.101.102.103", "::1", "fe80::1c2d:3e4f:5a6b:7c8d", "fd7a:115c:a1e0::1", "::ffff:192.168.1.20"] {
            XCTAssertTrue(IPhoneHandoffHTTP.isLocalPeer(peer(local)), local)
        }
        for outside in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "192.169.1.1", "2001:db8::1", "2a00:1450:4001::200e",
                        "::ffff:8.8.8.8", "example.com"] {
            XCTAssertFalse(IPhoneHandoffHTTP.isLocalPeer(peer(outside)), outside)
        }
    }
}
