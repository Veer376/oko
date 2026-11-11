import AppKit
import SwiftUI
import XCTest
@testable import MacVoiceCompanion

/// Only an isolated hosted fixture is driven; no global keyboard or user app.
@MainActor
final class SlashMenuNativeTests: XCTestCase {
    private func editor(in view: NSView) -> ComposerTextView? {
        if let editor = view as? ComposerTextView { return editor }
        return view.subviews.lazy.compactMap { self.editor(in: $0) }.first
    }
    func testHostedSlashTypingAndLargeSkillCatalog() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = SidePanelComposerModel(), presentation = SidePanelPresentation()
        presentation.visible = true
        presentation.updateSkills((0..<1000).map {
            CodexSkill(name: "fixture-\($0)", path: "/fixture/\($0)/SKILL.md", description: "Fixture command")
        }, error: nil)
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 440, height: 700),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation,
                                                        actions: .init(), onClose: {}))
        window.contentView = host
        defer { window.orderOut(nil) }
        // Do not order/key this window: the fixture needs layout, not global focus.
        for _ in 0..<5 { await Task.yield(); host.layoutSubtreeIfNeeded() }
        let input = try XCTUnwrap(editor(in: host))
        let started = Date()
        for fragment in ["/", "f", "i", "x"] {
            FileHandle.standardError.write(Data("slash fixture: inserting inputLength=\(composer.text.utf8.count + fragment.utf8.count) skillCount=1000\n".utf8))
            input.insertText(fragment, replacementRange: NSRange(location: NSNotFound, length: 0))
            for _ in 0..<4 { await Task.yield(); host.layoutSubtreeIfNeeded() }
        }
        XCTAssertEqual(composer.text, "/fix")
        input.deleteBackward(nil)
        for _ in 0..<4 { await Task.yield(); host.layoutSubtreeIfNeeded() }
        XCTAssertEqual(composer.text, "/fi")
        XCTAssertTrue(input.frame.height.isFinite)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        print("slash fixture: skillCount=1000 inputLength=\(composer.text.utf8.count) elapsedMS=\(Int(Date().timeIntervalSince(started) * 1000)) editorHeight=\(input.frame.height)")
    }
    private func command(_ keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode))
    }
    private func settle(_ host: NSView) async {
        for _ in 0..<5 { await Task.yield(); host.layoutSubtreeIfNeeded() }
    }

    func testNativeSlashNavigationSelectionEscapeAndIME() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = SidePanelComposerModel(), presentation = SidePanelPresentation()
        presentation.visible = true
        let skill = CodexSkill(name: "fixture", path: "/fixture/SKILL.md")
        presentation.updateSkills([skill], error: nil)
        var captures = 0, sends = 0
        let actions = SidePanelActions(onSend: { sends += 1 }, onAddContext: { captures += 1 })
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 440, height: 700),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation, actions: actions, onClose: {}))
        window.contentView = host; defer { window.orderOut(nil) }
        await settle(host)
        let input = try XCTUnwrap(editor(in: host))
        input.insertText("/context", replacementRange: NSRange(location: NSNotFound, length: 0))
        await settle(host)
        input.keyDown(with: try command(125, in: window)) // move to image
        input.keyDown(with: try command(126, in: window)) // return to context
        input.keyDown(with: try command(36, in: window))
        await settle(host)
        XCTAssertEqual(captures, 1); XCTAssertEqual(sends, 0); XCTAssertTrue(composer.text.isEmpty)
        input.insertText("/fixture", replacementRange: NSRange(location: NSNotFound, length: 0))
        await settle(host)
        input.keyDown(with: try command(48, in: window)) // choose through Tab
        await settle(host)
        XCTAssertEqual(composer.skills, [skill]); XCTAssertTrue(composer.text.isEmpty)
        input.insertText("/context", replacementRange: NSRange(location: NSNotFound, length: 0))
        await settle(host)
        input.keyDown(with: try command(53, in: window)) // Escape hides the menu
        await settle(host)
        input.keyDown(with: try command(36, in: window)) // becomes ordinary Send
        XCTAssertEqual(captures, 1); XCTAssertEqual(sends, 1)
        input.setMarkedText("漢", selectedRange: NSRange(location: 1, length: 0),
                            replacementRange: NSRange(location: 0, length: (input.string as NSString).length))
        XCTAssertTrue(input.hasMarkedText())
        let before = input.string
        input.keyDown(with: try command(36, in: window))
        await settle(host)
        XCTAssertEqual(sends, 1, "IME Enter must not submit")
        XCTAssertTrue(input.string.contains(before), "Candidate composition must remain native")
    }

    func testHeightPublicationsAreCoalescedAndMarkedTextIsNotOverwritten() async throws {
        let model = SidePanelComposerModel()
        var heights: [CGFloat] = []
        let parent = SidePanelNativeComposer(text: Binding(get: { model.text }, set: { model.text = $0 }),
            focusRequest: UUID(), commandsVisible: false, onSend: {}, onMoveCommand: { _ in },
            onChooseCommand: {}, onDismissCommands: {}, onFiles: { _ in }, onImage: { _ in },
            onHeight: { heights.append($0) })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("slash-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = DiagnosticStore(directory: root)
        let coordinator = SidePanelNativeComposer.Coordinator(parent, diagnostics: diagnostics, now: { 0 })
        let input = ComposerTextView(frame: .init(x: 0, y: 0, width: 400, height: 100))
        input.string = "/private-fixture-text"
        for _ in 0..<20 { coordinator.measure(input) }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(heights.count, 1)
        input.string = String(repeating: "line\n", count: 30)
        coordinator.measure(input)
        input.string = "short"
        coordinator.measure(input)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(heights.count, 2, "Obsolete queued heights cannot overwrite the newest measurement")
        XCTAssertEqual(heights.last, SidePanelTokens.composerMinimumHeight)
        input.setMarkedText("漢字", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 5))
        XCTAssertTrue(input.hasMarkedText())
        model.text = "Unrelated redraw"
        coordinator.synchronizeText(input)
        XCTAssertEqual(input.string, "漢字")
        input.unmarkText(); coordinator.synchronizeText(input)
        XCTAssertEqual(input.string, "Unrelated redraw")
        await diagnostics.flush()
        let records = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap { try Data(contentsOf: $0).split(separator: 10).map { Data($0) } }
        XCTAssertEqual(records.count, 2, "Layout observations are sampled, rather than emitted for every callback")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        for record in records {
            let raw = String(decoding: record, as: UTF8.self)
            XCTAssertFalse(raw.contains("private-fixture-text"))
            XCTAssertNotNil(try decoder.decode(DiagnosticRecord.self, from: record).details.composer)
        }
    }

    func testDuplicateSkillPathsHaveStableSingleCommandIdentity() {
        let skill = CodexSkill(name: "fixture", path: "/fixture/SKILL.md")
        XCTAssertEqual(SidePanelCommand.matching("/fixture", skills: [skill, skill]), [.skill(skill)])
    }

    func testSlashTokenAtCaretPreservesProseUnicodeAndSuffix() throws {
        let text = "Review हिन्दी /im and then summarize"
        let caret = ("Review हिन्दी /im" as NSString).length
        let token = try XCTUnwrap(SidePanelCommand.token(in: text, selection: NSRange(location: caret, length: 0)))
        XCTAssertEqual(SidePanelCommand.matching(token.query), [.image])
        XCTAssertEqual((text as NSString).replacingCharacters(in: token.range, with: ""), "Review हिन्दी  and then summarize")
        XCTAssertNotNil(SidePanelCommand.token(in: "line one\n/fi"))
        XCTAssertNil(SidePanelCommand.token(in: "https://example.com/im"))
        XCTAssertNil(SidePanelCommand.token(in: "folder/file"))
        XCTAssertNil(SidePanelCommand.token(in: text, selection: NSRange(location: caret, length: 1)))
        XCTAssertNil(SidePanelCommand.token(in: text, selection: NSRange(location: 999, length: 0)))
    }

    func testModelAndThinkingIdentityFilteringAndInlineTokens() throws {
        let a = SidePanelModelChoice(selection: .external(APIConnection.selection(UUID(), model: "same")), name: "Shared model", source: "Work API")
        let b = SidePanelModelChoice(selection: .external(APIConnection.selection(UUID(), model: "same")), name: "Shared model", source: "Personal API")
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(SidePanelCommand.matching("/model work", models: [a, b]), [.modelChoice(a)])
        XCTAssertEqual(SidePanelCommand.matching("/model", models: [a, b]).count, 2)
        XCTAssertFalse(SidePanelCommand.matching("/thinking")[0].isEnabled(canSelectModel: true))
        let text = "Review हिन्दी /model Work and keep this"
        let caret = ("Review हिन्दी /model Work" as NSString).length
        let token = try XCTUnwrap(SidePanelCommand.token(in: text, selection: NSRange(location: caret, length: 0)))
        XCTAssertEqual(token.query, "/model Work")
        XCTAssertEqual((text as NSString).replacingCharacters(in: token.range, with: ""), "Review हिन्दी  and keep this")
        XCTAssertEqual(SidePanelCommand.token(in: "Prose /model old /image")?.query, "/image")
        XCTAssertNil(SidePanelCommand.token(in: "https://example.com/model"))
        XCTAssertFalse(SidePanelCommand.modelChoice(a).isEnabled(canSelectModel: false))
    }

    func testNativeModelThinkingSelectionPreservesDraftAndBusyCommandsDoNotSend() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = SidePanelComposerModel(), presentation = SidePanelPresentation()
        presentation.visible = true
        let model = SidePanelModelChoice(selection: .external(APIConnection.selection(UUID(), model: "fixture")), name: "Fixture model", source: "Work API", selected: true)
        let thinking = SidePanelThinkingChoice(selection: .providerDefault, selected: true)
        presentation.updateModelChoices([model], thinking: [thinking], source: "Work API", canSelect: true)
        var selectedModels: [CodexModelSelection] = [], levels: [CodexThinkingSelection] = [], sends = 0
        let actions = SidePanelActions(onSend: { sends += 1 }, onSelectModel: { selectedModels.append($0); return true }, onSelectThinking: { levels.append($0); return true })
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 440, height: 700), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation, actions: actions, onClose: {}))
        window.contentView = host; defer { window.orderOut(nil) }; await settle(host)
        let input = try XCTUnwrap(editor(in: host))
        input.insertText("Review हिन्दी /model work and keep this", replacementRange: NSRange(location: NSNotFound, length: 0))
        input.setSelectedRange(NSRange(location: ("Review हिन्दी /model work" as NSString).length, length: 0))
        await settle(host)
        input.keyDown(with: try command(36, in: window)); await settle(host)
        XCTAssertEqual(selectedModels, [model.selection]); XCTAssertEqual(composer.text, "Review हिन्दी  and keep this")
        input.insertText("/thinking", replacementRange: NSRange(location: 0, length: (input.string as NSString).length)); await settle(host)
        input.keyDown(with: try command(48, in: window)); await settle(host)
        XCTAssertEqual(levels, [.providerDefault]); XCTAssertTrue(composer.text.isEmpty)
        presentation.updateModelChoices([model], thinking: [thinking], source: "Work API", canSelect: false)
        input.insertText("/model work", replacementRange: NSRange(location: NSNotFound, length: 0)); await settle(host)
        input.keyDown(with: try command(36, in: window)); await settle(host)
        XCTAssertEqual(selectedModels.count, 1); XCTAssertEqual(sends, 0); XCTAssertEqual(composer.text, "/model work")
    }

    func testModelThinkingMenusRenderNarrowWideAndBothAppearances() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let folder = URL(fileURLWithPath: "/private/tmp/companion-slash-model-evidence")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for width in [360, 680] {
            for dark in [false, true] {
                for command in ["/model", "/thinking"] {
                    let composer = SidePanelComposerModel(), presentation = SidePanelPresentation()
                    composer.text = command; presentation.visible = true
                    let a = SidePanelModelChoice(selection: .openAI("fixture"), name: "Fixture model", source: "Codex", selected: true)
                    let b = SidePanelModelChoice(selection: .external("fixture"), name: "Fixture model", source: "Work API")
                    presentation.updateModelChoices([a, b], thinking: [.init(selection: .providerDefault), .init(selection: .effort(.low), selected: true), .init(selection: .effort(.high))], source: "Work API", canSelect: true)
                    let view = SidePanelView(composer: composer, presentation: presentation, actions: .init(), onClose: {})
                        .environment(\.colorScheme, dark ? .dark : .light).frame(width: CGFloat(width), height: 650)
                        .background(Color(nsColor: .windowBackgroundColor))
                    let host = NSHostingView(rootView: view)
                    let window = NSPanel(contentRect: .init(x: 0, y: 0, width: width, height: 650), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); window.contentView = host
                    for _ in 0..<5 { try await Task.sleep(for: .milliseconds(25)); host.layoutSubtreeIfNeeded() }
                    let input = try XCTUnwrap(editor(in: host))
                    input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
                    await settle(host)
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(command.dropFirst())-\(width)-\(dark ? "dark" : "light").png"))
                    XCTAssertEqual(host.bounds.width, CGFloat(width)); window.contentView = nil
                }
            }
        }
    }

    func testNativeInlineCommandSelectionPreservesSurroundingDraft() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let composer = SidePanelComposerModel(), presentation = SidePanelPresentation()
        presentation.visible = true
        let skill = CodexSkill(name: "fixture", path: "/fixture/SKILL.md")
        presentation.updateSkills([skill], error: nil)
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 440, height: 700),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: SidePanelView(composer: composer, presentation: presentation, actions: .init(), onClose: {}))
        window.contentView = host; defer { window.orderOut(nil) }
        await settle(host)
        let input = try XCTUnwrap(editor(in: host))
        input.insertText("Review /fixture after this", replacementRange: NSRange(location: NSNotFound, length: 0))
        input.setSelectedRange(NSRange(location: ("Review /fixture" as NSString).length, length: 0))
        await settle(host)
        input.keyDown(with: try command(48, in: window))
        await settle(host)
        XCTAssertEqual(composer.skills, [skill])
        XCTAssertEqual(composer.text, "Review  after this")
        XCTAssertEqual(input.selectedRange().location, ("Review " as NSString).length)
    }

    func testWindowCommandVPastesScreenshotThroughNativeEditor() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 440, height: 300),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        let input = ComposerTextView(frame: .init(x: 0, y: 0, width: 400, height: 100))
        window.contentView = input; defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(input))
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32))
        bitmap.setColor(.red, atX: 0, y: 0)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        board.setData(png, forType: .png); input.readPasteboard = { board }
        let composer = SidePanelComposerModel()
        input.onImage = { data in Task { await composer.stagePastedImage(data) } }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "v",
            charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        for _ in 0..<200 { if !composer.attachments.isEmpty { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(composer.attachments.count, 1)
        XCTAssertTrue(composer.text.isEmpty)
        XCTAssertNotNil(composer.attachments.first.flatMap { NSImage(contentsOfFile: $0.path) })
        composer.reset()
        board.clearContents(); board.setData(try XCTUnwrap(bitmap.tiffRepresentation), forType: .tiff)
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        for _ in 0..<200 { if !composer.attachments.isEmpty { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(composer.attachments.count, 1, "Screenshot TIFF pasteboards use the same staging path")
        composer.reset()
        var fileCount = 0
        input.onFiles = { fileCount += $0.count }
        board.clearContents(); board.writeObjects([NSURL(fileURLWithPath: "/fixture.png")])
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        XCTAssertEqual(fileCount, 1)
    }

    func testReadonlyComposerDoesNotAcceptFileOrImagePaste() {
        let input = ComposerTextView(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var files = 0, images = 0, reads = 0
        input.onFiles = { _ in files += 1 }; input.onImage = { _ in images += 1 }
        input.readPasteboard = { reads += 1; return pasteboard }
        pasteboard.writeObjects([NSURL(fileURLWithPath: "/fixture.txt")])
        input.paste(nil)
        XCTAssertEqual(files, 1)
        pasteboard.clearContents(); pasteboard.setData(Data([1, 2, 3]), forType: .png)
        input.paste(nil)
        XCTAssertEqual(images, 1)
        input.isEditable = false
        input.paste(nil)
        XCTAssertEqual(reads, 2, "Read-only paste cannot consume even fixture pasteboard data")
        XCTAssertEqual(files, 1); XCTAssertEqual(images, 1)
    }

}
