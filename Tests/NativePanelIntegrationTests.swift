import AppKit
import SwiftUI
import XCTest
@testable import DynamicNotchKit
@testable import MVCIslandUI
import MVCIslandCore
@testable import MacVoiceCompanion

@MainActor
final class NativePanelIntegrationTests: XCTestCase {
    func testMovablePanelRetainsWindowEditorAndDraftThroughSettingsAndHide() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = SidePanelComposerModel(); composer.text = "A draft that must survive"
        let presentation = SidePanelPresentation()
        presentation.update(timeline: .init(items: (0..<30).map { index in
            .init(id: "message-\(index)", turnID: "turn-\(index)", itemID: "message-\(index)", kind: .assistant,
                  text: "Message \(index): A long conversation preserves reading position across settings and hiding.")
        }), agent: .init())
        let defaults = UserDefaults(suiteName: "NativePanel." + UUID().uuidString)!
        let controller = SidePanelController(composer: composer, actions: .init(), presentation: presentation, defaults: defaults,
                                             settingsContent: { AnyView(CompanionSettingsView(coordinator: AppCoordinator())) })
        defer { controller.hide() }
        controller.show(focusComposer: false)
        let window = try XCTUnwrap(controller.nativeWindow())
        let root = window.contentView
        await settle(root)
        let editor = try XCTUnwrap(descendants(of: NSTextView.self, in: root).first(where: { $0.isEditable }))
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: root).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 120)); scroll.reflectScrolledClipView(scroll.contentView)
        await settle(root)
        let readingPosition = scroll.contentView.bounds.origin
        XCTAssertGreaterThan(readingPosition.y, 0)
        XCTAssertTrue(window.isMovable); XCTAssertFalse(window.isMovableByWindowBackground)
        XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel)); XCTAssertFalse(window.canBecomeMain)
        XCTAssertTrue(window !== NSApp.keyWindow, "Passive presentation must not take keyboard focus")
        let frame = window.frame
        let visible = try XCTUnwrap(window.screen).visibleFrame
        XCTAssertLessThanOrEqual(window.maxSize.width, visible.width - 32)
        XCTAssertLessThanOrEqual(window.maxSize.height, visible.height - 32)
        presentation.settingsPresented = true
        await settle(window.contentView)
        XCTAssertNotNil(window.attachedSheet, "Settings must attach to the existing conversation panel")
        presentation.settingsPresented = false
        await settle(window.contentView)
        XCTAssertEqual(scroll.contentView.bounds.origin, readingPosition)
        for _ in 0..<8 {
            controller.hide(); controller.show(focusComposer: false)
            XCTAssertTrue(controller.nativeWindow() === window); XCTAssertTrue(window.contentView === root)
            await settle(root)
            XCTAssertEqual(composer.text, "A draft that must survive")
            XCTAssertTrue(descendants(of: NSTextView.self, in: root).contains(where: { $0 === editor }))
            XCTAssertTrue(descendants(of: NSScrollView.self, in: root).contains(where: { $0 === scroll }))
            XCTAssertEqual(scroll.contentView.bounds.origin, readingPosition)
            XCTAssertLessThanOrEqual(window.maxSize.width, visible.width - 32)
            XCTAssertLessThanOrEqual(window.maxSize.height, visible.height - 32)
        }
        XCTAssertEqual(window.frame, frame)
        XCTAssertFalse(presentation.settingsPresented)
    }
    func testErrorContentDoesNotResizeConversationWindow() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = SidePanelComposerModel(); composer.text = "Preserve my draft"
        let presentation = SidePanelPresentation()
        let defaults = UserDefaults(suiteName: "NativePanel.Error." + UUID().uuidString)!
        let controller = SidePanelController(composer: composer, actions: .init(), presentation: presentation, defaults: defaults)
        controller.show(focusComposer: false)
        defer { controller.hide() }
        let window = try XCTUnwrap(controller.nativeWindow())
        let frame = window.frame
        presentation.update(timeline: .init(), agent: .init(phase: .failed,
            error: "The connection was interrupted. Your draft is safe.", queuedQuestions: ["A queued request"]))
        await composer.stageFiles([URL(fileURLWithPath: "/private/tmp/mvc-fixture-missing-attachment.txt")])
        await settle(window.contentView)
        XCTAssertEqual(window.frame, frame, "Conversation content cannot dictate the native window size")
    }
    func testPanelGeometryClampsDetachedDisplaysAndRemembersUserSize() {
        let visible = CGRect(x: -1440, y: -200, width: 1440, height: 900)
        let offscreen = CGRect(x: 7000, y: -8000, width: 900, height: 1200)
        let clamped = SidePanelGeometry.frame(in: visible, width: offscreen.width, height: offscreen.height, remembered: offscreen)
        XCTAssertTrue(visible.contains(clamped)); XCTAssertEqual(clamped.width, 640)
        let changed = SidePanelGeometry.frame(in: visible, width: 512, height: 570, remembered: clamped)
        XCTAssertEqual(changed.size, CGSize(width: 512, height: 570))
        let tiny = CGRect(x: 0, y: 0, width: 280, height: 300)
        XCTAssertTrue(tiny.contains(SidePanelGeometry.frame(in: tiny, width: 440)))
    }
    func testNativeVisualFixtures() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/evidence/notch-panel")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PanelVisual." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for width in [360, 440, 640] {
                for scenario in ["empty", "conversation", "queue-error", "context", "long-answer"] {
                    let composer = SidePanelComposerModel()
                    let presentation = SidePanelPresentation()
                    if scenario != "empty" {
                        composer.text = "Keep the conclusion short."
                        var items: [CodexTimelineItem] = [
                            .init(id: "u", turnID: "turn", itemID: "u", kind: .user, text: "What changed in this document?"),
                            .init(id: "tool", turnID: "turn", itemID: "tool", kind: .tool, title: "Read document", text: "Fixture document read", tool: .init(family: "read")),
                            .init(id: "a", turnID: "turn", itemID: "a", kind: .assistant,
                                  text: "## Three changes worth reviewing\n\n**A smaller first release.** Reliable speech and useful daily tasks come first.\n\n**One conversation.** The notch and panel share your draft, context and history.\n\n```swift\nlet result = await task.value\n```\n\n- Access stays visible.\n- Stop remains available.\n\nहिन्दी and English stay readable together.")
                        ]
                        if scenario == "long-answer" {
                            items[2].text += String(repeating: "\n\nA long response keeps the editor and window stable while you scroll, select text and review context.", count: 30)
                        }
                        if scenario == "context" {
                            let target = SceneTarget(processID: 42, processLaunchedAt: .distantPast, bundleID: "fixture.document", application: "TextEdit",
                                windowID: 1, title: "Project brief", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
                            let scene = SceneCaptureLease(target: .success(target), capturer: PanelVisualCapturer(), store: .init(root: fixtureRoot), invokedAt: Date(timeIntervalSince1970: 1800000000))
                            composer.setScene(scene)
                            _ = await scene.resolve()
                            for _ in 0..<5 { await Task.yield() }
                            composer.selectSkill(.init(name: "Review", path: "/fixture/skills/review", description: "Fixture skill"))
                            items[0].scene = await scene.resolve()
                        }
                        presentation.update(timeline: .init(items: items, turns: [.init(id: "turn", status: "completed", durationMS: 4200)]),
                            agent: .init(phase: scenario == "queue-error" ? .failed : .completed,
                                error: scenario == "queue-error" ? "The connection was interrupted. Your draft is safe." : nil,
                                queuedQuestions: scenario == "queue-error" ? ["Check the next document"] : []))
                        if scenario == "queue-error" { await composer.stageFiles([URL(fileURLWithPath: "/private/tmp/mvc-fixture-missing-attachment.txt")]) }
                    }
                    presentation.visible = true
                    let root = SidePanelView(composer: composer, presentation: presentation, actions: .init(), onClose: {})
                    let view = NSHostingView(rootView: root)
                    try await render(view, size: CGSize(width: width, height: 620), appearance: appearance,
                                     to: directory.appendingPathComponent("\(scenario)-\(width)-\(appearance.rawValue).png"))
                }
            }
        }
        for voice in [false, true] {
            let composer = SidePanelComposerModel()
            if voice {
                composer.text = "Keep this draft"
                let id = UUID(); _ = composer.beginVoiceAppend(id)
                composer.updateVoiceAppend(id, display: String(repeating: "A long live transcript remains scrollable. ", count: 25), finalizing: false)
            } else { composer.text = "/" }
            let presentation = SidePanelPresentation(); presentation.visible = true
            if voice {
                presentation.activity = .init(phase: .listening, title: "Listening", microphoneActive: true, canStop: true)
                presentation.canStop = true
            }
            let view = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation, actions: .init(), onClose: {}))
            try await render(view, size: CGSize(width: 360, height: 360), appearance: .darkAqua,
                             to: directory.appendingPathComponent(voice ? "short-height-voice.png" : "short-height-slash.png"))
        }
        let source = CompanionIslandModel()
        let island = MVCIslandController(eventSource: source, responseContent: { AnyView(CompanionNotchResponse(text: $0)) }) { _ in }
        island.start(observeDesktop: false)
        defer { island.stop() }
        island.dispatch(.interaction(.displayChanged(.physicalNotch)))
        for (index, phase) in AgentActivityPhase.allCases.enumerated() {
            island.dispatch(.agent(.snapshotChanged(.init(id: "fixture", revision: UInt64(index + 1), phase: phase,
                title: phase.rawValue.capitalized, detail: "Fixture document · original invocation window",
                responsePreview: "The response remains in the same conversation.", inputLevel: 0.5,
                microphoneActive: phase == .listening, canStop: phase.isActive))))
            let view = NSHostingView(rootView: IslandDetailCard(controller: island)
                .background(.black, in: RoundedRectangle(cornerRadius: 18)))
            let cardHeight = view.fittingSize.height
            XCTAssertGreaterThanOrEqual(cardHeight, 60, "Original island card retains its intrinsic compact height")
            XCTAssertLessThanOrEqual(cardHeight, 360, "The reader must fit its stable native envelope")
            try await render(view, size: CGSize(width: 400, height: cardHeight), appearance: .darkAqua,
                             to: directory.appendingPathComponent("island-\(phase.rawValue).png"))
        }
        let markdown = """
        ## A smaller, clearer interface

        **Keep the controls simple.** The notch shows live work, then the complete answer.

        - One conversation and draft
        - Actual tool activity
        - A reader that grows when you scroll

        ```swift
        let result = await service.run(request)
        print(result.description)
        ```

        | Surface | Purpose |
        | --- | --- |
        | Notch | Current work and response |
        | Panel | Full history and settings |

        > Preserve the user's reading position while streaming.

        हिन्दी and English remain readable together.
        """
        try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
        let imageURL = fixtureRoot.appendingPathComponent("preview.png")
        let imageRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 180, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<180 { for x in 0..<320 {
            let offset = y * imageRep.bytesPerRow + x * 4
            let indigo = (x / 40 + y / 30).isMultiple(of: 2)
            let pixels = imageRep.bitmapData!
            pixels[offset] = indigo ? 100 : 40; pixels[offset + 1] = indigo ? 90 : 190
            pixels[offset + 2] = indigo ? 230 : 175; pixels[offset + 3] = 255
        } }
        try imageRep.representation(using: .png, properties: [:])!.write(to: imageURL)
        try imageRep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("reader-image-source.png"))
        for (index, scenario) in ["greeting", "working", "markdown", "long-markdown", "audio-failure", "partial-error", "image"].enumerated() {
            let response = ["greeting", "working"].contains(scenario) ? "" : (scenario == "image" ? "An image stays inside the reader.\n\n![Native fixture](\(imageURL.absoluteString))\n\nThe full response follows the image." : markdown) + (scenario == "long-markdown" ? String(repeating: "\n\nMore response content stays readable in the same scroll view.", count: 30) : "")
            island.dispatch(.agent(.snapshotChanged(.init(id: "reader-" + scenario, revision: UInt64(100 + index),
                phase: scenario == "working" ? .working : scenario == "partial-error" ? .failed : .completed,
                title: scenario == "partial-error" ? "Connection interrupted" : "Conversation", detail: scenario == "partial-error" ? "The partial response is preserved." : "",
                canStop: scenario == "working", responseText: response,
                work: scenario == "working" ? [.init(id: "command", title: "Running command", command: "swift test --filter LayoutTests")] : [],
                worked: ["greeting", "working"].contains(scenario) ? nil : "Worked · 12s", canNavigate: scenario != "working",
                greeting: "Hi Aryaveer, how can I help you?", speechFailure: scenario == "audio-failure" ? "Audio playback failed. The text is available." : nil))))
            for expanded in [false, true] {
                island.setReadingExpanded(expanded)
                let view = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black, in: RoundedRectangle(cornerRadius: 18)))
                let size = CGSize(width: 400, height: view.fittingSize.height)
                XCTAssertLessThanOrEqual(size.height, 416, "Reader content stays within the fixed native envelope")
                try await render(view, size: size, appearance: .darkAqua,
                    to: directory.appendingPathComponent("reader-\(scenario)-\(expanded ? "expanded" : "compact").png"))
                if expanded && scenario == "markdown" {
                    try await render(view, size: size, appearance: .darkAqua,
                        to: directory.appendingPathComponent("reader-markdown-bottom.png"), scrollToBottom: true)
                }
            }
        }
        island.dispatch(.agent(.snapshotChanged(.init(id: "fixture", revision: 1000, phase: .completed, title: "Done"))))
        island.dispatch(.agent(.notificationReceived(.init(id: "burst", interactionID: "fixture", title: "Couldn’t connect", detail: "Local proxy offline", severity: .failure))))
        let wings = NSHostingView(rootView: HStack(spacing: 0) {
            CompactWing(controller: island, leading: true)
            Color.black.frame(width: 180)
            CompactWing(controller: island, leading: false)
        }.foregroundStyle(.white).background(.black))
        try await render(wings, size: CGSize(width: 516, height: 32), appearance: .darkAqua,
                         to: directory.appendingPathComponent("island-horizontal-burst.png"))
        // Render the actual dependency shell as well as the card-only fixtures:
        // the measured native window includes room for the original outer shadow.
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let shell = DynamicNotch(hoverBehavior: .all, style: .notch) {
            IslandDetailCard(controller: island, includesTopBand: false)
        } compactLeading: { CompactWing(controller: island, leading: true) }
          compactTrailing: { CompactWing(controller: island, leading: false) }
        shell.expandedHeader = { size in AnyView(IslandTopBand(controller: island, cameraWidth: size.width, height: size.height)) }
        defer { shell.dismiss() }
        for expanded in [false, true] {
            if expanded { await shell.expand(on: screen) } else { await shell.compact(on: screen) }
            for hovered in [false, true] {
                shell.updateHoverState(hovered)
                try await Task.sleep(for: .milliseconds(650))
                let view = try XCTUnwrap(shell.windowController?.window?.contentView)
                view.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: directory.appendingPathComponent("native-island-\(expanded ? "expanded" : "compact")-\(hovered ? "hover" : "rest").png"))
                let shape = try XCTUnwrap(shell.visibleFrame)
                XCTAssertTrue(try XCTUnwrap(shell.windowController?.window).frame.contains(shape))
                XCTAssertEqual(view.bounds.width, screen.frame.width / 2)
                XCTAssertEqual(view.bounds.height, screen.frame.height / 2)
            }
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for section in CompanionSettingsView.Section.allCases {
                for width in [360, 420, 440, 520] {
                    let view = NSHostingView(rootView: CompanionSettingsView(coordinator: AppCoordinator(), initialSection: section))
                    let suffix = width == 420 ? "" : "-\(width)"
                    try await render(view, size: CGSize(width: width, height: 520), appearance: appearance,
                                     to: directory.appendingPathComponent("settings-\(section.rawValue.lowercased())\(suffix)-\(appearance.rawValue).png"))
                }
            }
        }
        for (name, appearance) in [("high-contrast", NSAppearance.Name.accessibilityHighContrastDarkAqua), ("light-high-contrast", .accessibilityHighContrastAqua)] {
            let presentation = SidePanelPresentation(); presentation.visible = true
            let view = NSHostingView(rootView: SidePanelView(composer: .init(), presentation: presentation, actions: .init(), onClose: {}))
            try await render(view, size: CGSize(width: 440, height: 620), appearance: appearance, to: directory.appendingPathComponent("\(name).png"))
        }
    }
    private func render<V: View>(_ view: NSHostingView<V>, size: CGSize, appearance: NSAppearance.Name, to url: URL, scrollToBottom: Bool = false) async throws {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.appearance = NSAppearance(named: appearance)
        // A fixture window owns its bounds, just as SidePanelController does.
        // Default hosting min/max constraints otherwise resize borderless windows.
        view.sizingOptions = []
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        panel.contentView = container
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        await settle(view)
        // The original island reveals after 65ms and morphs over 480ms.
        if url.lastPathComponent == "island-horizontal-burst.png" {
            try await Task.sleep(for: .milliseconds(650))
            view.layoutSubtreeIfNeeded()
        }
        if url.lastPathComponent.hasPrefix("reader-image-") { try await Task.sleep(for: .milliseconds(750)); view.layoutSubtreeIfNeeded() }
        if scrollToBottom, let scroll = descendants(of: NSScrollView.self, in: view).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let document = scroll.documentView {
            let y = document.isFlipped ? max(0, document.frame.height - scroll.contentView.bounds.height) : 0
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            await settle(view)
        }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
        XCTAssertGreaterThan(data.count, 1000)
        XCTAssertEqual(view.bounds.width, size.width)
        XCTAssertEqual(view.bounds.height, size.height)
    }
    private func descendants<T: NSView>(of type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { descendants(of: type, in: $0) }
    }
    private func settle(_ view: NSView?) async {
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(25)); view?.layoutSubtreeIfNeeded() }
    }
}

private struct PanelVisualCapturer: WindowScreenshotCapturing {
    func capture(_ target: SceneTarget) async throws -> SceneImage {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        return SceneImage(png: png, width: 1, height: 1, capturedAt: Date(timeIntervalSince1970: 1800000001))
    }
}
