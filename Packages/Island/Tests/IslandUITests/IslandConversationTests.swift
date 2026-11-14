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
    func testSearchShinesBeforeAndAfterTheWholeGlyphLooksAround() {
        XCTAssertEqual(SignatureIcon.artwork(.search).count, 2, "Resting artwork is only the lens and its handle")
        func live(_ time: Double) -> SignatureSearchIcon.Sample {
            SignatureSearchIcon.sample(time: time, live: true, engaged: true, reduced: false)
        }
        XCTAssertEqual(live(0.465).pose, .init())
        XCTAssertGreaterThan(live(0.465).light.opacity, 0.9)
        XCTAssertGreaterThan(live(0.655).light.x, live(0.285).light.x)
        XCTAssertLessThan(live(0.655).light.y, live(0.285).light.y)
        XCTAssertEqual(live(1.45).pose.angle, 56)
        XCTAssertEqual(live(2.50).pose.angle, -26)
        XCTAssertEqual(live(1.45).light.opacity, 0)
        XCTAssertEqual(live(2.50).light.opacity, 0)
        XCTAssertEqual(live(3.83).pose, .init())
        XCTAssertGreaterThan(live(3.83).light.opacity, 0.9)
        XCTAssertEqual(live(4.8).pose, live(0).pose)
        XCTAssertEqual(live(4.8).light, live(0).light)
    }

    func testSearchHoverIsOnePassAndReducedMotionIsStill() {
        func hover(_ time: Double) -> SignatureSearchIcon.Sample {
            SignatureSearchIcon.sample(time: time, live: false, engaged: true, reduced: false)
        }
        XCTAssertEqual(hover(0.4).pose, .init())
        XCTAssertGreaterThan(hover(0.4).light.opacity, 0.9)
        XCTAssertEqual(hover(0.76).light.opacity, 0)
        XCTAssertEqual(hover(1.5).light.opacity, 0, "Hover must not wrap into another pass")
        let idle = SignatureSearchIcon.sample(time: 0.4, live: false, engaged: false, reduced: false)
        let reduced = SignatureSearchIcon.sample(time: 1.45, live: true, engaged: true, reduced: true)
        XCTAssertEqual(idle.light.opacity, 0)
        XCTAssertEqual(reduced.pose, idle.pose)
        XCTAssertEqual(reduced.light, idle.light)
    }

    func testIconMotionKeepsPointerPartsTogetherAndHonorsReducedMotion() throws {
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

    func testNativeSearchReflectionChangesOnlyPixelsInsideTheLens() throws {
        let times = [0.0, 0.285, 0.465, 0.655, 1.450, 2.500, 3.830]
        let frames = try times.map { try searchFrame(at: $0) }
        for index in [1, 2, 3, 6] {
            XCTAssertGreaterThan(changedGlassPixels(frames[0], frames[index]), 0)
        }
        XCTAssertFalse(changedPixels(frames[0], frames[4]).isEmpty)
        XCTAssertFalse(changedPixels(frames[4], frames[5]).isEmpty)
        let reduced = try searchFrame(at: 0.465, reduced: true)
        XCTAssertTrue(changedPixels(frames[0], reduced).isEmpty)

        // The same native frames at the actual 16 pt size, arranged for review.
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("oko-search-native", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (index, frame) in frames.enumerated() {
            try XCTUnwrap(frame.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent("frame-\(index).png"))
        }
    }

    func testNativeSearchReflectionIsVisibleOnLightSurfaces() throws {
        let rest = try searchFrame(at: 0, light: true), reflected = try searchFrame(at: 0.465, light: true)
        XCTAssertGreaterThan(changedGlassPixels(rest, reflected), 0)
        // Pure white glass over a white panel has no visible reflection.
        let glass = try (10...16).flatMap { y in
            try (10...16).map { x in
                try XCTUnwrap(reflected.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)).redComponent
            }
        }
        XCTAssertGreaterThan((glass.max() ?? 0) - (glass.min() ?? 0), 0.05, "The glass must retain a visible highlight on white")
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("oko-search-native", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, frame) in [("light-rest", rest), ("light-reflection", reflected)] {
            try XCTUnwrap(frame.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent("\(name).png"))
        }
    }

    private func searchFrame(at time: Double, reduced: Bool = false, light: Bool = false) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: SignatureIcon.frame(.search, time: time, live: true, engaged: false, reduced: reduced)
            .foregroundStyle(light ? Color.black : Color(nsColor: IslandDesignTokens.signatureInk))
            .background(light ? Color.white : Color.black).environment(\.colorScheme, light ? .light : .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, 32)
        XCTAssertEqual(image.height, 32)
        return NSBitmapImageRep(cgImage: image)
    }

    private func changedGlassPixels(_ rest: NSBitmapImageRep, _ reflected: NSBitmapImageRep) -> Int {
        let changes = changedPixels(rest, reflected)
        for (x, y) in changes {
            let distance = hypot((Double(x) + 0.5) / 2 - 6.7, (Double(y) + 0.5) / 2 - 6.7)
            XCTAssertLessThan(distance, 3.8, "The sweep must leave the rim and handle untouched")
        }
        return changes.count
    }

    private func changedPixels(_ rest: NSBitmapImageRep, _ reflected: NSBitmapImageRep) -> [(Int, Int)] {
        var pixels: [(Int, Int)] = []
        for y in 0..<rest.pixelsHigh {
            for x in 0..<rest.pixelsWide {
                guard let a = rest.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let b = reflected.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { XCTFail("Expected sRGB pixels"); return [] }
                if abs(a.redComponent - b.redComponent) > 1 / 255 { pixels.append((x, y)) }
            }
        }
        return pixels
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
