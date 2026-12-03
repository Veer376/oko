import AppKit
import SwiftUI
import XCTest
@testable import DynamicNotchKit

@MainActor
final class DynamicNotchKitTests: XCTestCase {
    func testCompactCueRestKeepsBothHostsMountedAndExplicitShouldersBounded() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let lifecycle = HeaderProbeLifecycle()
        let notch = DynamicNotch(style: .notch) { Text("Response") }
            compactLeading: { HeaderMountProbe(lifecycle: lifecycle).frame(width: 170, height: 18) }
            compactTrailing: { HeaderMountProbe(lifecycle: lifecycle).frame(width: 170, height: 18) }
        defer { notch.dismiss() }
        notch.compactContentVisible = false
        notch.compactContentWidth = 84
        await notch.compact(on: screen)
        try await Task.sleep(for: .milliseconds(650))
        let window = try XCTUnwrap(notch.windowController?.window)
        let nativeFrame = window.frame
        let physical = screen.notchFrameWithMenubarAsBackup
        XCTAssertEqual(lifecycle.mounted, 2, "Rest retains the cue hosts so entry has a rendered zero-width starting point")
        XCTAssertEqual(try XCTUnwrap(notch.visibleFrame).width, physical.width, accuracy: 1)

        withAnimation(.smooth(duration: 0.48, extraBounce: 0)) { notch.compactContentVisible = true }
        try await Task.sleep(for: .milliseconds(650))
        let cue = try XCTUnwrap(notch.visibleFrame)
        XCTAssertEqual(cue.width, physical.width + 2 * (84 + 8 + 6), accuracy: 1)
        XCTAssertEqual(cue.midX, physical.midX, accuracy: 1)

        withAnimation(.smooth(duration: 0.48, extraBounce: 0)) { notch.compactContentVisible = false }
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(lifecycle.mounted, 2, "Expiry narrows the existing hosts instead of removing them")
        XCTAssertEqual(try XCTUnwrap(notch.visibleFrame).width, physical.width, accuracy: 1)
        XCTAssertEqual(window.frame, nativeFrame)
    }

    func testPhysicalRestHasNoShouldersButRetainsHoverAndNativeCoordinates() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let notch = DynamicNotch(hoverBehavior: [.increaseShadow], style: .notch) {
            Text("Response").padding(20).frame(width: 400)
        } compactLeading: { Text("Event").frame(width: 170, height: 18) }
          compactTrailing: { Text("Context").frame(width: 170, height: 18) }
        defer { notch.dismiss() }
        notch.compactContentVisible = false
        await notch.compact(on: screen)
        try await Task.sleep(for: .milliseconds(650))
        let window = try XCTUnwrap(notch.windowController?.window)
        let nativeFrame = window.frame
        let rest = try XCTUnwrap(notch.visibleFrame)
        let physical = screen.notchFrameWithMenubarAsBackup
        XCTAssertEqual(rest.width, physical.width, accuracy: 1)
        XCTAssertEqual(rest.height, physical.height, accuracy: 1)
        XCTAssertEqual(rest.midX, screen.frame.midX, accuracy: 1)
        XCTAssertEqual(rest.maxY, screen.frame.maxY, accuracy: 1)
        notch.updatePointerLocation(CGPoint(x: rest.midX, y: rest.midY))
        XCTAssertFalse(window.ignoresMouseEvents, "Physical rest must remain an input target for host hover expansion")
        notch.updateHoverState(true)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(try XCTUnwrap(notch.visibleFrame).width, physical.width, accuracy: 1,
                       "Hover cannot render empty idle shoulders")
        notch.compactContentVisible = true
        try await Task.sleep(for: .milliseconds(650))
        let cue = try XCTUnwrap(notch.visibleFrame)
        XCTAssertGreaterThan(cue.width, rest.width + 300)
        XCTAssertEqual(cue.midX, rest.midX, accuracy: 1, "Symmetric cue must keep the physical camera centered")
        notch.compactContentVisible = false
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(try XCTUnwrap(notch.visibleFrame).width, physical.width, accuracy: 1)
        XCTAssertEqual(window.frame, nativeFrame, "Cue/rest transitions must preserve the native backing coordinates")
    }

    func testExpandedHeaderIsNotMountedOrAccessibleWhileCompact() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let lifecycle = HeaderProbeLifecycle()
        let notch = DynamicNotch(style: .notch) {
            Text("Response").padding(20).frame(width: 400)
        } compactLeading: { Text("Event").frame(width: 170, height: 18) }
          compactTrailing: { Text("Context").frame(width: 170, height: 18) }
        notch.expandedHeader = { _ in AnyView(HeaderMountProbe(lifecycle: lifecycle).frame(width: 400, height: 32)) }
        defer { notch.dismiss() }
        await notch.compact(on: screen)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(lifecycle.mounted, 0, "A zero-sized expanded parent must not mount New/Settings in compact presentation")
        await notch.expand(on: screen)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(lifecycle.mounted, 1)
        await notch.compact(on: screen)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(lifecycle.mounted, 0, "Closing expansion must remove header native input and accessibility elements")
        notch.dismiss()
        XCTAssertNil(notch.visibleFrame)
    }

    func testDismissBeforePresentationIsIdempotentAndDoesNotCreateWindow() {
        let notch = DynamicNotch { Text("Fixture") } compactLeading: { Text("L") } compactTrailing: { Text("R") }
        notch.dismiss(); notch.dismiss()
        XCTAssertNil(notch.windowController); XCTAssertNil(notch.visibleFrame)
    }

    func testOpeningStaysHorizontallyCenteredAndReusesWindowOnUnchangedGeometry() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let notch = DynamicNotch(style: .notch) { Text("Response") }
            compactLeading: { Text("L").frame(width: 24, height: 18) }
            compactTrailing: { Text("R").frame(width: 24, height: 18) }
        defer { notch.dismiss() }
        notch.compactContentVisible = false
        await notch.compact(on: screen)
        let initialWindow = try XCTUnwrap(notch.windowController?.window)
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(25))
            if let visible = notch.visibleFrame {
                XCTAssertEqual(visible.midX, screen.frame.midX, accuracy: 2,
                               "Opening must drop vertically at center without sweeping in from the left")
            }
        }
        await notch.compact(on: screen)
        XCTAssertTrue(notch.windowController?.window === initialWindow,
                      "Re-presenting on unchanged display geometry must reuse the existing window")
    }
    func testMeasuredBoundsAndCancelledTransitionsCannotReopenDismissedSurface() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let notch = DynamicNotch(hoverBehavior: [], style: .notch) { Text("Fixture").padding(20) }
            compactLeading: { Text("L").frame(width: 26, height: 22) }
            compactTrailing: { Text("R").frame(width: 26, height: 22) }
        await notch.compact(on: screen)
        for _ in 0..<4 { try await Task.sleep(for: .milliseconds(25)) }
        let frame = try XCTUnwrap(notch.visibleFrame)
        XCTAssertLessThan(frame.width, screen.frame.width / 2)
        XCTAssertLessThan(frame.height, 100)
        XCTAssertEqual(frame.maxY, screen.frame.maxY)
        let panel = try XCTUnwrap(notch.windowController?.window)
        XCTAssertEqual(panel.frame.width, screen.frame.width / 2)
        XCTAssertEqual(panel.frame.height, screen.frame.height / 2)
        notch.updatePointerLocation(CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertFalse(panel.ignoresMouseEvents)
        notch.updatePointerLocation(CGPoint(x: panel.frame.minX + 1, y: panel.frame.minY + 1))
        XCTAssertTrue(panel.ignoresMouseEvents, "Transparent backing must pass through input")
        let interrupted = Task { await notch.expand(on: screen) }
        interrupted.cancel()
        notch.dismiss()
        await interrupted.value
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(notch.windowController); XCTAssertNil(panel.contentView); XCTAssertFalse(panel.isVisible)
        XCTAssertNil(notch.visibleFrame)
    }
    func testLateClosingAnimationCannotRetireReopenedWindow() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        for durationScale in [1.0, 0.4] {
            let notch = DynamicNotch(style: .notch) { Text("Fixture") }
                compactLeading: { Text("L") } compactTrailing: { Text("R") }
            defer { notch.dismiss() }
            notch.transitionConfiguration.animationDurationScale = durationScale
            await notch.expand(on: screen)
            let closing = Task { await notch.hide() }
            try await Task.sleep(for: .milliseconds(30))
            await notch.compact(on: screen)
            await closing.value
            XCTAssertEqual(notch.state, .compact)
            XCTAssertTrue(try XCTUnwrap(notch.windowController?.window).isVisible)
            XCTAssertNotNil(notch.visibleFrame)
        }
    }
    func testHoverAndConversionKeepNativeCoordinatesStable() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let notch = DynamicNotch(hoverBehavior: [.increaseShadow], style: .notch) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ready").font(.system(size: 13, weight: .semibold))
                Text("Hold Command–Option to speak").font(.system(size: 11))
            }.foregroundStyle(.white).padding(17).frame(width: 356, alignment: .leading)
        } compactLeading: { Image(systemName: "waveform").frame(width: 26, height: 18) }
          compactTrailing: { Image(systemName: "circle.dotted").frame(width: 26, height: 18) }
        defer { notch.dismiss() }
        await notch.compact(on: screen)
        try await Task.sleep(for: .milliseconds(600))
        let window = try XCTUnwrap(notch.windowController?.window)
        let initialFrame = window.frame
        let capture = ProcessInfo.processInfo.environment["NOTCH_MOTION_CAPTURE"].map { URL(fileURLWithPath: $0) }
        if let capture { try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true) }
        var samples: [[String: Double]] = []
        for phase in 0..<4 {
            switch phase {
            case 0: break
            case 1: notch.updateHoverState(true)
            case 2: await notch.expand(on: screen)
            default: notch.updateHoverState(false); await notch.compact(on: screen)
            }
            for _ in 0..<24 {
                try await Task.sleep(for: .milliseconds(17))
                let host = try XCTUnwrap(window.contentView)
                var sample: [String: Double] = ["phase": Double(phase), "time": Date.timeIntervalSinceReferenceDate]
                for (key, rect) in [("window", window.frame), ("visible", notch.visibleFrame ?? .zero), ("host", host.bounds)] {
                    sample[key + "X"] = rect.minX; sample[key + "Y"] = rect.minY
                    sample[key + "W"] = rect.width; sample[key + "H"] = rect.height
                }
                sample["safeTop"] = host.safeAreaInsets.top
                samples.append(sample)
                if let capture, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: capture.appendingPathComponent(String(format: "%03d.png", samples.count - 1)))
                }
            }
        }
        if let capture {
            try JSONSerialization.data(withJSONObject: samples, options: [.sortedKeys, .prettyPrinted])
                .write(to: capture.appendingPathComponent("geometry.json"))
        }
        let moved = samples.filter { $0["windowX"] != initialFrame.minX || $0["windowY"] != initialFrame.minY ||
            $0["windowW"] != initialFrame.width || $0["windowH"] != initialFrame.height }
        XCTAssertTrue(moved.isEmpty, "Hover/conversion moved the native coordinate system in \(moved.count) samples; starting frame \(initialFrame)")
    }
    func testOverlayCannotTakeKeyboardFocusAndAvoidsScreenSaverLevel() {
        let panel = DynamicNotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        XCTAssertFalse(panel.canBecomeKey); XCTAssertFalse(panel.canBecomeMain)
        panel.allowsRequestKeyboardFocus = true
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.isKeyWindow) // capability alone never activates the window
        panel.allowsRequestKeyboardFocus = false
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.isOpaque); XCTAssertTrue(panel.acceptsMouseMovedEvents)
        XCTAssertEqual(panel.level, .statusBar)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    }

    func testPointerLocationDrivesHoverEntryAndFirstMouseAcceptance() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let notch = DynamicNotch(hoverBehavior: [.increaseShadow], style: .notch) {
            Text("Response").padding(20).frame(width: 360)
        } compactLeading: { Text("L").frame(width: 24, height: 18) }
          compactTrailing: { Text("R").frame(width: 24, height: 18) }
        defer { notch.dismiss() }
        await notch.compact(on: screen)
        try await Task.sleep(for: .milliseconds(400))
        let window = try XCTUnwrap(notch.windowController?.window)
        let hostView = try XCTUnwrap(window.contentView?.subviews.first)
        XCTAssertTrue(hostView.acceptsFirstMouse(for: nil), "Hosted notch view must accept first mouse click in background panel")
        let frame = try XCTUnwrap(notch.hoverFrame)
        notch.updatePointerLocation(CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertTrue(notch.isHovering, "Entering hoverFrame via pointer monitor must set isHovering immediately")
        notch.updatePointerLocation(CGPoint(x: window.frame.minX + 1, y: window.frame.minY + 1))
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(notch.isHovering, "Leaving hoverFrame via pointer monitor must clear isHovering immediately")
    }
}

@MainActor
private final class HeaderProbeLifecycle {
    var mounted = 0
}

private struct HeaderMountProbe: NSViewRepresentable {
    let lifecycle: HeaderProbeLifecycle
    func makeCoordinator() -> HeaderProbeLifecycle { lifecycle }
    func makeNSView(context: Context) -> NSButton {
        lifecycle.mounted += 1
        let button = NSButton(title: "Settings", target: nil, action: nil)
        button.setAccessibilityLabel("Expanded-only settings")
        return button
    }
    func updateNSView(_ view: NSButton, context: Context) {}
    static func dismantleNSView(_ view: NSButton, coordinator: HeaderProbeLifecycle) {
        coordinator.mounted -= 1
    }
}
