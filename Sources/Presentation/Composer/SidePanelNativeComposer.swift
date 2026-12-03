import AppKit
import SwiftUI
import IslandUI

enum SlashCommand: Equatable, Identifiable, Sendable {
    case new, copy, speak, stop, history, settings
    case context, screenshot, image, file, model, thinking, refreshSkills, refreshModels
    case modelChoice(SidePanelModelChoice), thinkingChoice(SidePanelThinkingChoice), notice(String)
    case conversation(AgentChatSummary)
    case skill(AgentSkill)
    static let allCases: [Self] = [.new, .history, .copy, .speak, .stop, .context, .screenshot, .image, .file, .model, .thinking, .refreshSkills, .refreshModels, .settings]
    var rawValue: String {
        switch self { case .new: "new"; case .copy: "copy"; case .speak: "speak"; case .stop: "stop"; case .history: "history"; case .settings: "settings"; case .conversation(let chat): chat.id.uuidString; case .context: "context"; case .screenshot: "screenshot"; case .image: "image"; case .file: "file"; case .model: "model"; case .thinking: "thinking"; case .refreshSkills: "refresh-skills"; case .refreshModels: "refresh-models"; case .notice(let text): text; case .modelChoice(let choice): choice.name; case .thinkingChoice(let choice): choice.title; case .skill(let skill): skill.name }
    }
    var id: String {
        switch self { case .skill(let skill): "skill:" + skill.path; case .modelChoice(let choice): choice.id; case .thinkingChoice(let choice): "thinking:" + choice.id; default: rawValue }
    }
    var title: String {
        switch self { case .conversation(let chat): chat.displayTitle; case .notice(let text): text; case .modelChoice(let choice): choice.name; case .thinkingChoice(let choice): choice.title; default: "/" + rawValue }
    }
    var isSelected: Bool {
        switch self { case .modelChoice(let choice): choice.selected; case .thinkingChoice(let choice): choice.selected; default: false }
    }
    func isEnabled(canSelectModel: Bool) -> Bool {
        switch self { case .modelChoice(let choice): canSelectModel && choice.available; case .thinkingChoice: canSelectModel; case .notice: false; default: true }
    }
    var detail: String {
        switch self {
        case .new: "New conversation"; case .copy: "Copy last answer"; case .speak: "Speak last answer"
        case .stop: "Stop the current turn"; case .history: "Search conversations"
        case .settings: "Settings"
        case .conversation(let chat):
            chat.turnCount > 0
                ? "\(chat.turnCount) \(chat.turnCount == 1 ? "turn" : "turns") · \(Self.historyTimestamp(chat.updatedAt))"
                : Self.historyTimestamp(chat.updatedAt)
        case .context: "Attach focused-field context and window screenshot"; case .screenshot: "Attach window image pixels"; case .image: "Attach an image"; case .file: "Attach a file reference"
        case .model: "Choose the model for the next turn"
        case .thinking: "Choose a supported reasoning level"
        case .refreshSkills: "Refresh available skills"
        case .refreshModels: "Refresh models"
        case .modelChoice(let choice): choice.available ? "" : "Unavailable"
        case .thinkingChoice, .notice: ""
        case .skill(let skill): skill.description + " · " + skill.path
        }
    }
    var icon: String {
        switch self { case .new: "square.and.pencil"; case .copy: "doc.on.doc"; case .speak: "speaker.wave.2"; case .stop: "stop"; case .history, .conversation: "clock"; case .settings: "gearshape"; case .context: "macwindow"; case .screenshot: "camera"; case .image: "photo"; case .file: "paperclip"; case .notice: "info.circle"; case .model, .modelChoice: "cpu"; case .thinking, .thinkingChoice: "brain"; case .refreshSkills, .refreshModels: "arrow.clockwise"; case .skill: "sparkles" }
    }
    struct Token: Equatable {
        let range: NSRange
        let query: String
    }
    /// Interpret a slash token at the caret, never slashes embedded in URLs or paths.
    static func token(in text: String, selection: NSRange? = nil) -> Token? {
        let source = text as NSString
        let caret = selection ?? NSRange(location: source.length, length: 0)
        guard caret.length == 0, caret.location >= 0, caret.location <= source.length else { return nil }
        let prefix = source.substring(to: caret.location)
        // Selection commands own their argument text, while ordinary action tokens stay word-bound.
        if let expression = try? NSRegularExpression(pattern: #"(?:^|[\s])(/(?:model|thinking|history)(?:[ \t]+[^\n/]*)?)$"#),
           let match = expression.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) {
            let range = match.range(at: 1)
            let suffix = source.substring(from: caret.location).prefix { !$0.isWhitespace }
            return Token(range: NSRange(location: range.location, length: range.length + (String(suffix) as NSString).length), query: (prefix as NSString).substring(with: range))
        }
        let start = prefix.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards)
            .map { $0.upperBound } ?? prefix.startIndex
        let query = String(prefix[start...])
        guard query.hasPrefix("/"), !query.dropFirst().contains("/") else { return nil }
        let location = (String(prefix[..<start]) as NSString).length
        let suffix = source.substring(from: caret.location)
        let tail = suffix.prefix { !$0.isWhitespace }
        return Token(range: NSRange(location: location, length: caret.location - location + (String(tail) as NSString).length), query: query)
    }
    static func matching(_ text: String, skills: [AgentSkill] = [], models: [SidePanelModelChoice] = [], thinking: [SidePanelThinkingChoice] = [], chats: [AgentChatSummary] = []) -> [Self] {
        let parts = text.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        let filter = parts.count > 1 ? String(parts[1]).lowercased() : ""
        if parts.first == "/history" {
            let choices = chats.filter {
                (!$0.title.isEmpty || !$0.preview.isEmpty) &&
                (filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) || $0.preview.localizedCaseInsensitiveContains(filter))
            }
                .sorted { $0.updatedAt > $1.updatedAt }.map(Self.conversation)
            return choices.isEmpty ? [.notice("No matching conversations")] : choices
        }
        if parts.first == "/model" {
            let choices = models.filter { filter.isEmpty || $0.name.lowercased().contains(filter) || $0.selection.lowercased().contains(filter) }.map(Self.modelChoice)
            return choices.isEmpty ? [.notice("No matching models. Refresh models in Settings.")] : choices
        }
        if parts.first == "/thinking" {
            let choices = thinking.filter { filter.isEmpty || $0.title.lowercased().contains(filter) || $0.id.contains(filter) }.map(Self.thinkingChoice)
            return choices.isEmpty ? [.notice("No supported thinking levels available.")] : choices
        }
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace) else { return [] }
        let query = text.dropFirst().lowercased()
        var identities = Set<String>()
        return allCases.filter { $0.rawValue.hasPrefix(query) } + skills.filter {
            $0.enabled && ($0.name.lowercased().contains(query) || $0.description.lowercased().contains(query))
        }.map(Self.skill).filter { identities.insert($0.id).inserted }
    }

    static func historyTimestamp(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 6 * 3600 { let hours = Int(seconds / 3600); return "\(hours) hour\(hours == 1 ? "" : "s") ago" }
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// NSTextView keeps IME, undo, accessibility and system text editing native.
/// Only unmarked Enter, image/file paste and slash navigation are intercepted.
struct SidePanelNativeComposer: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: UUID
    let commandsVisible: Bool
    let onSend: () -> Void
    let onMoveCommand: (Int) -> Void
    let onChooseCommand: () -> Void
    let onDismissCommands: () -> Void
    let onFiles: ([URL]) -> Void
    let onImage: (Data) -> Void
    let onHeight: (CGFloat) -> Void
    var isEditable = true
    var acceptsFocus = true
    var onFocusChanged: (Bool) -> Void = { _ in }
    var selection: NSRange?
    var onSelectionChanged: (NSRange) -> Void = { _ in }
    var inNotch = false
    var onBeginEditing: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.focusRingType = .none
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        let view = ComposerTextView()
        view.focusRingType = .none
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.drawsBackground = false
        view.font = SignatureTypography.native(size: SidePanelTokens.composerSize)
        view.textColor = SidePanelTokens.ink
        view.insertionPointColor = SidePanelTokens.accent
        view.textContainerInset = NSSize(width: 0, height: inNotch ? 5 : 7)
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        context.coordinator.configure(view)
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ComposerTextView else { return }
        context.coordinator.parent = self
        context.coordinator.configure(view)
        view.allowsEditorFocus = acceptsFocus
        view.isEditable = isEditable && acceptsFocus
        view.isSelectable = acceptsFocus
        view.onFocusChanged = onFocusChanged
        view.onBeginEditing = onBeginEditing
        if !acceptsFocus, view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
        context.coordinator.synchronizeText(view)
        if !scroll.hasVerticalScroller, scroll.contentView.bounds.origin.y != 0 {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        view.textColor = inNotch ? IslandDesignTokens.signatureInk : SidePanelTokens.ink
        view.insertionPointColor = view.textColor
        if acceptsFocus && (!inNotch || scroll.window?.isKeyWindow == true) && context.coordinator.lastFocus != focusRequest {
            context.coordinator.lastFocus = focusRequest
            // Hosting may update before the panel is ordered/key. Recheck its
            // actual visibility; hiding must not steal another window's input.
            let request = focusRequest
            DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in
                guard let view, let coordinator, coordinator.parent.acceptsFocus,
                      coordinator.parent.focusRequest == request, coordinator.lastFocus == request,
                      let window = view.window, window.isVisible, window.isKeyWindow else { return }
                window.makeFirstResponder(view)
            }
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SidePanelNativeComposer
        var lastFocus: UUID?
        private var lastScheduledHeight: CGFloat?
        private var heightRevision = 0
        private var measurements = 0
        private var lastObservation = -Double.infinity
        private var synchronizing = false
        private let diagnostics: DiagnosticStore
        private let now: () -> TimeInterval
        init(_ parent: SidePanelNativeComposer, diagnostics: DiagnosticStore = .shared,
             now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
            self.parent = parent; self.diagnostics = diagnostics; self.now = now
        }
        func synchronizeText(_ view: ComposerTextView) {
            // The input method owns its marked range until it commits. A SwiftUI
            // redraw must not replace that range or move its candidate selection.
            guard !view.hasMarkedText() else { return }
            synchronizing = true
            defer { synchronizing = false }
            let changed = view.string != parent.text
            let length = (parent.text as NSString).length
            let requested = parent.selection ?? view.selectedRange()
            let location = min(max(0, requested.location), length)
            let selection = NSRange(location: location, length: min(requested.length, length - location))
            if changed { view.string = parent.text }
            if view.selectedRange() != selection { view.setSelectedRange(selection) }
            if changed { measure(view) }
        }
        func configure(_ view: ComposerTextView) {
            view.onWidthChanged = { [weak self] view in self?.measure(view) }
            view.onSend = { [weak self] in self?.parent.onSend() }
            view.onFiles = { [weak self] in self?.parent.onFiles($0) }
            view.onImage = { [weak self] in self?.parent.onImage($0) }
            view.onCommandKey = { [weak self] key in
                guard let self, parent.commandsVisible else { return false }
                switch key {
                case 125: parent.onMoveCommand(1)
                case 126: parent.onMoveCommand(-1)
                case 36, 76, 48: parent.onChooseCommand()
                case 53: parent.onDismissCommands()
                default: return false
                }
                return true
            }
        }
        func textDidChange(_ notification: Notification) {
            guard !synchronizing, let view = notification.object as? ComposerTextView else { return }
            parent.text = view.string
            parent.onSelectionChanged(view.selectedRange())
            measure(view, synchronous: true)
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !synchronizing, let view = notification.object as? ComposerTextView,
                  view.string == parent.text, !view.hasMarkedText() else { return }
            // Native caret movement is authoritative before the next render.
            // Deferring this allows an older SwiftUI selection to overwrite it.
            parent.onSelectionChanged(view.selectedRange())
        }
        func measure(_ view: NSTextView, synchronous: Bool = false) {
            guard let manager = view.layoutManager, let container = view.textContainer else { return }
            measurements += 1
            let began = now()
            let observe = view.string.hasPrefix("/") && began - lastObservation >= 0.25
            if observe {
                lastObservation = began
                diagnostics.emit("slashComposerLayoutStarted", subsystem: .ui,
                    details: .init(composer: .init(inputByteCount: view.string.utf8.count,
                        measurements: measurements, editorWidth: Double(view.bounds.width), markedText: view.hasMarkedText())))
            }
            manager.ensureLayout(for: container)
            let natural = ceil(manager.usedRect(for: container).height + view.textContainerInset.height * 2)
            let maximum = parent.inNotch ? IslandLayout.composerMaximumHeight : SidePanelTokens.composerMaximumHeight
            let minimum = parent.inNotch ? IslandLayout.composerMinimumHeight : SidePanelTokens.composerMinimumHeight
            let height = min(maximum, max(minimum, natural))
            // Viewport growth is delivered next turn. Do not flash a scrollbar
            // against yesterday's one-line frame while that resize is pending.
            if let scroll = view.enclosingScrollView {
                let needsScroll = natural > maximum + 1
                if scroll.hasVerticalScroller != needsScroll {
                    scroll.hasVerticalScroller = needsScroll
                }
                if !needsScroll, scroll.contentView.bounds.origin.y != 0 {
                    scroll.contentView.scroll(to: .zero)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
            guard height.isFinite else { return }
            let changed = lastScheduledHeight != height
            if observe {
                diagnostics.emit("slashComposerLayoutEnded", subsystem: .ui,
                    details: .init(durationMS: Int((now() - began) * 1000),
                        composer: .init(inputByteCount: view.string.utf8.count, measurements: measurements,
                            editorWidth: Double(view.bounds.width), editorHeight: Double(height),
                            heightPublished: changed, markedText: view.hasMarkedText())))
                measurements = 0
            }
            guard changed else { return }
            lastScheduledHeight = height
            heightRevision &+= 1
            let revision = heightRevision
            if synchronous {
                parent.onHeight(height)
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.heightRevision == revision else { return }
                self.parent.onHeight(height)
            }
        }
    }
}

@MainActor
final class ComposerTextView: NSTextView {
    var onBeginEditing: () -> Void = {}
    override func mouseDown(with event: NSEvent) {
        onBeginEditing()
        super.mouseDown(with: event)
    }
    var onFocusChanged: (Bool) -> Void = { _ in }
    var onWidthChanged: (ComposerTextView) -> Void = { _ in }
    var allowsEditorFocus = true
    override var acceptsFirstResponder: Bool { allowsEditorFocus && super.acceptsFirstResponder }
    override var canBecomeKeyView: Bool { allowsEditorFocus && super.canBecomeKeyView }
    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        if newSize.width > 0, abs(oldWidth - newSize.width) >= 0.5 { onWidthChanged(self) }
    }
    override func scrollRangeToVisible(_ range: NSRange) {
        // While the composer is still growing to fit its text, never scroll
        // the clip view off-origin during newline/wrap before the frame grows.
        if let scroll = enclosingScrollView, !scroll.hasVerticalScroller {
            if scroll.contentView.bounds.origin.y != 0 {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            return
        }
        super.scrollRangeToVisible(range)
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.firstResponder === self else { return }
            self.onFocusChanged(true)
        } }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.firstResponder !== self else { return }
            self.onFocusChanged(false)
        } }
        return accepted
    }
    var onSend: () -> Void = {}
    var onCommandKey: (UInt16) -> Bool = { _ in false }
    var onFiles: ([URL]) -> Void = { _ in }
    var onImage: (Data) -> Void = { _ in }
    var readPasteboard: () -> NSPasteboard = { .general }
    override var needsPanelToBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        // The input method owns Enter while composing marked text.
        if Self.canNavigateCommands(flags: event.modifierFlags, marked: hasMarkedText()), onCommandKey(event.keyCode) { return }
        if Self.shouldSubmit(keyCode: event.keyCode, flags: event.modifierFlags, marked: hasMarkedText()) {
            onSend(); return
        }
        super.keyDown(with: event)
    }
    static func shouldSubmit(keyCode: UInt16, flags: NSEvent.ModifierFlags, marked: Bool) -> Bool {
        !marked && (keyCode == 36 || keyCode == 76) && !flags.contains(.shift) && !flags.contains(.option)
    }
    static func canNavigateCommands(flags: NSEvent.ModifierFlags, marked: Bool) -> Bool {
        !marked && flags.intersection([.shift, .option, .command, .control]).isEmpty
    }
    // This accessory app has no Edit menu to route Cmd-V. Handle it on the
    // actual editor, including image-only pasteboards that plain text rejects.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEditable, window?.firstResponder === self,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v" else {
            return super.performKeyEquivalent(with: event)
        }
        paste(nil)
        return true
    }
    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let pasteboard = readPasteboard()
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { onFiles(urls); return }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            onImage(data); return
        }
        super.paste(sender)
    }
}
