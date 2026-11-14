import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandUI

@MainActor
final class SignatureCopyButtonTests: XCTestCase {
    func testOnlyTheRearCapMovesAndReducedMotionKeepsBothSheetsStill() {
        let parts = SignatureIcon.artwork(.copy)
        XCTAssertEqual(parts.count, 2, "Copy has a front sheet and rear cap, with no inner mark")
        XCTAssertFalse(parts[0].active)
        XCTAssertTrue(parts[1].active)
        XCTAssertTrue(parts.allSatisfy { !$0.filled })
        XCTAssertEqual(SignatureIcon.pose(.copy, part: parts[0], index: 0, time: 0,
            live: false, engaged: true, reduced: false), .init())
        XCTAssertEqual(SignatureIcon.pose(.copy, part: parts[1], index: 1, time: 0,
            live: false, engaged: true, reduced: false), .init(x: -1.2, y: -1.2))
        for (index, part) in parts.enumerated() {
            XCTAssertEqual(SignatureIcon.pose(.copy, part: part, index: index, time: 0,
                live: false, engaged: true, reduced: true), .init())
        }
    }

    func testNewResultsAndResetRejectOlderDeadlines() {
        var feedback = SignatureCopyFeedback()
        feedback.record(true)
        let first = feedback.generation
        feedback.record(false)
        XCTAssertEqual(feedback.result, .failed)
        XCTAssertEqual(feedback.value, "Couldn’t copy. Try again.")
        feedback.expire(first)
        XCTAssertEqual(feedback.result, .failed)
        feedback.record(true)
        let retry = feedback.generation
        XCTAssertEqual(feedback.value, "Copied")
        feedback.reset()
        feedback.expire(retry)
        XCTAssertEqual(feedback.result, .idle)
        XCTAssertTrue(feedback.value.isEmpty)
    }

    func testDraftCopyReturnsTheHostResultOnlyForAShownDraft() {
        var calls: [String] = []
        var succeeds = false
        let controller = IslandController(eventSource: CopyFixtureSource(), copyDraft: { id in
            calls.append(id); return succeeds
        }) { _ in XCTFail("Result-bearing copy must not dispatch a second write") }
        XCTAssertFalse(controller.copyDraft(messageID: "draft"))
        controller.start(observeDesktop: false)
        controller.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 1, phase: .completed,
            messages: [.init(id: "plain", kind: .assistant, text: "Answer"),
                       .init(id: "draft", kind: .assistant, text: "Draft", draft: .init(text: "Hello"))]))))
        XCTAssertFalse(controller.copyDraft(messageID: "gone"))
        XCTAssertFalse(controller.copyDraft(messageID: "plain"))
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(controller.copyDraft(messageID: "draft"))
        succeeds = true
        XCTAssertTrue(controller.copyDraft(messageID: "draft"))
        XCTAssertEqual(calls, ["draft", "draft"])
        controller.stop()
        XCTAssertFalse(controller.copyDraft(messageID: "draft"))
        XCTAssertEqual(calls.count, 2)
    }

    func testMountedButtonUsesWriteResultAndOwnsResetAcrossPayloadAndRemoval() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let fixture = CopyFixture()
        let host = NSHostingView(rootView: CopyFixtureView(fixture: fixture))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 220, height: 80),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFrontRegardless()
        defer { window.close() }
        await settle(host)
        let baseline = host.fittingSize.width
        let idle = try bitmap(host)
        try clickCopy(in: host, window: window)
        await settle(host)
        XCTAssertEqual(fixture.writes, ["  हिन्दी\n\t👁  "])
        let copied = try bitmap(host)
        XCTAssertNotEqual(copied, idle)
        XCTAssertEqual(host.fittingSize.width, baseline, accuracy: 0.1)
        try await Task.sleep(for: .milliseconds(750))
        try clickCopy(in: host, window: window)
        await settle(host)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(try bitmap(host), copied, "The first deadline cannot clear a repeated copy")
        try await Task.sleep(for: .milliseconds(950))
        await settle(host)
        XCTAssertEqual(try bitmap(host), idle)
        fixture.succeeds = false
        try clickCopy(in: host, window: window); await settle(host)
        let failed = try bitmap(host)
        XCTAssertNotEqual(failed, copied)
        XCTAssertNotEqual(failed, idle)
        fixture.text = "changed"; await settle(host)
        XCTAssertEqual(try bitmap(host), idle)
        fixture.succeeds = true
        try clickCopy(in: host, window: window); await settle(host)
        fixture.shown = false; await settle(host)
        fixture.shown = true; await settle(host)
        XCTAssertEqual(try bitmap(host), idle)
        fixture.enabled = false; await settle(host)
        let count = fixture.writes.count
        try clickCopy(in: host, window: window); await settle(host)
        XCTAssertEqual(fixture.writes.count, count, "Disabled copy must not call its host")
    }

    func testNativeLightDarkCopyFixtures() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/copy-controls")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            let fixture = CopyFixture()
            let host = NSHostingView(rootView: CopyFixtureView(fixture: fixture)
                .environment(\.colorScheme, dark ? .dark : .light))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 220, height: 80),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.orderFrontRegardless()
            defer { window.close() }
            await settle(host)
            for state in ["idle", "copied", "failed"] {
                if state != "idle" {
                    fixture.succeeds = state == "copied"
                    try clickCopy(in: host, window: window)
                    await settle(host)
                }
                let url = directory.appendingPathComponent("native-\(dark ? "dark" : "light")-\(state).png")
                try bitmap(host).write(to: url)
            }
        }
    }

    private func clickCopy(in host: NSView, window: NSWindow) throws {
        let point = host.convert(.init(x: host.bounds.maxX - 60, y: host.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
        }
    }

    private func bitmap(_ host: NSView) throws -> Data {
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private func settle(_ host: NSView) async {
        for _ in 0..<16 {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

@MainActor
private final class CopyFixture: ObservableObject {
    @Published var text = "  हिन्दी\n\t👁  "
    @Published var shown = true
    @Published var enabled = true
    var succeeds = true
    var writes: [String] = []
}

private struct CopyFixtureView: View {
    @ObservedObject var fixture: CopyFixture
    var body: some View {
        HStack(spacing: 20) {
            SignatureIcon(.copy, engaged: false)
            SignatureIcon(.copy, engaged: true)
            if fixture.shown {
                SignatureCopyButton("Copy fixture", text: fixture.text, label: "Copy", size: 26,
                                    ink: Color(nsColor: .labelColor)) {
                    fixture.writes.append(fixture.text); return fixture.succeeds
                }.disabled(!fixture.enabled)
            }
        }.font(.system(size: 12)).padding(20).frame(width: 220, height: 80)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct CopyFixtureSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
