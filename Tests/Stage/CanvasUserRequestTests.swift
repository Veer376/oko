// File: CanvasUserRequestTests.swift
// Offline unit tests for what a canvas may ask of the app when a person presses one of its
// controls: which questions are submitted, and which addresses reach the browser.

import XCTest
@testable import Oko

final class CanvasUserRequestTests: XCTestCase {
    private typealias Refusal = CanvasUserRequest.Refusal

    private func destination(_ address: String) -> String? {
        try? CanvasUserRequest.linkDestination(address).get().absoluteString
    }

    private func linkRefusal(_ address: String) -> Refusal? {
        if case .failure(let refusal) = CanvasUserRequest.linkDestination(address) { return refusal }
        return nil
    }

    private func askRefusal(_ text: String) -> Refusal? {
        if case .failure(let refusal) = CanvasUserRequest.askText(text) { return refusal }
        return nil
    }

    // MARK: - Links

    func testWebAddressesWithAHostAreAccepted() {
        XCTAssertEqual(destination("http://example.com"), "http://example.com")
        XCTAssertEqual(destination("https://example.com/a/b?c=1&d=2#e"), "https://example.com/a/b?c=1&d=2#e")
        XCTAssertEqual(destination("https://example.com:8443/x"), "https://example.com:8443/x")
        XCTAssertEqual(destination("http://localhost"), "http://localhost")
        XCTAssertEqual(destination("HTTPS://Example.com/"), "HTTPS://Example.com/")
    }

    func testSurroundingWhitespaceIsIgnored() {
        XCTAssertEqual(destination("  https://example.com/a\n"), "https://example.com/a")
    }

    func testOtherSchemesAreRefused() {
        for address in [
            "javascript:alert(1)",
            "JavaScript:alert(1)",
            "file:///etc/passwd",
            "file://localhost/etc/passwd",
            "mailto:someone@example.com",
            "data:text/html,<p>hi</p>",
            "ftp://example.com/file",
            "x-apple.systempreferences:com.apple.preference.security",
            "oko-canvas://app/Design/present/canvas/native.html",
        ] {
            XCTAssertEqual(linkRefusal(address), .linkScheme, address)
        }
    }

    func testAddressesWithoutASchemeAreRefused() {
        for address in ["/relative/path", "relative/path", "example.com", "www.example.com/a", "//example.com/a", "#section", "?q=1"] {
            XCTAssertEqual(linkRefusal(address), .linkScheme, address)
        }
    }

    func testWebAddressesWithoutAHostAreRefused() {
        for address in ["https://", "http://", "https:///path", "https://?q=1", "http:example.com", "https:/example.com"] {
            XCTAssertEqual(linkRefusal(address), .linkHost, address)
        }
    }

    func testAddressesCarryingASignInAreRefused() {
        for address in ["https://bank.example@other.example/", "https://user:secret@example.com/a", "http://user@example.com"] {
            XCTAssertEqual(linkRefusal(address), .linkSignIn, address)
        }
    }

    func testUnreadableAddressesAreRefused() {
        for address in ["", "   ", "\n", "https://exa mple.com", "java\nscript:alert(1)"] {
            XCTAssertEqual(linkRefusal(address), .linkUnreadable, address.debugDescription)
        }
    }

    // MARK: - Asks

    func testAskTextIsTrimmed() throws {
        XCTAssertEqual(try CanvasUserRequest.askText("  Why is it slower?\n\n").get(), "Why is it slower?")
        XCTAssertEqual(try CanvasUserRequest.askText("Line one\nline two").get(), "Line one\nline two")
    }

    func testEmptyAskIsRefused() {
        XCTAssertEqual(askRefusal(""), .askEmpty)
        XCTAssertEqual(askRefusal(" \t\n "), .askEmpty)
    }

    func testAskLongerThanTheLimitIsRefusedWhole() throws {
        let limit = CanvasUserRequest.maximumAskLength
        XCTAssertEqual(limit, 500)
        let atLimit = String(repeating: "a", count: limit)
        XCTAssertEqual(try CanvasUserRequest.askText(atLimit).get(), atLimit)
        XCTAssertEqual(askRefusal(atLimit + "a"), .askTooLong)
        XCTAssertEqual(askRefusal(String(repeating: "word ", count: 400)), .askTooLong)
    }

    func testAskLengthIsMeasuredAfterTrimming() throws {
        let atLimit = String(repeating: "a", count: CanvasUserRequest.maximumAskLength)
        XCTAssertEqual(try CanvasUserRequest.askText("   " + atLimit + "\n\n").get(), atLimit)
    }

    // MARK: - Messages from the page

    func testAskMessageIsRead() throws {
        let message: [String: Any] = ["type": "ask", "canvasId": "c1", "text": "  Show me the next step  "]
        XCTAssertEqual(try XCTUnwrap(CanvasUserRequest.read(message)).get(), .ask(canvasID: "c1", text: "Show me the next step"))
    }

    func testOpenLinkMessageIsRead() throws {
        let message: [String: Any] = ["type": "openLink", "url": "https://example.com/a"]
        XCTAssertEqual(try XCTUnwrap(CanvasUserRequest.read(message)).get(), .openLink(try XCTUnwrap(URL(string: "https://example.com/a"))))
    }

    func testRefusedMessagesSayWhy() {
        func refusal(_ message: [String: Any]) -> Refusal? {
            if case .failure(let refusal)? = CanvasUserRequest.read(message) { return refusal }
            return nil
        }
        XCTAssertEqual(refusal(["type": "ask", "canvasId": "c1", "text": "   "]), .askEmpty)
        XCTAssertEqual(refusal(["type": "ask", "canvasId": "c1", "text": String(repeating: "a", count: 501)]), .askTooLong)
        XCTAssertEqual(refusal(["type": "ask", "canvasId": "c1"]), .malformed)
        XCTAssertEqual(refusal(["type": "ask", "text": "Why?"]), .malformed)
        XCTAssertEqual(refusal(["type": "ask", "canvasId": "c1", "text": 42]), .malformed)
        XCTAssertEqual(refusal(["type": "openLink"]), .malformed)
        XCTAssertEqual(refusal(["type": "openLink", "url": ["https://example.com"]]), .malformed)
        XCTAssertEqual(refusal(["type": "openLink", "url": "javascript:alert(1)"]), .linkScheme)
        XCTAssertEqual(refusal(["type": "openLink", "url": "https:///a"]), .linkHost)
    }

    func testOtherMessagesAreNotRequests() {
        XCTAssertNil(CanvasUserRequest.read(["type": "dismiss", "id": "c1"]))
        XCTAssertNil(CanvasUserRequest.read(["type": "library", "name": "lucide"]))
        XCTAssertNil(CanvasUserRequest.read(["text": "Why?", "url": "https://example.com"]))
    }
}
