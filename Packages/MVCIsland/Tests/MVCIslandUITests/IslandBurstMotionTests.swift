import AppKit
import CoreImage
import CoreMedia
import ScreenCaptureKit
import SwiftUI
import MVCIslandCore
import XCTest
@testable import MVCIslandUI

/// Opt-in native rendering evidence. This only records the fixture's own
/// AppKit backing view; it never records desktop content or opens a microphone.
@MainActor
final class IslandBurstMotionTests: XCTestCase {
    func testPreparationHostRetainsOpeningFade() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let controller = MVCIslandController(eventSource: BurstFixtureSource()) { _ in }
        controller.start(observeDesktop: false)
        controller.dispatch(.interaction(.displayChanged(.physicalNotch)))
        controller.dispatch(.agent(.snapshotChanged(.init(id: "startup", revision: 1, phase: .preparingMicrophone))))
        let surface = NotchSurface(controller: controller)
        defer { surface.stop(); controller.stop() }
        await surface.display(controller.state, on: screen)
        let window = try XCTUnwrap(NSApplication.shared.windows.first { !existing.contains($0.windowNumber) && $0.isVisible })
        XCTAssertLessThan(window.alphaValue, 1)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(window.alphaValue, 1, accuracy: 0.01)
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertEqual(controller.state.liveActivity?.kind, .preparingMicrophone)
    }

    func testCaptureProductionBurstSequence() async throws {
        guard let path = ProcessInfo.processInfo.environment["ISLAND_BURST_CAPTURE"] else {
            throw XCTSkip("Set ISLAND_BURST_CAPTURE to retain native burst frames")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let controller = MVCIslandController(eventSource: BurstFixtureSource(), timing: .init(attention: .seconds(20))) { _ in }
        controller.start(observeDesktop: false)
        controller.dispatch(.interaction(.displayChanged(.physicalNotch)))
        let surface = NotchSurface(controller: controller)
        defer { surface.stop(); controller.stop() }
        await surface.display(controller.state, on: screen)
        try await Task.sleep(for: .milliseconds(600))
        let window = try XCTUnwrap(NSApplication.shared.windows.first { !existing.contains($0.windowNumber) && $0.isVisible })
        let initialFrame = window.frame
        let host = try XCTUnwrap(window.contentView)
        var compositor: SCStream?
        var output: BurstCompositorOutput?
        if ProcessInfo.processInfo.environment["ISLAND_BURST_COMPOSITOR"] == "1" {
            guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("Existing Screen Recording grant unavailable; no permission requested") }
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let capturedWindow = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
            let sink = try BurstCompositorOutput(directory: directory.appendingPathComponent("compositor", isDirectory: true))
            let configuration = SCStreamConfiguration()
            configuration.width = Int(initialFrame.width * screen.backingScaleFactor)
            configuration.height = Int(100 * screen.backingScaleFactor)
            configuration.sourceRect = CGRect(x: 0, y: 0, width: initialFrame.width, height: 100)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            configuration.queueDepth = 8
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.ignoreShadowsSingleWindow = true
            // A controlled neutral backing exposes the black outline without
            // capturing any desktop pixels behind this transparent fixture.
            configuration.shouldBeOpaque = true
            configuration.backgroundColor = sink.backgroundColor
            let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: capturedWindow), configuration: configuration, delegate: sink)
            try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
            try await stream.startCapture()
            compositor = stream; output = sink
        }
        var records: [[String: Any]] = []
        let start = ProcessInfo.processInfo.systemUptime

        func capture(_ phase: String, count: Int = 36) async throws {
            for _ in 0..<count {
                let tick = ProcessInfo.processInfo.systemUptime
                let visible = surface.visibleFrame ?? .zero
                var record: [String: Any] = [
                    "index": records.count, "phase": phase, "time": tick - start,
                    "wallTime": Date().timeIntervalSince1970,
                    "windowX": window.frame.minX, "windowY": window.frame.minY,
                    "windowW": window.frame.width, "windowH": window.frame.height,
                    "visibleX": visible.minX, "visibleY": visible.minY,
                    "visibleW": visible.width, "visibleH": visible.height,
                    "microphone": controller.state.snapshot.microphoneActive,
                    "cue": controller.state.headerCue?.title ?? "",
                    "cueDetail": controller.state.headerCue?.detail ?? "",
                    "liveKind": controller.state.liveActivity.map { String(describing: $0.kind) } ?? "",
                    "liveSymbol": controller.state.liveActivity?.symbol ?? "",
                    "liveID": controller.state.liveActivity?.id ?? "",
                    "presentation": String(describing: controller.state.presentation)
                ]
                // Do not force an AppKit redraw during compositor capture:
                // cacheDisplay is useful for target geometry, but can disturb
                // the presentation timing that the stream is observing.
                if compositor == nil, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    let filename = String(format: "%03d.png", records.count)
                    try data.write(to: directory.appendingPathComponent(filename))
                    record["file"] = filename
                }
                if let layer = host.layer?.presentation() {
                    record["presentationLayerOpacity"] = layer.opacity
                    record["presentationLayerWidth"] = layer.bounds.width
                }
                records.append(record)
                let remaining = 1.0 / 60.0 - (ProcessInfo.processInfo.systemUptime - tick)
                if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
            }
        }
        func show(_ snapshot: IslandActivitySnapshot) async {
            controller.dispatch(.agent(.snapshotChanged(snapshot)))
            await surface.display(controller.state, on: screen)
        }

        var revision: UInt64 = 0
        var liveWidth: CGFloat?
        func activity(_ phase: AgentActivityPhase, work: [IslandWorkActivity] = [],
                      prompt: IslandInteractionRequest? = nil, microphone: Bool = false,
                      playback: Bool = false, level: Float = 0) async {
            revision += 1
            await show(.init(id: "fixture", revision: revision, phase: phase,
                inputLevel: level, microphoneActive: microphone, canStop: phase.isActive,
                responseText: playback ? "Fixture response" : "", work: work,
                requestPrompt: prompt, playbackActive: playback, elapsed: 2))
        }
        func assertSettledLiveWidth(_ phase: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let frame = try XCTUnwrap(surface.visibleFrame, file: file, line: line)
            if let liveWidth {
                XCTAssertEqual(frame.width, liveWidth, accuracy: 1,
                    "Live icon changes cannot change the shell width: \(phase)", file: file, line: line)
            } else { liveWidth = frame.width }
            XCTAssertEqual(frame.midX, initialFrame.midX, accuracy: 1, file: file, line: line)
            XCTAssertEqual(window.frame, initialFrame, file: file, line: line)
        }
        func expireBurst() async {
            if let token = controller.state.attentionToken {
                controller.dispatch(.interaction(.attentionDeadlineReached(token: token)))
            }
            await surface.display(controller.state, on: screen)
        }
        let terminal = IslandWorkActivity(id: "command-one", title: "Running command", symbol: "terminal")
        let search = IslandWorkActivity(id: "search-one", title: "Searching the web", symbol: "magnifyingglass")
        let image = IslandWorkActivity(id: "image-one", title: "Generating image", symbol: "photo")
        let request = IslandInteractionRequest(id: "access-safari", title: "Allow access to Safari?",
            detail: "Safari", blocking: true)

        do {
            try await capture("idle", count: 6)
            await activity(.preparingMicrophone)
            try await capture("shortcut-preparing-opening", count: 6)
            await activity(.listening, microphone: true)
            try await capture("shortcut-ready-during-opening")
            try assertSettledLiveWidth("shortcut-ready")
            await activity(.transcribing)
            try await capture("shortcut-stopped")
            await activity(.working)
            try await capture("working-enter")
            try assertSettledLiveWidth("working")
            for (phase, tool) in [("tool-terminal", terminal), ("tool-search", search), ("tool-image", image)] {
                await activity(.working, work: [tool])
                XCTAssertNil(controller.state.attention, "Tools are live activity, never notification bursts")
                try await capture(phase)
                try assertSettledLiveWidth(phase)
            }
            // Interrupt each icon transition before it finishes. The shell and
            // company mark remain in place; outgoing glyphs cannot accumulate.
            for (index, tool) in [terminal, image, search, terminal].enumerated() {
                await activity(.working, work: [tool])
                try await capture("rapid-tool-\(index)", count: 4)
                try assertSettledLiveWidth("rapid-tool-\(index)")
            }
            try await capture("rapid-tools-settled", count: 18)
            XCTAssertEqual(controller.state.liveActivity?.symbol, "terminal")

            await activity(.awaitingInput, work: [terminal], prompt: request)
            controller.dispatch(.agent(.notificationReceived(.init(id: "request-arrival", interactionID: "fixture",
                title: "Access requested", detail: "Safari", severity: .progress,
                symbol: "lock.shield", requiresAttention: true))))
            await surface.display(controller.state, on: screen)
            try await capture("access-burst")
            await expireBurst()
            try await capture("access-persistent")
            XCTAssertNil(controller.state.headerCue)
            XCTAssertEqual(controller.state.liveActivity?.kind, .attention,
                "Request lifetime follows its canonical owner after the burst expires")
            try assertSettledLiveWidth("access-persistent")
            await activity(.awaitingInput, work: [terminal], prompt: request)
            try await capture("access-still-pending", count: 12)
            XCTAssertNil(controller.state.attentionToken, "Streaming updates cannot restart request attention")
            await activity(.working, work: [image])
            try await capture("access-resolved")
            XCTAssertEqual(controller.state.liveActivity?.symbol, "photo")
            try assertSettledLiveWidth("access-resolved")

            controller.dispatch(.agent(.notificationReceived(.init(id: "error-one", interactionID: "fixture",
                title: "Couldn’t connect", detail: "Local proxy offline", severity: .failure))))
            await surface.display(controller.state, on: screen)
            try await capture("error-enter")
            if ProcessInfo.processInfo.environment["ISLAND_BURST_TARGET_CHECK"] == "1" {
                try await capture("error-held-before-model-inspection", count: 60)
                if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("settled-error-model.png"))
                }
                try await capture("error-after-forced-model-render", count: 60)
            }
            await activity(.working, work: [search])
            try await capture("tool-update-under-error", count: 12)
            XCTAssertEqual(controller.state.headerCue?.title, "Couldn’t connect")
            await expireBurst()
            try await capture("error-exit")
            XCTAssertEqual(controller.state.liveActivity?.symbol, "magnifyingglass",
                "Expiry restores the latest activity, not the icon retained at burst entry")
            try assertSettledLiveWidth("error-exit")

            await activity(.preparingMicrophone)
            try await capture("microphone-preparing")
            try assertSettledLiveWidth("microphone-preparing")
            await activity(.listening, microphone: true, level: 0.5)
            try await capture("listening-enter")
            try assertSettledLiveWidth("listening-enter")
            controller.dispatch(.interaction(.pointerEntered))
            if let token = controller.state.dwellToken {
                controller.dispatch(.interaction(.hoverDwellDeadlineReached(token: token)))
            }
            await surface.display(controller.state, on: screen)
            try await capture("hover-expand")
            controller.dispatch(.interaction(.pointerExited))
            if let token = controller.state.exitToken {
                controller.dispatch(.interaction(.hoverGraceDeadlineReached(token: token)))
            }
            await surface.display(controller.state, on: screen)
            try await capture("hover-collapse")
            for level in 1...4 {
                await activity(.listening, microphone: true, level: Float(level) / 4)
                try await capture("audio-level-\(level)", count: 6)
                try assertSettledLiveWidth("audio-level-\(level)")
            }
            await activity(.transcribing)
            try await capture("listening-exit")
            XCTAssertNil(controller.state.liveActivity, "Internal finalization has no visible transcription state")
            await activity(.speaking, playback: true)
            try await capture("speaking-enter")
            try assertSettledLiveWidth("speaking-enter")
            await activity(.completed)
            try await capture("speaking-exit")
            XCTAssertNil(controller.state.liveActivity)
            XCTAssertNil(controller.state.headerCue)
            // Repeated rest/re-entry catches retained invisible render layers;
            // both brand and glyph must be inspected in each compositor cycle.
            for cycle in 1...3 {
                await activity(.speaking, playback: true)
                try await capture("speaking-repeat-\(cycle)")
                try assertSettledLiveWidth("speaking-repeat-\(cycle)")
                await activity(.completed)
                try await capture("speaking-rest-\(cycle)")
                await activity(.working)
                try await capture("working-repeat-\(cycle)")
                try assertSettledLiveWidth("working-repeat-\(cycle)")
                await activity(.completed)
                try await capture("working-rest-\(cycle)")
            }
            let finalIdle = try XCTUnwrap(surface.visibleFrame)
            let initialIdle = records.first { $0["phase"] as? String == "idle" }
            XCTAssertEqual(finalIdle.width, try XCTUnwrap(initialIdle?["visibleW"] as? CGFloat), accuracy: 1)
            if let compositor { try await compositor.stopCapture() }
            try output?.finish()
            XCTAssertEqual(window.frame, initialFrame, "Burst and hover must preserve native backing coordinates")
            XCTAssertEqual(NSApplication.shared.windows.filter { !existing.contains($0.windowNumber) && $0.isVisible }.count, 1,
                           "Snapshot updates and reversals cannot create duplicate native surfaces")
            try JSONSerialization.data(withJSONObject: [
                "captureMethod": compositor == nil
                    ? "NSView.cacheDisplay of fixture-only backing view; model render, not compositor video"
                    : "ScreenCaptureKit own-window compositor stream in compositor/; geometry samples here are target layout",
                "targetFPS": 60, "screenCapturePermission": CGPreflightScreenCaptureAccess(),
                "samples": records
            ], options: [.sortedKeys, .prettyPrinted]).write(to: directory.appendingPathComponent("frames.json"))
        } catch {
            if let compositor { try? await compositor.stopCapture() }
            try? output?.finish()
            throw error
        }
        surface.stop()
        for _ in 0..<4 { await Task.yield() }
        XCTAssertFalse(window.isVisible, "The captured fixture must retire its native window completely")
    }
}

/// ScreenCaptureKit callbacks and encoding stay on one serial queue. The
/// captured filter contains only this test's newly created native window.
private final class BurstCompositorOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "mvc-island.burst-fixture-capture")
    // SCStreamConfiguration.backgroundColor is an assign property; retain its
    // CGColor through stream teardown instead of passing a temporary.
    let backgroundColor = CGColor(gray: 0.5, alpha: 1)
    private let directory: URL
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var records: [[String: Any]] = []
    private var errors: [String] = []

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        autoreleasepool {
            let status = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first?[.status] as? Int
            var record: [String: Any] = ["index": records.count, "wallTime": Date().timeIntervalSince1970,
                "uptime": ProcessInfo.processInfo.systemUptime,
                "presentationTime": CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds,
                "status": status ?? -1]
            if status == SCFrameStatus.complete.rawValue, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let image = CIImage(cvPixelBuffer: buffer)
                if let cgImage = context.createCGImage(image, from: image.extent),
                   let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) {
                    let filename = String(format: "%04d.png", records.count)
                    do { try png.write(to: directory.appendingPathComponent(filename)); record["file"] = filename }
                    catch { errors.append(String(describing: error)) }
                }
            }
            records.append(record)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in errors.append(String(describing: error)) }
    }

    func finish() throws {
        try queue.sync {
            try JSONSerialization.data(withJSONObject: ["captureMethod": "ScreenCaptureKit own-window compositor stream",
                "targetFPS": 60, "errors": errors, "samples": records], options: [.sortedKeys, .prettyPrinted])
                .write(to: directory.appendingPathComponent("frames.json"))
        }
    }
}

private struct BurstFixtureSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
}
