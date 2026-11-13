import AppKit
import SwiftUI
import XCTest
@testable import DynamicNotchKit
@testable import IslandUI
import IslandCore
@testable import Oko

@MainActor
final class NativePanelIntegrationTests: XCTestCase {
    func testAttachmentPreviewAndVisibleRemoveUseIndependentNativeTargets() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("build.log")
        try Data("Fixture build error".utf8).write(to: source)
        let composer = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        composer.text = "Keep this draft"
        await composer.stageFiles([source], draftID: composer.draftID)
        let file = try XCTUnwrap(composer.explicitAttachments.first)
        var previews = 0, removals = 0
        let host = NSHostingView(rootView: ConversationAttachmentPill(title: file.name, icon: .file,
            onPreview: { previews += 1 }, onRemove: { removals += 1; composer.removeAttachment(file.id) })
            .fixedSize().padding(4))
        let size = host.fittingSize
        let panel = NSPanel(contentRect: .init(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.contentView = host; panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        await settle(host)
        func click(_ x: CGFloat) throws {
            let point = host.convert(.init(x: x, y: host.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                panel.sendEvent(event)
            }
        }
        try click(16); await settle(host)
        XCTAssertEqual(previews, 1); XCTAssertEqual(removals, 0)
        XCTAssertEqual(composer.explicitAttachments.count, 1)
        try click(host.bounds.maxX - 16); await settle(host)
        XCTAssertEqual(previews, 1); XCTAssertEqual(removals, 1)
        XCTAssertTrue(composer.explicitAttachments.isEmpty)
        XCTAssertEqual(composer.text, "Keep this draft")
    }

    func testNotchPreviewUsesExistingPanelAndKeepsDraftAndEditor() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(), presentation = SidePanelPresentation()
        composer.text = "Preserve this draft"
        let suite = "AttachmentPreviewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = SidePanelController(composer: composer, actions: .init(), presentation: presentation,
            defaults: defaults)
        defer { controller.hide() }
        controller.show(focusComposer: false)
        let window = try XCTUnwrap(controller.nativeWindow())
        await settle(window.contentView)
        let editor = try XCTUnwrap(descendants(of: ComposerTextView.self, in: window.contentView).first)
        let draft = composer.draftID
        presentation.settingsPresented = true; await settle(window.contentView)
        let preview = SidePanelPreview(path: "/fixture/missing.log", title: "build.log", isImage: false)
        controller.showPreview(preview); await settle(window.contentView)
        XCTAssertTrue(window === controller.nativeWindow())
        XCTAssertEqual(presentation.preview?.id, preview.id)
        XCTAssertFalse(presentation.settingsPresented)
        XCTAssertEqual(composer.draftID, draft); XCTAssertEqual(composer.text, "Preserve this draft")
        XCTAssertTrue(editor === descendants(of: ComposerTextView.self, in: window.contentView).first)
        controller.hide()
        XCTAssertNil(presentation.preview)
    }

    func testSharedAttachmentPillsRenderInNotchAndPanel() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/attachment-pills")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("A long filename that keeps the remove control visible.log")
        try Data("Fixture build error".utf8).write(to: file)
        let composer = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        composer.text = "What is this error about?"
        await composer.stageFiles([file], draftID: composer.draftID)
        let presentation = SidePanelPresentation()
        let island = IslandController(eventSource: IslandActivitySource()) { _ in }
        defer { island.stop() }
        let row = NSHostingView(rootView: SidePanelPillLayout {
            ConversationAttachmentPill(title: "Screenshot.png", icon: .screenshot, onPreview: {}, onRemove: {})
            ConversationAttachmentPill(title: "reference.png", icon: .image, onPreview: {}, onRemove: {})
            ConversationAttachmentPill(title: file.lastPathComponent, icon: .file, onPreview: {}, onRemove: {})
        }.padding(12).frame(width: 360).background(Color(nsColor: SidePanelTokens.canvas)))
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try await render(row, size: .init(width: 360, height: 110), appearance: appearance,
                to: directory.appendingPathComponent("pills-\(appearance.rawValue).png"))
        }
        let notch = NSHostingView(rootView: IslandComposer(composer: composer, presentation: presentation,
            controller: island, actions: .init()).padding(8).frame(width: 448).background(.black))
        try await render(notch, size: .init(width: 448, height: notch.fittingSize.height), appearance: .darkAqua,
            to: directory.appendingPathComponent("notch.png"), fitHeightAfterLayout: true)
        let panel = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation,
            actions: .init(), onClose: {}).frame(width: 360, height: 360))
        try await render(panel, size: .init(width: 360, height: 360), appearance: .darkAqua,
            to: directory.appendingPathComponent("panel.png"))
    }

    func testNotchSubmissionAndBottomButtonInMountedReader() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/notch-scroll-2026-11-11")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for scenario in ["short", "short-retained", "long-bottom", "long-reading", "long-composer"] {
            let long = scenario.hasPrefix("long")
            let composer = ComposerModel(), presentation = SidePanelPresentation()
            let source = IslandActivitySource()
            var messages: [IslandMessage] = [
                .init(id: "u1", kind: .user, text: "Existing question"),
                .init(id: "a1", kind: .assistant, text: long ? (1...40).map { "Response line \($0)." }.joined(separator: "\n\n") : "Existing answer.")]
            var island: IslandController!
            let actions = SidePanelActions(onSend: {
                guard let submission = composer.takeSubmission() else { return }
                messages.append(.init(id: "u2", kind: .user, text: submission.text))
                island.dispatch(.agent(.snapshotChanged(.init(id: "turn2", revision: 2, phase: .working,
                    conversationID: "chat", messages: messages))))
            })
            island = IslandController(eventSource: source,
                responseContent: { AnyView(IslandResponseView(text: $0)) },
                composerContent: { controller in AnyView(IslandComposer(composer: composer,
                    presentation: presentation, controller: controller, actions: actions)) }) { _ in }
            island.start(observeDesktop: false)
            island.dispatch(.interaction(.displayChanged(.physicalNotch)))
            island.dispatch(.agent(.snapshotChanged(.init(id: "turn1", revision: 1, phase: .completed,
                conversationID: "chat", messages: messages))))
            island.dispatch(.interaction(.pointerEntered))
            island.dispatch(.interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(island.state.dwellToken))))
            if scenario == "short-retained" { island.measureReader(island.readingHeight) }
            let host = NSHostingView(rootView: IslandDetailCard(controller: island).frame(maxHeight: .infinity, alignment: .top).background(.black))
            host.sizingOptions = []
            let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 448, height: 540),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false; panel.appearance = NSAppearance(named: .darkAqua)
            let container = NSView(frame: .init(x: 0, y: 0, width: 448, height: 540))
            host.frame = container.bounds; container.addSubview(host); panel.contentView = container
            panel.orderFrontRegardless()
            defer { panel.orderOut(nil); panel.contentView = nil; island.stop() }
            try await Task.sleep(for: .milliseconds(700)); host.layoutSubtreeIfNeeded()
            let reader = try XCTUnwrap(descendants(of: IslandReaderScrollView.self, in: host).first)
            let editor = try XCTUnwrap(descendants(of: ComposerTextView.self, in: host).first)
            if scenario == "long-reading" {
                reader.contentView.scroll(to: .init(x: 0, y: 60)); reader.reflectScrolledClipView(reader.contentView)
                let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: 2, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
                reader.scrollWheel(with: wheel)
                try await Task.sleep(for: .milliseconds(100))
                let buttonImage = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: buttonImage)
                try buttonImage.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("button-before.png"))
                let readerRect = reader.convert(reader.bounds, to: host)
                let buttonPoint = NSPoint(x: readerRect.midX, y: host.isFlipped ? readerRect.maxY - 21 : readerRect.minY + 21)
                let location = host.convert(buttonPoint, to: nil)
                let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime + 0.05, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
                panel.sendEvent(down); panel.sendEvent(up)
                // A trackpad may deliver a final phase event after the click.
                let tail = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: 0, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
                reader.scrollWheel(with: tail)
                try await Task.sleep(for: .milliseconds(700))
                XCTAssertFalse(reader.metrics.hasMoreBelow, "The mounted button must reach the bottom")
                reader.contentView.scroll(to: .init(x: 0, y: 60)); reader.reflectScrolledClipView(reader.contentView)
            }
            composer.text = scenario == "long-composer" ? String(repeating: "A multiline follow-up question.\n", count: 8) : "Next question"
            try await Task.sleep(for: .milliseconds(500)); host.layoutSubtreeIfNeeded()
            var frames: [[String: Double]] = []
            var existingPixels: [UInt32]?
            func capture(_ index: Int) throws {
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if !long {
                    // Compare every pixel occupied by the two existing messages,
                    // excluding the animated eyes, new row and composer.
                    let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                    var pixels: [UInt32] = []
                    for y in Int(40 * scale)..<Int(112.5 * scale) {
                        for x in Int(16 * scale)..<Int(432.5 * scale) {
                            let c = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            pixels.append(UInt32((c.redComponent * 255).rounded()) << 16 |
                                UInt32((c.greenComponent * 255).rounded()) << 8 | UInt32((c.blueComponent * 255).rounded()))
                        }
                    }
                    if let existingPixels { XCTAssertEqual(pixels, existingPixels, "Existing message pixels changed in \(scenario) frame \(index)") }
                    else { existingPixels = pixels }
                }
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to:
                    directory.appendingPathComponent("\(scenario)-\(String(format: "%02d", index)).png"))
                frames.append(["offset": reader.metrics.offset, "content": reader.metrics.contentHeight,
                    "hostHeight": reader.host.frame.height, "viewport": reader.metrics.viewportHeight,
                    "generation": Double(reader.contentGeneration)])
            }
            try capture(0)
            let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            editor.keyDown(with: enter)
            for index in 1...40 { try capture(index); try await Task.sleep(for: .milliseconds(16)) }
            try JSONSerialization.data(withJSONObject: frames, options: [.prettyPrinted, .sortedKeys]).write(to:
                directory.appendingPathComponent("\(scenario)-frames.json"))
            XCTAssertEqual(messages.count, 3)
            XCTAssertFalse(reader.metrics.hasMoreBelow, "An accepted submission must resume bottom following")
            let offsets = frames.compactMap { $0["offset"] }
            for pair in zip(offsets, offsets.dropFirst()) {
                XCTAssertGreaterThanOrEqual(pair.1 + 0.5, pair.0, "Submission scrolling must not reverse direction")
            }
        }
    }

    func testNotchCommandResultsSitAboveComposerAndKeyboardScrollStaysClipped() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(), presentation = SidePanelPresentation(), menu = SlashCommandMenu()
        composer.text = "/screenshot"
        XCTAssertEqual(menu.matches(composer: composer, presentation: presentation).count, 1)
        let host = NSHostingView(rootView: VStack(spacing: 0) {
            Color.black.frame(height: 40)
            IslandSlashMenu(menu: menu, composer: composer, presentation: presentation, actions: .init(), height: 180)
            Color.black.frame(height: 44)
        }.frame(width: 432).background(.black))
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/notch-refinement-2026-11-11")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func capture(_ name: String) async throws -> NSBitmapImageRep {
            let url = directory.appendingPathComponent(name + ".png")
            try await render(host, size: .init(width: 432, height: 264), appearance: .darkAqua, to: url)
            return try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
        }
        func brightPixels(_ bitmap: NSBitmapImageRep, top: CGFloat, bottom: CGFloat) -> Int {
            let scale = CGFloat(bitmap.pixelsHigh) / 264
            var count = 0
            for y in Int(top * scale)..<Int(bottom * scale) {
                for x in 0..<bitmap.pixelsWide {
                    if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.redComponent > 0.4 { count += 1 }
                }
            }
            return count
        }
        let single = try await capture("single-command")
        XCTAssertEqual(brightPixels(single, top: 0, bottom: 170), 0, "Unused menu space stays above a single result")
        XCTAssertGreaterThan(brightPixels(single, top: 175, bottom: 220), 50, "The matching result sits next to the composer")
        composer.text = "/"; menu.selection = nil
        await settle(host)
        let count = menu.matches(composer: composer, presentation: presentation).count
        for index in 1..<count { menu.index = index; await settle(host) }
        let scrolled = try await capture("commands-keyboard-bottom")
        XCTAssertEqual(brightPixels(scrolled, top: 0, bottom: 39), 0, "Keyboard scrolling cannot draw rows in the notch header")
        XCTAssertGreaterThan(brightPixels(scrolled, top: 40, bottom: 220), 50)
        XCTAssertEqual(brightPixels(scrolled, top: 221, bottom: 264), 0, "Rows cannot draw over the composer")
    }

    func testNotchRequestsKeepLayoutAndConfirmResolvedDecisions() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let requests = InteractionRequestStore(), composer = ComposerModel(), presentation = SidePanelPresentation()
        let context = ResourcePermissionContext(conversationID: UUID(), runID: UUID(), threadID: "fixture", turnID: "fixture", connectionID: UUID())
        let source = IslandActivitySource()
        let island = IslandController(eventSource: source, requestContent: { id in
            AnyView(InteractionRequestCard(store: requests, id: UUID(uuidString: id)!, inNotch: true, permissionDecision: { _, _ in }))
        }, composerContent: { controller in
            AnyView(IslandComposer(composer: composer, presentation: presentation, controller: controller, actions: .init()))
        }) { _ in }
        island.start(observeDesktop: false); defer { island.stop() }
        island.dispatch(.interaction(.displayChanged(.physicalNotch)))
        island.dispatch(.interaction(.pointerEntered))
        island.dispatch(.interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(island.state.dwellToken))))
        let params = CodexJSON.object(["questions": .array([.object([
            "id": .string("destination"), "question": .string("Where should I save the result?"), "isOther": .bool(true),
            "options": .array([.object(["label": .string("Downloads"), "description": .string("Keep it on this Mac")]),
                .object(["label": .string("Project folder"), "description": .string("Keep it with the source")])])])])])
        let pending = Task { await requests.request(params, context: context) }
        defer { pending.cancel() }
        for _ in 0..<100 where requests.latest == nil { await Task.yield() }
        let prompt = try XCTUnwrap(requests.latest)
        island.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 1, phase: .awaitingInput,
            request: "Save the release notes.", requestPrompt: .init(id: prompt.id.uuidString, title: "Input needed", detail: "Destination"),
            conversationID: context.conversationID.uuidString))))
        island.dispatch(.agent(.notificationReceived(.init(id: "question", interactionID: "turn", title: "Input needed", detail: "Destination", severity: .progress, requiresAttention: true, requestID: prompt.id.uuidString))))
        let host = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black))
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/notch-signature-2026-11-11")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        requests.update(prompt.id, question: "destination", answer: "Downloads")
        try await render(host, size: .init(width: IslandLayout.width, height: 400), appearance: .darkAqua,
                         to: directory.appendingPathComponent("question.png"), fitHeightAfterLayout: true)
        let reader = try XCTUnwrap(descendants(of: IslandReaderScrollView.self, in: host).first)
        let height = island.readerViewportHeight
        requests.submit(prompt.id)
        let answer = await pending.value
        XCTAssertEqual(answer["answers"]["destination"]["answers"], .array([.string("Downloads")]))
        let receipt = try XCTUnwrap(requests.currentReceipt)
        island.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 2, phase: .working,
            request: "Save the release notes.", conversationID: context.conversationID.uuidString,
            requestReceipt: .init(id: receipt.id.uuidString, kind: .notice, text: receipt.title)))))
        try await render(host, size: .init(width: IslandLayout.width, height: host.bounds.height), appearance: .darkAqua,
                         to: directory.appendingPathComponent("receipt.png"), fitHeightAfterLayout: true)
        XCTAssertTrue(reader === descendants(of: IslandReaderScrollView.self, in: host).first)
        XCTAssertNil(island.state.headerCue, "A resolved question must not still ask for input above its receipt")
        XCTAssertEqual(island.readerViewportHeight, height, "Resolving a request must not shrink the engaged notch")
    }

    func testNotchComposerUsesSharedDraftAndNativeSlashIME() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(), presentation = SidePanelPresentation()
        var sent: [String] = [], spoken: [String] = []
        let menu = SlashCommandMenu()
        presentation.update(timeline: .init(items: [.init(id: "a1", itemID: "a1", kind: .assistant, text: "A selectable answer")]), agent: .init())
        let actions = SidePanelActions(onSend: { if let value = composer.takeSubmission() { sent.append(value.text) } }, onSpeak: { spoken.append($0.id) })
        let source = IslandActivitySource()
        let island = IslandController(eventSource: source,
            responseContent: { AnyView(IslandResponseView(text: $0)) }, composerContent: { controller in
                AnyView(IslandComposer(composer: composer, presentation: presentation, controller: controller, menu: menu, actions: actions))
            }, commandContent: { _, height in
                AnyView(IslandSlashMenu(menu: menu, composer: composer, presentation: presentation, actions: actions, height: height))
            }) { _ in }
        island.start(observeDesktop: false); defer { island.stop() }
        island.dispatch(.interaction(.displayChanged(.physicalNotch)))
        island.dispatch(.agent(.snapshotChanged(.init(id: "answer", revision: 1, conversationID: "chat", messages: [
            .init(id: "a1", kind: .assistant, text: "A selectable answer", canSpeak: true)]))))
        island.dispatch(.interaction(.pointerEntered))
        island.dispatch(.interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(island.state.dwellToken))))
        let host = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black))
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: IslandLayout.width, height: 220),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.close() }
        await settle(host)
        let editor = try XCTUnwrap(descendants(of: ComposerTextView.self, in: host).first)
        XCTAssertEqual(editor.focusRingType, .none)
        XCTAssertEqual(editor.font?.familyName, "Geist")
        editor.insertText("/sp", replacementRange: NSRange(location: 0, length: 0)); await settle(host)
        XCTAssertEqual(editor.string, "/sp")
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        editor.keyDown(with: enter); await settle(host)
        XCTAssertEqual(spoken, ["a1"])
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(composer.text.isEmpty)
        let oneLineHeight = editor.enclosingScrollView!.bounds.height
        composer.text = String(repeating: "A longer line of a thoughtful question.\n", count: 5); await settle(host)
        XCTAssertGreaterThan(editor.enclosingScrollView!.bounds.height, oneLineHeight * 2)
        XCTAssertFalse(editor.enclosingScrollView!.hasVerticalScroller)
        composer.text = String(repeating: "A longer line of a thoughtful question.\n", count: 20); await settle(host)
        XCTAssertEqual(editor.enclosingScrollView!.bounds.height, IslandLayout.composerMaximumHeight, accuracy: 1)
        XCTAssertTrue(editor.enclosingScrollView!.hasVerticalScroller)
        composer.text = "A shared draft"; await settle(host)
        XCTAssertFalse(editor.enclosingScrollView!.hasVerticalScroller)
        editor.keyDown(with: enter); await settle(host)
        XCTAssertEqual(sent, ["A shared draft"])
        XCTAssertTrue(editor === descendants(of: ComposerTextView.self, in: host).first)
        editor.setMarkedText("漢", selectedRange: .init(location: 1, length: 0), replacementRange: .init(location: 0, length: 0))
        editor.keyDown(with: enter); await settle(host)
        XCTAssertEqual(sent.count, 1, "IME confirmation must not submit the draft")
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/notch-signature-2026-11-11")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        editor.unmarkText(); composer.text = "Follow up"; await settle(host)
        try await render(host, size: .init(width: IslandLayout.width, height: host.fittingSize.height), appearance: .darkAqua,
                         to: directory.appendingPathComponent("composer.png"), fitHeightAfterLayout: true)
        composer.text = "/"; await settle(host)
        try await render(host, size: .init(width: IslandLayout.width, height: host.fittingSize.height), appearance: .darkAqua,
                         to: directory.appendingPathComponent("commands.png"), fitHeightAfterLayout: true)
    }
    func testNotchRequestContextFixturesAndHeaderReplacementRetainReader() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/composer-fade-request-alignment-2026-10-29")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = IslandActivitySource()
        let requests = InteractionRequestStore()
        let permissionID = UUID()
        requests.syncPermissions([.init(id: permissionID,
            context: .init(conversationID: UUID(), runID: UUID(), threadID: "fixture", turnID: "fixture", connectionID: UUID()),
            title: "Downloads", detail: "Read files in Downloads for the task you requested.",
            resourcesSummary: "Downloads · Read", reason: nil, command: nil)])
        let island = IslandController(eventSource: source, requestContent: { _ in
            AnyView(InteractionRequestCard(store: requests, id: permissionID, inNotch: true, permissionDecision: { _, _ in }))
        }, responseContent: { AnyView(IslandResponseView(text: $0)) }) { _ in }
        island.start(observeDesktop: false); defer { island.stop() }
        island.dispatch(.interaction(.displayChanged(.physicalNotch)))
        let prompt = "Compare the release options and recommend one, keeping reliability and the first user experience in mind."
        let markdown = """
        I’d release the **smaller, verified build** first.

        It gives you a stable foundation while the broader changes get acceptance testing.

        - Keep the current speech policy.
        - Verify interruption and recovery.

        ```swift
        let response = try await service.run(request)
        print(response.text)
        ```

        | Surface | Purpose |
        | --- | --- |
        | Notch | Current request and answer |
        | Panel | Full history and settings |

        हिन्दी and English stay readable together.
        """
        let answer = IslandResponse(id: "answer", requestID: "input", request: prompt, text: markdown)
        let scenes: [(String, IslandActivitySnapshot, IslandNotification?)] = [
            ("answer", .init(id: "request", revision: 1, phase: .completed, request: prompt, requestID: "input", response: answer), nil),
            ("listening", .init(id: "voice", revision: 2, phase: .listening, inputLevel: 0.7, microphoneActive: true,
                canStop: true, request: String(repeating: "Create a calm cover image with one cobalt signal and space around it. ", count: 4)), nil),
            ("finalizing", .init(id: "voice", revision: 3, phase: .transcribing, canStop: true,
                request: "Create a calm cover image with one cobalt signal and space around it."), nil),
            ("working", .init(id: "request", revision: 4, phase: .working, canStop: true,
                request: prompt, work: [.init(id: "image", title: "Generating image", symbol: "photo")], requestID: "input"), nil),
            ("error-cue", .init(id: "request", revision: 5, phase: .failed, request: "Create a cover image for the release notes.",
                requestID: "new-input", response: answer), .init(id: "failed", interactionID: "request", title: "Couldn’t connect", detail: "Local proxy", severity: .failure)),
            ("speaking", .init(id: "request", revision: 6, phase: .speaking, canStop: true, request: prompt,
                requestID: "input", response: answer, playbackActive: true), nil),
            ("interrupted", .init(id: "request", revision: 7, phase: .interrupted, request: prompt,
                requestID: "input", response: answer), .init(id: "interrupted", interactionID: "request", title: "Interrupted", detail: "", severity: .progress, symbol: "pause.circle")),
            ("new-conversation", .init(id: "empty", revision: 8, greeting: "Hi 👋 Aryaveer, how can I help you?"), nil),
            ("access-request", .init(id: "access", revision: 9, phase: .awaitingInput, canStop: true,
                request: "Read the release notes in Downloads.", requestPrompt: .init(id: permissionID.uuidString,
                    title: "Access requested", detail: "Downloads")), nil)
        ]
        for (name, snapshot, event) in scenes {
            // Each scene starts without a previous fixture's attention token.
            if let token = island.state.attentionToken { island.dispatch(.interaction(.attentionDeadlineReached(token: token))) }
            island.dispatch(.agent(.snapshotChanged(snapshot)))
            if let event { island.dispatch(.agent(.notificationReceived(event))) }
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let view = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black))
                let size = CGSize(width: IslandLayout.width, height: view.fittingSize.height)
                XCTAssertLessThanOrEqual(size.height, 416)
                try await render(view, size: size, appearance: appearance,
                    to: directory.appendingPathComponent("\(name)-\(appearance == .aqua ? "light" : "dark").png"),
                    fitHeightAfterLayout: name == "access-request")
            }
        }
        island.dispatch(.agent(.snapshotChanged(.init(id: "reader", revision: 20, phase: .working,
            request: prompt, requestID: "input", response: answer))))
        island.dispatch(.interaction(.pointerEntered))
        island.dispatch(.interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(island.state.dwellToken))))
        island.measureReader(island.readingHeight)
        let view = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black))
        let size = CGSize(width: IslandLayout.width, height: view.fittingSize.height)
        try await render(view, size: size, appearance: .darkAqua, to: directory.appendingPathComponent("reader-expanded.png"))
        let reader = try XCTUnwrap(descendants(of: IslandReaderScrollView.self, in: view).first)
        reader.contentView.scroll(to: CGPoint(x: 0, y: 45)); reader.reflectScrolledClipView(reader.contentView)
        let offset = reader.contentView.bounds.minY
        island.dispatch(.agent(.notificationReceived(.init(id: "header-only", interactionID: "reader", title: "Couldn’t connect", detail: "Local proxy", severity: .failure))))
        await settle(view)
        let after = try XCTUnwrap(descendants(of: IslandReaderScrollView.self, in: view).first)
        XCTAssertTrue(reader === after); XCTAssertEqual(after.contentView.bounds.minY, offset, accuracy: 1)
        XCTAssertEqual(island.readerViewportHeight, island.readingHeight)
        island.dispatch(.interaction(.attentionDeadlineReached(token: try XCTUnwrap(island.state.attentionToken))))
        await settle(view)
        XCTAssertEqual(island.state.presentation, .details)
        XCTAssertTrue(reader === descendants(of: IslandReaderScrollView.self, in: view).first)
        XCTAssertEqual(reader.contentView.bounds.minY, offset, accuracy: 1)
        try await render(view, size: size, appearance: .darkAqua, to: directory.appendingPathComponent("reader-after-cue-expiry.png"))
        let accessible = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black))
        try await render(accessible, size: size, appearance: .darkAqua,
            to: directory.appendingPathComponent("reader-standard-appearance.png"))
        island.dispatch(.agent(.notificationReceived(.init(id: "camera-cue", interactionID: "reader",
            title: "Couldn’t connect", detail: "Local proxy", severity: .failure))))
        let cameraBand = NSHostingView(rootView: IslandTopBand(controller: island, cameraWidth: 180, height: 32).background(.black))
        try await render(cameraBand, size: CGSize(width: IslandLayout.width, height: 32), appearance: .darkAqua,
            to: directory.appendingPathComponent("camera-exclusion-band.png"))
        let request = NSHostingView(rootView: IslandRequestText(
            text: "can you run one harmless exec_command tool with wait of 1 minute - and after that one search...",
            availableWidth: 380)
            .padding(10).frame(width: IslandLayout.width).background(.black))
        try await render(request, size: CGSize(width: IslandLayout.width, height: request.fittingSize.height), appearance: .darkAqua,
                         to: directory.appendingPathComponent("request-wrapping-reproduction.png"))
    }
    func testTrailingAttachmentRowsKeepTheirRightEdgeAfterWrapping() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let probes = AttachmentPlacementProbes()
        let host = NSHostingView(rootView: SidePanelPillLayout(spacing: 6, trailing: true) {
            AttachmentPlacementView(probes: probes, name: "first").frame(width: 120, height: 28)
            AttachmentPlacementView(probes: probes, name: "second").frame(width: 90, height: 28)
            AttachmentPlacementView(probes: probes, name: "third").frame(width: 60, height: 28)
        }.frame(width: 200, alignment: .trailing))
        host.frame = NSRect(x: 0, y: 0, width: 200, height: host.fittingSize.height)
        await settle(host)
        let first = try XCTUnwrap(probes.views["first"])
        let second = try XCTUnwrap(probes.views["second"])
        let third = try XCTUnwrap(probes.views["third"])
        let a = first.convert(first.bounds, to: host)
        let b = second.convert(second.bounds, to: host)
        let c = third.convert(third.bounds, to: host)
        XCTAssertEqual(a.maxX, 200, accuracy: 1)
        XCTAssertEqual(c.maxX, 200, accuracy: 1)
        XCTAssertEqual(b.minY, c.minY, accuracy: 1)
        XCTAssertEqual(c.minX - b.maxX, 6, accuracy: 1)
        XCTAssertGreaterThan(abs(a.minY - b.minY), 20)

        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/composer-fade-request-alignment-2026-10-29")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("companion-alignment-fixture.txt")
        try Data("Fixture attachment".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let presentation = SidePanelPresentation()
        let item = CodexTimelineItem(id: "aligned-user", itemID: "aligned-user", kind: .user,
            text: "Please review these two attachments and give me a concise overview of the changes.",
            attachments: [.init(id: UUID(), name: "Release notes.txt", path: file.path, kind: .file, createdAt: .distantPast),
                          .init(id: UUID(), name: "Specification.txt", path: file.path, kind: .file, createdAt: .distantPast)])
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let row = NSHostingView(rootView: SidePanelMessageRow(item: item, markdown: presentation.markdown(for: item),
                presentation: presentation, actions: .init(), onPreview: { _ in }, availableWidth: 380)
                .padding(10).frame(width: 400).background(Color(nsColor: SidePanelTokens.canvas)))
            try await render(row, size: CGSize(width: 400, height: row.fittingSize.height), appearance: appearance,
                             to: directory.appendingPathComponent("human-attachments-\(appearance == .aqua ? "light" : "dark").png"))
        }
    }

    func testToolDetailsUseOneSelectableViewportWithFloatingCopy() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/composer-fade-request-alignment-2026-10-29")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let text = "Arguments\n{\n  \"command\": \"swift test\"\n}\n\nResult\n" +
            (1...25).map { "Test \($0) passed; output remains selectable and scrollable." }.joined(separator: "\n")
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for bottom in [false, true] {
                let host = NSHostingView(rootView: SidePanelToolDetails(text: text)
                    .padding(12).frame(width: 440).background(Color(nsColor: SidePanelTokens.surface)))
                try await render(host, size: CGSize(width: 440, height: 264), appearance: appearance,
                    to: directory.appendingPathComponent("tool-details-\(bottom ? "bottom" : "top")-\(appearance == .aqua ? "light" : "dark").png"),
                    scrollToBottom: bottom)
                let scrolls = descendants(of: NSScrollView.self, in: host)
                XCTAssertEqual(scrolls.count, 1, "Arguments and results share one scroll owner")
                let scroll = try XCTUnwrap(scrolls.first)
                XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).frame.height, scroll.contentView.bounds.height)
            }
        }
        let short = NSHostingView(rootView: SidePanelToolDetails(text: "Result\nDone").frame(width: 400))
        short.frame = NSRect(x: 0, y: 0, width: 400, height: IslandDesignTokens.toolDetailMaximumHeight)
        await settle(short)
        XCTAssertLessThan(short.fittingSize.height, IslandDesignTokens.toolDetailMaximumHeight,
                          "Short output must not reserve a large blank tool viewport")

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for bottom in [false, true] {
                let composer = ComposerModel()
                let presentation = SidePanelPresentation()
                let messages = (0..<8).map { i in
                    CodexTimelineItem(id: "fade-\(i)", itemID: "fade-\(i)", kind: .assistant,
                        text: "Response \(i + 1)\n\n" + String(repeating: "The transcript scrolls beneath the shared edge fade while toolbar pills stay visible. ", count: 3))
                }
                presentation.update(timeline: .init(items: messages), agent: .init())
                let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation,
                    actions: .init(), onClose: {}))
                try await render(host, size: CGSize(width: 440, height: 620), appearance: appearance,
                    to: directory.appendingPathComponent("panel-fades-\(bottom ? "bottom" : "top")-\(appearance == .aqua ? "light" : "dark").png"),
                    scrollToBottom: bottom, scrollToTop: !bottom)
            }
        }
    }

    func testMovablePanelRetainsWindowEditorAndDraftThroughSettingsAndHide() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(); composer.text = "A draft that must survive"
        let presentation = SidePanelPresentation()
        presentation.update(timeline: .init(items: (0..<30).map { index in
            .init(id: "message-\(index)", turnID: "turn-\(index)", itemID: "message-\(index)", kind: .assistant,
                  text: "Message \(index): A long conversation preserves reading position across settings and hiding.")
        }), agent: .init())
        let defaults = UserDefaults(suiteName: "NativePanel." + UUID().uuidString)!
        let settingsCoordinator = AppCoordinator()
        let controller = SidePanelController(composer: composer, actions: .init(), presentation: presentation, defaults: defaults,
                                             settingsContent: { AnyView(SettingsView(coordinator: settingsCoordinator)) })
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
        XCTAssertNil(window.attachedSheet, "Settings occupies the same panel content plane")
        XCTAssertTrue(descendants(of: NSTextView.self, in: root).contains(where: { $0 === editor }))
        XCTAssertEqual(window.frame, frame)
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
        for _ in 0..<3 {
            controller.show(focusComposer: true)
            await settle(root)
            XCTAssertTrue(window.isKeyWindow, "Explicit composer focus should make this fixture panel key")
            XCTAssertTrue(window.firstResponder === editor)
            presentation.settingsPresented = true
            await settle(root)
            XCTAssertNil(window.attachedSheet)
            XCTAssertFalse(window.firstResponder === editor, "The hidden chat editor cannot keep keyboard focus in Settings")
            XCTAssertFalse(editor.acceptsFirstResponder, "Settings excludes the mounted editor from keyboard focus")
            XCTAssertFalse(editor.canBecomeKeyView, "Tab navigation cannot return to the hidden editor")
            XCTAssertEqual(scroll.contentView.bounds.origin, readingPosition)
            presentation.settingsPresented = false
            await settle(root)
            XCTAssertTrue(window.firstResponder === editor, "Back restores focus to the same native editor")
            XCTAssertTrue(editor.acceptsFirstResponder)
            XCTAssertEqual(composer.text, "A draft that must survive")
            XCTAssertEqual(scroll.contentView.bounds.origin, readingPosition)
            XCTAssertEqual(window.frame, frame)
        }
        XCTAssertFalse(presentation.settingsPresented)
    }
    func testPanelMountsOneWindowGlassOnlyWhileVisible() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(), presentation = SidePanelPresentation()
        presentation.visible = true
        let view = SidePanelView(composer: composer, presentation: presentation, actions: .init(), onClose: {})
        let bounds = CGRect(x: 0, y: 0, width: 440, height: 620)
        let panel = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.contentView = host; host.frame = bounds
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        func windowMaterials() -> [NSVisualEffectView] {
            descendants(of: NSVisualEffectView.self, in: host).filter { $0.blendingMode == .behindWindow }
        }
        await settle(host)
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        XCTAssertEqual(windowMaterials().count, solid ? 0 : 1)
        presentation.visible = false
        await settle(host)
        XCTAssertTrue(windowMaterials().isEmpty)
    }

    func testFreshControllerFirstOpenShowsEmptyGreetingWithMountedSettings() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let presentation = SidePanelPresentation()
        presentation.activity = .init(greeting: "Hi 👋 Aryaveer, how can I help you?")
        let coordinator = AppCoordinator()
        let suite = "NativePanel.FirstOpen." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = SidePanelController(composer: .init(), actions: .init(), presentation: presentation,
            defaults: defaults, settingsContent: {
                AnyView(SettingsView(coordinator: coordinator,
                    permissionSnapshot: .init(microphone: .denied, screen: .denied, accessibility: .denied),
                    applicationSnapshot: []))
            })
        defer { controller.hide() }
        // Production creates its NSPanel with a zero content rect, mounts both
        // content planes, then assigns the remembered size on first show.
        controller.show(focusComposer: false)
        let panel = try XCTUnwrap(controller.nativeWindow())
        let root = try XCTUnwrap(panel.contentView)
        await settle(root)
        let probe = try XCTUnwrap(descendants(of: SidePanelScrollProbe.self, in: root).first)
        let scroll = try XCTUnwrap(probe.enclosingScrollView)
        XCTAssertFalse(presentation.settingsPresented)
        let viewportFrame = root.convert(scroll.bounds, from: scroll)
        let topGap = root.isFlipped ? viewportFrame.minY - root.bounds.minY : root.bounds.maxY - viewportFrame.maxY
        XCTAssertLessThanOrEqual(abs(topGap), 1, "Transcript must extend behind the floating header, without a reserved toolbar strip")
        XCTAssertGreaterThan(scroll.contentView.bounds.height, 128)
        assertTranscriptContentVisible(in: root, viewport: scroll)
    }

    func testEmptyConversationAfterHistoryKeepsGreetingVisible() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel()
        let presentation = SidePanelPresentation()
        presentation.activity = .init(greeting: "Hi 👋 Aryaveer, how can I help you?")
        presentation.update(timeline: .init(items: (0..<30).map { index in
            .init(id: "empty-transition-\(index)", itemID: "empty-transition-\(index)", kind: .assistant,
                  text: "History message \(index). A conversation long enough to scroll before starting again.")
        }, conversationID: UUID()), agent: .init())
        let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation,
                                                        actions: .init(), onClose: {}))
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 586, height: 772),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; host.sizingOptions = []
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 586, height: 772))
        host.frame = container.bounds; host.autoresizingMask = [.width, .height]
        container.addSubview(host); panel.contentView = container; panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        await settle(host)
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: host).max {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        })
        if let document = scroll.documentView {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, document.frame.height - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        var emptyTimeline = CodexTimelineSnapshot(conversationID: UUID())
        presentation.update(timeline: emptyTimeline, agent: .init())
        await settle(host)
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/panel-presence-2026-10-29")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("transition-to-empty-586-dark.png"))
        XCTAssertGreaterThan(scroll.contentView.bounds.height, 128)
        XCTAssertLessThanOrEqual(scroll.contentView.bounds.origin.y, 1, "An empty chat has no stale history scroll offset")
        assertTranscriptContentVisible(in: host, viewport: scroll)

        // History hydration can change only isLoading while both item arrays
        // remain empty. That transition must still mount the empty state.
        emptyTimeline.isLoading = true
        presentation.update(timeline: emptyTimeline, agent: .init())
        await settle(host)
        assertTranscriptContentVisible(in: host, viewport: scroll)
        emptyTimeline.isLoading = false
        presentation.update(timeline: emptyTimeline, agent: .init())
        await settle(host)
        let hydratedBitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: hydratedBitmap)
        try XCTUnwrap(hydratedBitmap.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("loading-to-empty-586-dark.png"))
        assertTranscriptContentVisible(in: host, viewport: scroll)
        XCTAssertLessThanOrEqual(scroll.contentView.bounds.origin.y, 1, "Loading-only completion must not retain a stale history scroll offset")
    }
    func testErrorContentDoesNotResizeConversationWindow() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(); composer.text = "Preserve my draft"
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
    func testNativeComposerRemeasuresWrappingWhenWidthChangesWithoutReplacingEditor() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let model = ComposerModel()
        model.text = "A draft remains in the same native text view when the panel becomes narrow. The line wrapping must update its measured composer height without another keystroke."
        var heights = [CGFloat]()
        let parent = SidePanelNativeComposer(text: Binding(get: { model.text }, set: { model.text = $0 }),
            focusRequest: UUID(), commandsVisible: false, onSend: {}, onMoveCommand: { _ in },
            onChooseCommand: {}, onDismissCommands: {}, onFiles: { _ in }, onImage: { _ in },
            onHeight: { heights.append($0) })
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 520, height: 140),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: parent); host.sizingOptions = []
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 140))
        host.frame = container.bounds; container.addSubview(host); panel.contentView = container
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        await settle(host)
        let editor = try XCTUnwrap(descendants(of: ComposerTextView.self, in: host).first)
        let wideHeight = try XCTUnwrap(heights.last)
        host.setFrameSize(CGSize(width: 240, height: 140))
        await settle(host)
        let narrowHeight = try XCTUnwrap(heights.last)
        XCTAssertGreaterThan(narrowHeight, wideHeight, "A width change must remeasure wrapping without new input")
        XCTAssertLessThanOrEqual(narrowHeight, SidePanelTokens.composerMaximumHeight)
        XCTAssertTrue(descendants(of: ComposerTextView.self, in: host).first === editor)
        host.setFrameSize(CGSize(width: 520, height: 140))
        await settle(host)
        XCTAssertEqual(heights.last, wideHeight)
        XCTAssertEqual(editor.string, model.text)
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
            .appendingPathComponent(".test-artifacts/screenshots/panel-presence-2026-10-29/legacy-native-fixtures")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PanelVisual." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for width in [360, 440, 640] {
                for scenario in ["empty", "conversation", "queue-error", "context", "long-answer", "followups", "tool-error", "tool-row"] {
                    let composer = ComposerModel()
                    let presentation = SidePanelPresentation()
                    if scenario != "empty" {
                        composer.text = "Keep the conclusion short."
                        var items: [CodexTimelineItem] = [
                            .init(id: "u", turnID: "turn", itemID: "u", kind: .user, text: "What changed in this document?"),
                            .init(id: "tool", turnID: "turn", itemID: "tool", kind: .tool, title: "Read document", text: "Fixture document read", tool: .init(family: "read")),
                            .init(id: "a", turnID: "turn", itemID: "a", kind: .assistant,
                                  text: "## Three changes worth reviewing\n\n**A smaller first release.** Reliable speech and useful daily tasks come first.\n\n**One conversation.** The notch and panel share your draft, context and history.\n\n```swift\nlet result = await task.value\n```\n\n- Access stays visible.\n- Stop remains available.\n\nहिन्दी and English stay readable together.")
                        ]
                        if scenario == "tool-error" || scenario == "tool-row" {
                            items = [items[0], .init(id: "failed-command", turnID: "turn", itemID: "failed-command", kind: .tool,
                                title: "python3 /Users/fixture/very/long/path/to/codex_sessions.py context fixture-thread-with-a-long-identifier",
                                text: "PermissionError: Operation not permitted. " + String(repeating: "Fixture diagnostic output. ", count: 30),
                                status: scenario == "tool-row" ? "completed" : "failed", tool: .init(family: "commandExecution", exitCode: 1))]
                        }
                        if scenario == "followups" {
                            items = [items[0], items[1],
                                .init(id: "direction1", turnID: "turn", itemID: "direction1", kind: .user,
                                    text: "Check the conclusion first.", delivery: .ingested),
                                .init(id: "after", turnID: "turn", itemID: "after", kind: .tool, title: "Read conclusion", text: "Conclusion checked", tool: .init(family: "read")),
                                .init(id: "direction2", turnID: "turn", itemID: "direction2", kind: .user,
                                    text: "Keep it short.", delivery: .delivered),
                                .init(id: "direction3", itemID: "direction3", kind: .user,
                                    text: "Include the date.", delivery: .sending)]
                        }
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
                        presentation.update(timeline: .init(items: items, turns: [.init(id: "turn", status: scenario == "tool-error" ? "failed" : scenario == "tool-row" ? "inProgress" : "completed", durationMS: 4200)]),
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
            let composer = ComposerModel()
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
        let source = IslandActivitySource()
        let island = IslandController(eventSource: source, responseContent: { AnyView(IslandResponseView(text: $0)) }) { _ in }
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
                greeting: "Hi 👋 Aryaveer, how can I help you?", speechFailure: scenario == "audio-failure" ? "Audio playback failed. The text is available." : nil))))
            for expanded in [false, true] {
                if expanded { island.measureReader(island.readingHeight) }
                let view = NSHostingView(rootView: IslandDetailCard(controller: island).background(.black, in: RoundedRectangle(cornerRadius: 18)))
                let size = CGSize(width: IslandLayout.width, height: view.fittingSize.height)
                XCTAssertLessThanOrEqual(size.height, 832 * IslandLayout.backingHeightFraction, "Reader content stays within the fixed native envelope")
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
            for section in SettingsView.Section.allCases {
                for width in [360, 420, 440, 520] {
                    let view = NSHostingView(rootView: SettingsView(coordinator: AppCoordinator(), initialSection: section))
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
    /// Actual AppKit/SwiftUI views, isolated from microphone, speech, agent and
    /// account services. Fixture projections affect rendering only.
    func testPresenceNativeVisualFixtures() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".test-artifacts/screenshots/panel-presence-2026-10-29")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PresenceVisual." + UUID().uuidString)
        try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let documentURL = fixtureRoot.appendingPathComponent("Launch plan.md")
        try Data("# Launch plan\nFriday requires approval. The estimate exceeds budget by $2,400.".utf8).write(to: documentURL)
        let settingsCoordinator = AppCoordinator()
        let scenarios = ["empty", "conversation", "code", "long-answer", "context", "working", "working-direction", "listening", "queue-error", "slash", "long-identities"] +
            SettingsView.Section.allCases.map { "settings-" + $0.rawValue.lowercased() }
        var rendered = [String]()
        for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for width in [360, 440, 640] {
                for scenario in scenarios {
                    let fixture = try await presenceFixture(scenario, directory: fixtureRoot, document: documentURL)
                    let section = SettingsView.Section.allCases.first { scenario == "settings-" + $0.rawValue.lowercased() } ?? .general
                    let view = NSHostingView(rootView: SidePanelView(composer: fixture.composer, presentation: fixture.presentation,
                        actions: .init(), onClose: {}, settingsContent: {
                            AnyView(SettingsView(coordinator: settingsCoordinator, initialSection: section,
                                permissionSnapshot: .init(microphone: .allowed, screen: .allowed, accessibility: .allowed),
                                applicationSnapshot: ["com.apple.Safari", "com.apple.TextEdit"]))
                        }))
                    let filename = "\(scenario)-\(width)-\(theme).png"
                    try await render(view, size: CGSize(width: width, height: 620), appearance: appearance, to: directory.appendingPathComponent(filename))
                    rendered.append(filename)
                    if scenario == "long-answer", width == 440, theme == "dark" {
                        let filename = "long-answer-bottom-440-dark.png"
                        try await render(view, size: CGSize(width: width, height: 620), appearance: appearance,
                                         to: directory.appendingPathComponent(filename), scrollToBottom: true)
                        rendered.append(filename)
                    }
                }
            }
        }
        for (name, appearance) in [("named-accessibility-appearance-dark", NSAppearance.Name.accessibilityHighContrastDarkAqua),
                                   ("named-accessibility-appearance-light", .accessibilityHighContrastAqua)] {
            let fixture = try await presenceFixture("conversation", directory: fixtureRoot, document: documentURL)
            let view = NSHostingView(rootView: SidePanelView(composer: fixture.composer, presentation: fixture.presentation, actions: .init(), onClose: {}))
            let filename = "\(name)-440.png"
            try await render(view, size: CGSize(width: 440, height: 620), appearance: appearance, to: directory.appendingPathComponent(filename))
            rendered.append(filename)
        }
        for scenario in ["slash", "listening"] {
            let fixture = try await presenceFixture(scenario, directory: fixtureRoot, document: documentURL)
            let view = NSHostingView(rootView: SidePanelView(composer: fixture.composer, presentation: fixture.presentation, actions: .init(), onClose: {}))
            let filename = "short-height-\(scenario)-360-dark.png"
            try await render(view, size: CGSize(width: 360, height: 360), appearance: .darkAqua, to: directory.appendingPathComponent(filename))
            rendered.append(filename)
        }
        let manifest: [String: Any] = ["date": "2026-10-29", "kind": "native deterministic fixtures", "files": rendered.sorted(),
                                       "hardware": "No microphone, playback, network, account or installed-app actions",
                                       "accessibility": [
                                        "systemReduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                        "systemReduceTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                                        "systemIncreaseContrast": NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                                        "namedAppearanceCoverage": "Named accessibility appearances only; token contrast follows the actual OS preference",
                                        "enabledModeTrials": "Pending when the corresponding system preference is false; fixtures do not alter OS accessibility settings"
                                       ]]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent("manifest.json"))
        XCTAssertEqual(rendered.count, scenarios.count * 6 + 5)
    }

    private func presenceFixture(_ scenario: String, directory: URL, document: URL) async throws -> (composer: ComposerModel, presentation: SidePanelPresentation) {
        let composer = ComposerModel(store: AttachmentStore(root: directory.appendingPathComponent(UUID().uuidString)))
        let presentation = SidePanelPresentation(); presentation.visible = true
        presentation.activity = .init(greeting: "What’s on your mind?")
        var timeline = CodexTimelineSnapshot()
        timeline.workspace = "/fixture/Scratch"
        if scenario == "empty" { timeline.chats = [.init(id: UUID(), workspace: "/fixture/Scratch", preview: "launch plan review", updatedAt: Date(timeIntervalSince1970: 1800000000))] }
        if scenario == "empty" || scenario.hasPrefix("settings-") {
            presentation.update(timeline: timeline, agent: .init())
            presentation.settingsPresented = scenario.hasPrefix("settings-")
            return (composer, presentation)
        }
        let user = CodexTimelineItem(id: "user", turnID: "turn", itemID: "user", kind: .user,
            text: "Summarize this document and flag what needs my attention.")
        var answer = CodexTimelineItem(id: "answer", turnID: "turn", itemID: "answer", kind: .assistant,
            text: "Two things need your attention.\n\n- **Launch date.** Friday is proposed, but approval is still pending.\n\n- **Budget.** The estimate is $2,400 above the approved amount.\n\nEverything else is on track.", status: "completed")
        if scenario == "code" {
            answer.text = "## A quieter surface. A sharper focus.\n\nKeep the content neutral. Let the active control carry the color.\n\n```swift\nButton(action: send) {\n    Image(systemName: \"arrow.up\")\n}\n.buttonStyle(SignalButtonStyle())\n```\n\n| Surface | Purpose |\n| --- | --- |\n| Notch | Live activity |\n| Panel | Full conversation |\n\nहिन्दी and English remain readable together."
        }
        if scenario == "long-answer" {
            answer.text += String(repeating: "\n\nA long response remains selectable and readable while the same native editor keeps your draft. Inline `code`, **emphasis**, and [links](https://example.com) share the conversation measure.", count: 20)
        }
        timeline.items = [user, answer]
        timeline.turns = [.init(id: "turn", status: "completed", durationMS: 8000)]
        var agent = CodexAgentDisplay(phase: .completed)
        if scenario == "context" {
            await composer.stageFiles([document])
            composer.text = "Keep the conclusion short."
            composer.selectSkill(.init(name: "Review", path: "/fixture/skills/review", description: "Review the document"))
            let target = SceneTarget(processID: 42, processLaunchedAt: .distantPast, bundleID: "com.apple.TextEdit",
                application: "TextEdit", windowID: 1, title: "Project brief", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
            let scene = SceneCaptureLease(target: .success(target), capturer: PanelVisualCapturer(),
                store: .init(root: directory.appendingPathComponent("Scenes")), invokedAt: Date(timeIntervalSince1970: 1800000000))
            composer.setScene(scene)
            let evidence = await scene.resolve()
            for _ in 0..<8 { await Task.yield() }
            timeline.items[0].scene = evidence
        }
        if scenario.hasPrefix("working") {
            if scenario == "working-direction" { composer.text = "Focus on the budget." }
            timeline.items.removeLast()
            timeline.items.append(.init(id: "tool", turnID: "turn", itemID: "tool", kind: .tool,
                title: "Reading document", text: "Checking the launch date and budget.", status: "inProgress",
                tool: .init(family: "commandExecution", arguments: .object(["command": .string("cat \"Launch plan.md\"")]), cwd: "/fixture/Scratch")))
            timeline.turns[0].status = "inProgress"; timeline.turns[0].durationMS = nil
            agent.phase = .working; presentation.canStop = true
        }
        if scenario == "queue-error" {
            agent = .init(phase: .failed, error: "The connection was interrupted. Your draft is safe.", queuedQuestions: ["Check the next document"])
            composer.text = "Preserve this draft."
            await composer.stageFiles([directory.appendingPathComponent("missing-file.txt")])
        }
        if scenario == "listening" {
            composer.text = "Keep my draft."
            let id = UUID(); _ = composer.beginVoiceAppend(id)
            composer.updateVoiceAppend(id, display: "And tell me who needs to approve it.")
            presentation.updateVoice(.init(phase: .listening, transcript: "And tell me who needs to approve it.", signalLevel: 0.65, microphoneActive: true))
            presentation.activity = .init(phase: .listening, title: "Listening", inputLevel: 0.65, microphoneActive: true, canStop: true)
            presentation.canStop = true
        }
        if scenario == "long-identities" {
            timeline.workspace = "/fixture/A very long workspace name that must fit within the floating toolbar"
            let longFile = directory.appendingPathComponent("Quarterly launch approval and detailed budget review notes.md")
            try Data("Fixture attachment".utf8).write(to: longFile)
            await composer.stageFiles([longFile])
            composer.text = "Keep this draft."
        }
        if scenario == "slash" { composer.text = "/" }
        presentation.update(timeline: timeline, agent: agent)
        return (composer, presentation)
    }

    private func render<V: View>(_ view: NSHostingView<V>, size: CGSize, appearance: NSAppearance.Name, to url: URL, scrollToBottom: Bool = false, scrollToTop: Bool = false, fitHeightAfterLayout: Bool = false) async throws {
        var expectedHeight = size.height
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
        if fitHeightAfterLayout {
            for _ in 0..<3 {
                // sizingOptions=[] intentionally disables intrinsic sizing for
                // fixed fixture windows. Opt back in only for this measurement.
                view.sizingOptions = [.intrinsicContentSize]
                view.invalidateIntrinsicContentSize(); view.layoutSubtreeIfNeeded()
                let height = ceil(view.fittingSize.height)
                view.sizingOptions = []
                XCTAssertGreaterThan(height, 0)
                XCTAssertLessThanOrEqual(height, 832 * IslandLayout.backingHeightFraction, "Settled request content must fit the native envelope")
                expectedHeight = height
                if abs(panel.frame.height - height) <= 1 { break }
                panel.setContentSize(CGSize(width: size.width, height: height))
                await settle(view)
            }
        }
        // The original island reveals after 65ms and morphs over 480ms.
        if url.lastPathComponent == "island-horizontal-burst.png" {
            try await Task.sleep(for: .milliseconds(650))
            view.layoutSubtreeIfNeeded()
        }
        if url.lastPathComponent.hasPrefix("reader-image-") { try await Task.sleep(for: .milliseconds(750)); view.layoutSubtreeIfNeeded() }
        if !descendants(of: IslandReaderScrollView.self, in: view).isEmpty {
            // The signature reveals newly mounted messages over 400 ms.
            try await Task.sleep(for: .milliseconds(450)); view.layoutSubtreeIfNeeded()
        }
        if scrollToBottom || scrollToTop, let scroll = descendants(of: NSScrollView.self, in: view).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let document = scroll.documentView {
            let end = max(0, document.frame.height - scroll.contentView.bounds.height)
            let y = document.isFlipped ? (scrollToBottom ? end : 0) : (scrollToBottom ? 0 : end)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            await settle(view)
        }
        if url.lastPathComponent.hasPrefix("long-identities-") {
            let scrolls = descendants(of: NSScrollView.self, in: view)
            XCTAssertGreaterThanOrEqual(scrolls.count, 2)
            for scroll in scrolls where scroll.bounds.width > 0 {
                let frame = scroll.convert(scroll.bounds, to: view)
                XCTAssertGreaterThanOrEqual(frame.minX, -1, "Long identities must not push native content outside the panel")
                XCTAssertLessThanOrEqual(frame.maxX, size.width + 1, "Long identities must not widen native content beyond the panel")
            }
        }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
        XCTAssertGreaterThan(data.count, 1000)
        XCTAssertEqual(view.bounds.width, size.width)
        XCTAssertEqual(view.bounds.height, expectedHeight)
    }
    /// SwiftUI's virtual text objects do not reliably conform to the public
    /// NSAccessibility protocol in-process. Inspect the actual reading pixels
    /// instead: an empty/loading fixture must contain high-contrast foreground
    /// content, not only the background fade. No exact font/pixel baseline.
    private func assertTranscriptContentVisible(in host: NSView, viewport: NSScrollView,
                                               file: StaticString = #filePath, line: UInt = #line) {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            XCTFail("Native bitmap unavailable", file: file, line: line); return
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let region = viewport.convert(viewport.bounds, to: host).insetBy(dx: 8, dy: 8)
        let sx = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let sy = CGFloat(bitmap.pixelsHigh) / host.bounds.height
        var background = NSColor.clear
        host.effectiveAppearance.performAsCurrentDrawingAppearance {
            background = SidePanelTokens.canvas.usingColorSpace(.sRGB) ?? .clear
        }
        var foregroundPixels = 0
        for y in 0..<bitmap.pixelsHigh {
            let nativeY = host.isFlipped ? CGFloat(y) / sy : host.bounds.height - CGFloat(y) / sy
            guard nativeY >= region.minY, nativeY <= region.maxY else { continue }
            for x in stride(from: max(0, Int(region.minX * sx)), to: min(bitmap.pixelsWide, Int(region.maxX * sx)), by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let contrast = abs(color.redComponent - background.redComponent) +
                    abs(color.greenComponent - background.greenComponent) + abs(color.blueComponent - background.blueComponent)
                if contrast > 1 { foregroundPixels += 1 }
            }
        }
        XCTAssertGreaterThan(foregroundPixels, 40, "The reading viewport must render empty/loading content", file: file, line: line)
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

@MainActor
private final class AttachmentPlacementProbes {
    var views: [String: NSView] = [:]
}
private struct AttachmentPlacementView: NSViewRepresentable {
    let probes: AttachmentPlacementProbes
    let name: String
    func makeNSView(context: Context) -> NSView {
        let view = NSView(); probes.views[name] = view; return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
