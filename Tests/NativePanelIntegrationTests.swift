import AppKit
import SwiftUI
import XCTest
@testable import IslandUI
import IslandCore
@testable import Oko

@MainActor
final class NativePanelIntegrationTests: XCTestCase {
    func testAttachmentPreviewAndVisibleRemoveUseIndependentNativeTargets() async throws {
        try requireVisibleWindows()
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

    func testNotchSubmissionAndBottomButtonInMountedReader() async throws {
        try requireVisibleWindows()
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        for scenario in ["short", "long-reading"] {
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
            composer.text = "Next question"
            try await Task.sleep(for: .milliseconds(500)); host.layoutSubtreeIfNeeded()
            var offsets = [reader.metrics.offset]
            let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            editor.keyDown(with: enter)
            for _ in 0..<40 {
                host.layoutSubtreeIfNeeded()
                offsets.append(reader.metrics.offset)
                try await Task.sleep(for: .milliseconds(16))
            }
            XCTAssertEqual(messages.count, 3)
            XCTAssertFalse(reader.metrics.hasMoreBelow, "An accepted submission must resume bottom following")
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
        let panel = mount(host, size: .init(width: 432, height: 264))
        defer { panel.contentView = nil; panel.close() }
        await settle(host)
        func capture() throws -> NSBitmapImageRep {
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return bitmap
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
        let single = try capture()
        XCTAssertEqual(brightPixels(single, top: 0, bottom: 170), 0, "Unused menu space stays above a single result")
        XCTAssertGreaterThan(brightPixels(single, top: 175, bottom: 220), 50, "The matching result sits next to the composer")
        composer.text = "/"; menu.selection = nil
        await settle(host)
        let count = menu.matches(composer: composer, presentation: presentation).count
        menu.index = count - 1
        await settle(host)
        let scrolled = try capture()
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
        let panel = mount(host, size: .init(width: IslandLayout.width, height: 400))
        defer { panel.contentView = nil; panel.close() }
        requests.update(prompt.id, question: "destination", answer: "Downloads")
        await settle(host)
        let reader = try XCTUnwrap(descendants(of: IslandReaderScrollView.self, in: host).first)
        let height = island.readerViewportHeight
        requests.submit(prompt.id)
        let answer = await pending.value
        XCTAssertEqual(answer["answers"]["destination"]["answers"], .array([.string("Downloads")]))
        let receipt = try XCTUnwrap(requests.currentReceipt)
        island.dispatch(.agent(.snapshotChanged(.init(id: "turn", revision: 2, phase: .working,
            request: "Save the release notes.", conversationID: context.conversationID.uuidString,
            requestReceipt: .init(id: receipt.id.uuidString, kind: .notice, text: receipt.title)))))
        await settle(host)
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

    }

    func testToolDetailsUseOneSelectableViewportWithFloatingCopy() async throws {
        let text = "Arguments\n{\n  \"command\": \"swift test\"\n}\n\nResult\n" +
            (1...25).map { "Test \($0) passed; output remains selectable and scrollable." }.joined(separator: "\n")
        let host = NSHostingView(rootView: SidePanelToolDetails(text: text).padding(12).frame(width: 440))
        let panel = mount(host, size: .init(width: 440, height: 264))
        defer { panel.contentView = nil; panel.close() }
        await settle(host)
        let scrolls = descendants(of: NSScrollView.self, in: host)
        XCTAssertEqual(scrolls.count, 1, "Arguments and results share one scroll owner")
        let scroll = try XCTUnwrap(scrolls.first)
        XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).frame.height, scroll.contentView.bounds.height)

        let short = NSHostingView(rootView: SidePanelToolDetails(text: "Result\nDone").frame(width: 400))
        short.frame = NSRect(x: 0, y: 0, width: 400, height: IslandDesignTokens.toolDetailMaximumHeight)
        await settle(short)
        XCTAssertLessThan(short.fittingSize.height, IslandDesignTokens.toolDetailMaximumHeight,
                          "Short output must not reserve a large blank tool viewport")
    }

    func testMovablePanelRetainsWindowEditorAndDraftThroughSettingsAndHide() async throws {
        try requireVisibleWindows()
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = ComposerModel(); composer.text = "A draft that must survive"
        let presentation = SidePanelPresentation()
        presentation.update(timeline: .init(items: (0..<30).map { index in
            .init(id: "message-\(index)", turnID: "turn-\(index)", itemID: "message-\(index)", kind: .assistant,
                  text: "Message \(index): A long conversation preserves reading position across settings and hiding.")
        }), agent: .init())
        let suite = "NativePanel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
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
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertFalse(window.hidesOnDeactivate)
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
        controller.hide(); controller.show(focusComposer: false)
        XCTAssertTrue(controller.nativeWindow() === window); XCTAssertTrue(window.contentView === root)
        await settle(root)
        XCTAssertEqual(composer.text, "A draft that must survive")
        XCTAssertTrue(descendants(of: NSTextView.self, in: root).contains(where: { $0 === editor }))
        XCTAssertTrue(descendants(of: NSScrollView.self, in: root).contains(where: { $0 === scroll }))
        XCTAssertEqual(scroll.contentView.bounds.origin, readingPosition)
        XCTAssertLessThanOrEqual(window.maxSize.width, visible.width - 32)
        XCTAssertLessThanOrEqual(window.maxSize.height, visible.height - 32)
        XCTAssertEqual(window.frame, frame)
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
        XCTAssertFalse(presentation.settingsPresented)
        let draft = composer.draftID
        presentation.settingsPresented = true
        await settle(root)
        let preview = SidePanelPreview(path: "/fixture/missing.log", title: "build.log", isImage: false)
        controller.showPreview(preview)
        await settle(root)
        XCTAssertTrue(controller.nativeWindow() === window)
        XCTAssertEqual(presentation.preview?.id, preview.id)
        XCTAssertFalse(presentation.settingsPresented)
        XCTAssertEqual(composer.draftID, draft)
        XCTAssertTrue(descendants(of: NSTextView.self, in: root).contains(where: { $0 === editor }))
        controller.hide()
        XCTAssertNil(presentation.preview)
        controller.show(focusComposer: false)
        presentation.update(timeline: .init(), agent: .init(phase: .failed,
            error: "The connection was interrupted. Your draft is safe.", queuedQuestions: ["A queued request"]))
        await composer.stageFiles([URL(fileURLWithPath: "/fixture/missing-attachment.txt")])
        await settle(root)
        XCTAssertEqual(window.frame, frame, "Conversation content cannot dictate the native window size")
        XCTAssertEqual(composer.text, "A draft that must survive")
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
        try requireVisibleWindows()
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
        container.addSubview(host); panel.contentView = container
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
        assertTranscriptContentVisible(in: host, viewport: scroll)
        XCTAssertLessThanOrEqual(scroll.contentView.bounds.origin.y, 1, "Loading-only completion must not retain a stale history scroll offset")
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

    private func requireVisibleWindows() throws {
        guard ProcessInfo.processInfo.environment["OKO_RUN_NATIVE_UI_TESTS"] == "1" else {
            throw XCTSkip("Run scripts/test-integration.sh native-ui for visible window/focus checks")
        }
    }

    private func mount<V: View>(_ host: NSHostingView<V>, size: CGSize) -> NSPanel {
        let panel = NSPanel(contentRect: .init(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        panel.contentView = host
        host.frame = .init(origin: .zero, size: size)
        return panel
    }

    /// Check foreground content without a font or pixel baseline. SwiftUI's
    /// virtual text objects are not reliably accessible to in-process XCTest.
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
