import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandUI

@MainActor
final class IslandConversationTests: XCTestCase {
    func testHeightOnlySettlesAfterLeavingAnInactiveConversationAndSlashNeverResizes() {
        var layout = IslandReadingLayout()
        layout.measure(210, cap: 296, preserve: true, commanding: false)
        layout.measure(88, cap: 296, preserve: true, commanding: false)
        XCTAssertEqual(layout.held, 210)
        layout.measure(600, cap: 296, preserve: true, commanding: true)
        XCTAssertEqual(layout.held, 210)
        layout.measure(600, cap: 296, preserve: true, commanding: false)
        XCTAssertEqual(layout.held, 296)
        layout.measure(88, cap: 296, preserve: false, commanding: false)
        XCTAssertEqual(layout.held, IslandLayout.minimumReaderHeight)
    }
    func testCommandRankingSelectionAndExactLastAnswerRouting() throws {
        XCTAssertEqual(IslandCommand.matching("co").first, .copy)
        XCTAssertEqual(IslandCommand.matching("s").prefix(3), [.speak, .stop, .settings])
        XCTAssertTrue(IslandCommand.matching("missing").isEmpty)
        var effects: [IslandHostAction] = []
        let controller = IslandController(eventSource: ConversationFixtureSource()) { effects.append($0) }
        controller.start(observeDesktop: false)
        defer { controller.stop() }
        controller.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 1, phase: .working,
            canStop: true, canNavigate: false, conversationID: "chat", messages: [
                .init(id: "a1", kind: .assistant, text: "Older", canSpeak: true),
                .init(id: "a2", kind: .assistant, text: "Latest", canSpeak: false)]))))
        controller.setCommandText("/co"); controller.runSelectedCommand()
        XCTAssertEqual(effects, [.clearNotchCommand, .copyResponse(messageID: "a2")])
        controller.setCommandText("/speak"); controller.runSelectedCommand()
        XCTAssertEqual(effects.count, 2, "Streaming answers cannot be spoken")
        controller.setCommandText("/new"); controller.runSelectedCommand()
        XCTAssertEqual(effects.count, 2, "Active work retains its conversation owner")
        controller.setCommandText("/no-match"); controller.moveCommand(1); controller.runSelectedCommand()
        XCTAssertNil(controller.selectedCommand)
        controller.setCommandText("/stop"); controller.runSelectedCommand()
        XCTAssertEqual(effects.suffix(2), [.clearNotchCommand, .stop])
    }
    func testNativeCommandsPreserveViewportAndReaderIdentity() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let controller = IslandController(eventSource: ConversationFixtureSource(), composerContent: { _ in
            AnyView(Text("Ask, or type / for commands").font(SignatureTypography.font(size: 13))
                .foregroundStyle(.white.opacity(0.3)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).frame(height: 38)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13)))
        }) { _ in }
        controller.start(observeDesktop: false)
        defer { controller.stop() }
        controller.dispatch(.interaction(.displayChanged(.physicalNotch)))
        controller.dispatch(.agent(.snapshotChanged(.init(id: "turn1", revision: 1, phase: .completed, conversationID: "chat", messages: [
            .init(id: "u1", kind: .user, text: "What is taking up space in Downloads?"),
            .init(id: "a1", kind: .assistant, text: "Mostly installers and screenshots: 3.1 GB of old .dmg files and 214 screenshots. The rest is small.", canSpeak: true)]))))
        controller.dispatch(.interaction(.pointerEntered))
        controller.dispatch(.interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(controller.state.dwellToken))))
        let host = NSHostingView(rootView: IslandDetailCard(controller: controller).background(.black))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 240), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.close() }
        await settle(host)
        let reader = try XCTUnwrap(find(IslandReaderScrollView.self, in: host))
        let baseline = host.fittingSize.height
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("companion-notch-signature")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try save(host, to: directory.appendingPathComponent("conversation.png"))
        controller.setCommandText("/"); await settle(host)
        XCTAssertEqual(host.fittingSize.height, baseline, accuracy: 1)
        XCTAssertTrue(reader === find(IslandReaderScrollView.self, in: host))
        try save(host, to: directory.appendingPathComponent("commands.png"))
        controller.setCommandText("/copy"); await settle(host)
        XCTAssertEqual(host.fittingSize.height, baseline, accuracy: 1)
        try save(host, to: directory.appendingPathComponent("copy-command.png"))
        controller.setCommandText("")
        controller.dispatch(.agent(.snapshotChanged(.init(id: "capture2", revision: 2, phase: .listening,
            request: "Now tidy that folder", conversationID: "chat", messages: controller.state.snapshot.messages))))
        await settle(host)
        XCTAssertTrue(reader === find(IslandReaderScrollView.self, in: host))
        XCTAssertGreaterThanOrEqual(host.fittingSize.height, baseline)
        try save(host, to: directory.appendingPathComponent("follow-up.png"))
    }
    func testBundledFontsAndAllIconArtworkAreAvailable() {
        XCTAssertEqual(SignatureTypography.native(size: 13).familyName, "Geist")
        XCTAssertEqual(SignatureTypography.native(size: 12, mono: true).familyName, "Geist Mono")
        for icon in SignatureIcon.Name.allCases {
            let parts = SignatureIcon.artwork(icon)
            XCTAssertFalse(parts.isEmpty)
            for part in parts { XCTAssertFalse(part.path.isEmpty); XCTAssertTrue(part.path.boundingRect.width.isFinite) }
        }
    }
    func testIconMotionSeparatesSearchPhasesAndHonorsReducedMotion() throws {
        let handle = try XCTUnwrap(SignatureIcon.motion(.search, part: 1))
        let glass = try XCTUnwrap(SignatureIcon.motion(.search, part: 2))
        XCTAssertEqual(handle.sample(1).angle, 0)
        XCTAssertNotEqual(glass.sample(1).x, 0)
        XCTAssertNotEqual(handle.sample(3.2).angle, 0)
        XCTAssertEqual(glass.sample(3.2).x, 0)
        let arrow = try XCTUnwrap(SignatureIcon.motion(.pointer, part: 0))
        let stem = try XCTUnwrap(SignatureIcon.motion(.pointer, part: 1))
        XCTAssertEqual(arrow.sample(0.8), stem.sample(0.8), "The attached pointer parts click together")
        XCTAssertEqual(arrow.sample(1.85), .init(), "The click ends before the stem moves")
        XCTAssertNotEqual(stem.sample(1.85).angle, 0)
        XCTAssertEqual(SignatureIcon.motion(.scrollDown, part: 1)?.hover.y, 2.3)
        for name in SignatureIcon.Name.allCases {
            for (index, part) in SignatureIcon.artwork(name).enumerated() {
                XCTAssertEqual(SignatureIcon.pose(name, part: part, index: index, time: 1.85, live: true, engaged: true, reduced: true), .init())
                if let motion = SignatureIcon.motion(name, part: index) {
                    XCTAssertEqual(motion.sample(0), motion.sample(motion.duration))
                }
            }
        }
    }

    func testNativeIconRefinementFrames() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let names: [SignatureIcon.Name] = [.search, .pointer, .file, .tool, .skill, .scrollDown, .image, .screenshot]
        let view = VStack(spacing: 18) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 20) {
                    Text(name.rawValue).font(SignatureTypography.font(size: 12)).frame(width: 75, alignment: .leading)
                    SignatureIcon.frame(name, time: 0, live: false, engaged: false, reduced: false)
                    SignatureIcon.frame(name, time: 0, live: false, engaged: true, reduced: false)
                    SignatureIcon.frame(name, time: 0.8, live: true, engaged: false, reduced: false)
                    SignatureIcon.frame(name, time: 1.85, live: true, engaged: false, reduced: false)
                    SignatureIcon.frame(name, time: 3.2, live: true, engaged: false, reduced: false)
                }
            }
        }.padding(24).foregroundStyle(.white).background(.black)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 260), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.close() }
        await settle(host)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("notch-refine-icons.png")
        try save(host, to: url)
    }

    private func settle(_ host: NSView) async {
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(15))
        }
        if let host = host as? NSHostingView<AnyView> { host.frame.size.height = host.fittingSize.height }
    }
    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let found = view as? T { return found }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }
    private func save<V: View>(_ host: NSHostingView<V>, to url: URL) throws {
        host.frame.size = .init(width: 400, height: ceil(host.fittingSize.height)); host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
private struct ConversationFixtureSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
