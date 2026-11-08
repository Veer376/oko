import AppKit
import CryptoKit

/// Some native focus notifications surface as mouse events with no finite
/// location. Preserve the event/count without inventing a usable coordinate.
func fixturePointFields(_ point: NSPoint) -> [String: Any] {
    ["x": point.x.isFinite ? point.x as Any : NSNull(),
     "y": point.y.isFinite ? point.y as Any : NSNull(),
     "positionValid": point.x.isFinite && point.y.isFinite]
}

/// NSJSONSerialization can raise an Objective-C exception for non-finite
/// numbers; Swift's try? does not catch it. Keep the oracle mailbox alive and
/// publish an explicit failed snapshot instead of leaving old healthy state.
func fixtureStateData(_ state: [String: Any]) -> Data? {
    guard JSONSerialization.isValidJSONObject(state) else {
        var invalid: [String] = []
        func inspect(_ value: Any, _ path: String) {
            guard invalid.count < 16 else { return }
            if let object = value as? [String: Any] {
                for key in object.keys.sorted() { inspect(object[key]!, path + "." + key) }
            } else if let array = value as? [Any] {
                for (index, item) in array.enumerated() { inspect(item, path + "[\(index)]") }
            } else if let number = value as? NSNumber {
                if !number.doubleValue.isFinite { invalid.append(path + ":non_finite") }
            } else if !(value is String) && !(value is NSNull) {
                invalid.append(path + ":unsupported_type")
            }
        }
        inspect(state, "$")
        return try? JSONSerialization.data(withJSONObject: [
            "pid": state["pid"] ?? ProcessInfo.processInfo.processIdentifier,
            "publishedAt": Date().timeIntervalSince1970 * 1000,
            "lastCommand": state["lastCommand"] ?? "",
            "publicationFailure": "invalid_json_state", "invalidFields": invalid
        ], options: [.sortedKeys])
    }
    return try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
}

/// Machine-readable visual identity independent of the Accessibility text.
@MainActor
final class ObservationMarker: NSView {
    let bits: [Int]
    init(frame: NSRect, bits: [Int]) { self.bits = bits; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError("Fixture uses programmatic views") }
    override func draw(_ dirtyRect: NSRect) {
        for (index, bit) in bits.enumerated() {
            (bit == 1 ? NSColor(srgbRed: 1, green: 0.1, blue: 0.15, alpha: 1)
                      : NSColor(srgbRed: 0.1, green: 0.2, blue: 1, alpha: 1)).setFill()
            NSRect(x: CGFloat(index) * bounds.width / 8, y: 0, width: bounds.width / 8, height: bounds.height).fill()
        }
    }
}

@MainActor
final class GesturePad: NSView {
    var changed: (() -> Void)?
    private(set) var held = false
    private(set) var events: [[String: Any]] = []
    func resetEventsIfReleased() { if !held { events.removeAll() } }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill(); bounds.fill()
        ("Disposable drag target" as NSString).draw(at: NSPoint(x: 16, y: 16), withAttributes: [.foregroundColor: NSColor.labelColor])
    }
    private func record(_ kind: String, _ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        events.append(["kind": kind, "x": point.x, "y": point.y])
        if events.count > 128 { events.removeFirst(events.count - 128) }
        changed?()
    }
    override func mouseDown(with event: NSEvent) { held = true; record("down", event) }
    override func mouseDragged(with event: NSEvent) { record("dragged", event) }
    override func mouseUp(with event: NSEvent) { held = false; record("up", event) }
}

/// Forward the existing AppKit action unchanged while recording fixture-only
/// evidence. Subclassing NSScroller can change its style and is avoided here.
@MainActor
final class ScrollerActionProbe: NSObject {
    private weak var originalTarget: AnyObject?
    private let originalAction: Selector
    var observed: ((NSScroller, String, Bool?) -> Void)?
    init(target: AnyObject, action: Selector) {
        originalTarget = target; originalAction = action; super.init()
    }
    @objc func forwardAction(_ sender: NSScroller) {
        observed?(sender, "begin", nil)
        let forwarded = NSApp.sendAction(originalAction, to: originalTarget, from: sender)
        observed?(sender, "end", forwarded)
    }
}

/// Instances have private oracle IDs independent of labels and AX identifiers.
/// The lab is opt-in so the historical two-window fixture layout stays intact.
@MainActor
final class RefetchLab: NSObject {
    private final class Button: NSButton {
        let instance = UUID().uuidString
    }
    let window: NSWindow
    private let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 280))
    private var buttons: [Button] = []
    private let field = NSTextField(string: "Refetch initial value")
    private var generation = 0
    private var mutation = "none"
    private var originalInstance = ""
    private var actionCounts: [String: Int] = [:]
    private var actions: [[String: Any]] = []
    private var actionsDropped = 0
    var changed: (() -> Void)?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 240, y: 180, width: 520, height: 280),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Companion Native Fixture — Refetch"
        window.isReleasedWhenClosed = false
        window.contentView = content
        let label = NSTextField(labelWithString: "Disposable stale-index lab")
        label.frame = NSRect(x: 24, y: 236, width: 450, height: 24)
        content.addSubview(label)
        field.frame = NSRect(x: 24, y: 180, width: 450, height: 32)
        field.setAccessibilityIdentifier("fixture.refetch.field")
        field.setAccessibilityLabel("Refetch field")
        content.addSubview(field)
        reset()
    }

    private func makeButton(title: String, identifier: String, frame: NSRect) -> Button {
        let button = Button(title: title, target: self, action: #selector(pressed(_:)))
        button.frame = frame
        button.setAccessibilityIdentifier(identifier)
        actionCounts[button.instance] = 0
        return button
    }

    func reset() {
        for button in buttons { button.removeFromSuperview() }
        buttons.removeAll(); actionCounts.removeAll(); actions.removeAll(); actionsDropped = 0
        generation += 1; mutation = "reset"
        field.stringValue = "Refetch initial value"
        buttons = [makeButton(title: "Refetch target", identifier: "fixture.refetch.target",
                              frame: NSRect(x: 24, y: 100, width: 200, height: 32)),
                   makeButton(title: "Refetch sentinel", identifier: "fixture.refetch.sentinel",
                              frame: NSRect(x: 280, y: 100, width: 200, height: 32))]
        originalInstance = buttons[0].instance
        for button in buttons { content.addSubview(button) }
        NSAccessibility.post(element: content, notification: .layoutChanged)
    }

    /// One perturbation per reset; replacing releases the removed NSButton.
    func mutate(_ variant: String) -> Bool {
        guard mutation == "reset", buttons.count == 2 else { return false }
        switch variant {
        case "moved_retained":
            buttons[0].frame.origin.x = 280
            buttons[1].frame.origin.x = 24
        case "order_only_retained":
            buttons.swapAt(0, 1)
            for button in buttons { button.removeFromSuperview() }
            for button in buttons { content.addSubview(button) }
        case "reinsert_retained":
            for button in buttons { button.removeFromSuperview() }
            for button in buttons { content.addSubview(button) }
        case "reordered_retained":
            buttons.swapAt(0, 1)
            for button in buttons { button.removeFromSuperview() }
            for (index, button) in buttons.enumerated() {
                button.frame.origin.x = index == 0 ? 24 : 280
                content.addSubview(button)
            }
        case "removed_replaced_at_position", "same_attributes_new_identity", "ambiguous_candidates":
            let frame = buttons[0].frame
            buttons[0].removeFromSuperview()
            let sameID = variant != "removed_replaced_at_position"
            buttons[0] = makeButton(title: "Refetch target",
                                    identifier: sameID ? "fixture.refetch.target" : "fixture.refetch.replacement",
                                    frame: frame)
            content.addSubview(buttons[0])
            if variant == "ambiguous_candidates" {
                // Same frame/title/identifier: source order must not silently
                // resolve two distinct replacement objects into one authority.
                let duplicate = makeButton(title: "Refetch target", identifier: "fixture.refetch.target", frame: frame)
                buttons.append(duplicate); content.addSubview(duplicate)
            }
        case "value_only_change":
            field.stringValue = "Refetch changed value"
            NSAccessibility.post(element: field, notification: .valueChanged)
        default: return false
        }
        mutation = variant
        NSAccessibility.post(element: content, notification: .layoutChanged)
        return true
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
    }

    @objc private func pressed(_ sender: Button) {
        actionCounts[sender.instance, default: 0] += 1
        actions.append(["instance": sender.instance, "generation": generation,
                        "at": Date().timeIntervalSince1970 * 1000])
        if actions.count > 128 { actionsDropped += actions.count - 128; actions.removeFirst(actions.count - 128) }
        changed?()
    }

    func state() -> [String: Any] {
        ["generation": generation, "mutation": mutation, "originalInstance": originalInstance,
         "windowId": window.windowNumber, "visible": window.isVisible, "key": window.isKeyWindow,
         "fieldValue": field.currentEditor()?.string ?? field.stringValue,
         "actionCounts": actionCounts, "actions": actions, "actionsDropped": actionsDropped,
         "controls": buttons.enumerated().map { index, button -> [String: Any] in
             ["instance": button.instance, "order": index, "title": button.title,
              "identifier": button.accessibilityIdentifier(),
              "frame": ["x": button.frame.minX, "y": button.frame.minY,
                        "width": button.frame.width, "height": button.frame.height]]
         }]
    }
}

/// Disposable AppKit surfaces for checking whether a compact focused-field
/// signature can distinguish three identically labelled controls. The fixture
/// has a private object-identity oracle that the agent/Driver never receives.
/// Constructing it does not order, activate or focus any window.
@MainActor
final class ContextSignatureLab {
    private final class Field: NSTextField {
        let instance = UUID().uuidString
    }
    let window: NSWindow
    private let content = NSView()
    private var groups: [NSView] = []
    private var fields: [Field] = []
    private var generation = 0
    private var mutation = "reset"

    init() {
        window = NSWindow(contentRect: NSRect(x: 210, y: 190, width: 580, height: 405),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Companion Context Signature Fixture"
        window.isReleasedWhenClosed = false
        window.contentView = content
        reset()
    }

    private func addField(_ name: String, value: String, identifier: String, at index: Int) {
        let group = NSView(frame: NSRect(x: 20, y: 280 - index * 96, width: 535, height: 86))
        group.setAccessibilityElement(true)
        group.setAccessibilityRole(.group)
        group.setAccessibilityLabel("Compose \(name)")
        let label = NSTextField(labelWithString: "Compose \(name)")
        label.frame = NSRect(x: 4, y: 58, width: 510, height: 18)
        group.addSubview(label)
        let field = Field(frame: NSRect(x: 4, y: 14, width: 505, height: 30))
        field.stringValue = value
        field.setAccessibilityLabel("Message body")
        field.setAccessibilityIdentifier(identifier)
        group.addSubview(field)
        content.addSubview(group)
        groups.append(group); fields.append(field)
    }

    func reset() {
        for group in groups { group.removeFromSuperview() }
        groups.removeAll(); fields.removeAll()
        generation += 1; mutation = "reset"
        addField("A", value: "First draft", identifier: "fixture.context.a", at: 0)
        addField("B", value: "Second draft", identifier: "fixture.context.b", at: 1)
        addField("C", value: "Third draft", identifier: "fixture.context.c", at: 2)
    }

    /// A background-only window; does NOT change the user's active app.
    func showBackground() { window.orderBack(nil) }

    /// This is intentionally separate, explicit and may bring the fixture to
    /// foreground. Automated offscreen runs must never invoke it.
    func focusB() {
        guard fields.count > 1 else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(fields[1])
    }

    func mutate(_ variant: String) -> Bool {
        guard mutation == "reset", fields.count == 3 else { return false }
        switch variant {
        case "replace_b_same_identifier", "replace_b_new_identifier":
            let old = fields[1]
            let frame = old.frame, value = old.stringValue
            old.removeFromSuperview()
            let replacement = Field(frame: frame)
            replacement.stringValue = value
            replacement.setAccessibilityLabel("Message body")
            replacement.setAccessibilityIdentifier(variant == "replace_b_same_identifier"
                ? "fixture.context.b" : "fixture.context.replacement")
            groups[1].addSubview(replacement)
            fields[1] = replacement
        case "reorder_groups":
            for group in groups { group.removeFromSuperview() }
            for group in groups.reversed() { content.addSubview(group) }
        case "change_b_value":
            fields[1].stringValue = "Changed before CUA input"
        default: return false
        }
        mutation = variant
        NSAccessibility.post(element: content, notification: .layoutChanged)
        return true
    }

    func state() -> [String: Any] {
        ["generation": generation, "mutation": mutation,
         "windowId": window.windowNumber, "visible": window.isVisible, "key": window.isKeyWindow,
         "controls": fields.enumerated().map { index, field in
            ["index": index, "oracleInstance": field.instance,
             "role": "AXTextField", "label": field.accessibilityLabel() ?? "",
             "identifier": field.accessibilityIdentifier(),
             "ancestor": groups[index].accessibilityLabel() ?? "",
             "text": field.currentEditor()?.string ?? field.stringValue] as [String: Any]
         }]
    }
}

/// Real nil-target AppKit action routing, independent of an explicitly targeted button.
@MainActor
final class ResponderProbeView: NSView {
    var invoked: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    @objc func recordResponderAction(_ sender: Any?) { invoked?() }
}

@MainActor
final class ResponderProbeLab {
    let window: NSWindow
    let view: ResponderProbeView
    private var count = 0
    private var events: [[String: Any]] = []
    var changed: (() -> Void)?
    init() {
        window = NSWindow(contentRect: NSRect(x: 280, y: 240, width: 420, height: 180),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Companion Native Fixture — Responder Probe"; window.isReleasedWhenClosed = false
        view = ResponderProbeView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        let button = NSButton(title: "Invoke responder action", target: nil, action: #selector(ResponderProbeView.recordResponderAction(_:)))
        button.frame = NSRect(x: 30, y: 65, width: 350, height: 40)
        button.setAccessibilityIdentifier("fixture.responder.invoke")
        view.addSubview(button); window.contentView = view
        view.invoked = { [weak self] in
            guard let self else { return }
            self.count += 1
            if self.events.count < 32 { self.events.append(["uptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
                "appActive": NSApp.isActive, "windowKey": self.window.isKeyWindow]) }
            self.changed?()
        }
    }
    func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view) }
    func triggerSelfTest() {
        _ = NSApp.sendAction(#selector(ResponderProbeView.recordResponderAction(_:)), to: nil, from: nil)
    }
    func state() -> [String: Any] { ["count":count,"events":events,"windowId":window.windowNumber,
        "visible":window.isVisible,"key":window.isKeyWindow,"responderAttached":window.firstResponder === view] }
}

/// A standard rich editor; its paste override supplies an independent target
/// effect and a deterministic competing clipboard writer after consumption.
@MainActor
final class RichProbeEditor: NSTextView {
    var pasted: (() -> Void)?
    override func paste(_ sender: Any?) { super.paste(sender); pasted?() }
}

@MainActor
final class RichPasteLab {
    let window: NSWindow
    let editor: RichProbeEditor
    var changed: (() -> Void)?
    private var pastes = 0
    private var original: [[NSPasteboard.PasteboardType: Data]]?
    private var marker: String?
    private var ownedCount: Int?
    private var writerStatus = "idle"
    init() {
        window = NSWindow(contentRect: NSRect(x: 220, y: 240, width: 520, height: 300),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Companion Native Fixture — Rich Paste"; window.isReleasedWhenClosed = false
        editor = RichProbeEditor(frame: NSRect(x: 20, y: 20, width: 480, height: 260))
        editor.isRichText = true; editor.isEditable = true
        editor.setAccessibilityIdentifier("fixture.rich.editor")
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 300))
        content.addSubview(editor); window.contentView = content
        editor.pasted = { [weak self] in
            guard let self else { return }; self.pastes += 1
            if let marker = self.marker, ["armed", "wrote_newer_owned_payload"].contains(self.writerStatus) {
                let marker = marker + "." + String(self.pastes)
                self.marker = marker
                let board = NSPasteboard.general; board.clearContents()
                self.writerStatus = board.setString(marker, forType: .string) ? "wrote_newer_owned_payload" : "write_failed"
                self.ownedCount = board.changeCount
            }
            self.changed?()
        }
    }
    func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(editor) }
    func reset() {
        guard original == nil else { writerStatus = "cleanup_required"; return }
        editor.textStorage?.setAttributedString(NSAttributedString(string: "")); editor.setSelectedRange(NSRange(location: 0, length: 0)); show()
    }
    func armWriter(_ value: String) {
        guard original == nil, value.hasPrefix("Companion newer writer ") else { writerStatus = "invalid_or_already_owned"; return }
        let board = NSPasteboard.general, count = board.changeCount, items = board.pasteboardItems ?? []
        guard items.count <= 64 else { writerStatus = "capture_limit"; return }
        var snapshot: [[NSPasteboard.PasteboardType: Data]] = []; var total = 0
        for item in items {
            guard item.types.count <= 128 else { writerStatus = "capture_limit"; return }
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { writerStatus = "capture_failed"; return }
                total += data.count; guard total <= 32 * 1024 * 1024 else { writerStatus = "capture_limit"; return }
                types[type] = data
            }
            snapshot.append(types)
        }
        guard board.changeCount == count else { writerStatus = "capture_changed"; return }
        original = snapshot; marker = value; writerStatus = "armed"
    }
    func cleanupWriter() {
        guard let original else { return }
        let board = NSPasteboard.general
        defer { self.original = nil; marker = nil; ownedCount = nil }
        // Never overwrite a clipboard whose identity changed after our writer.
        guard let ownedCount, board.changeCount == ownedCount,
              board.string(forType: .string) == marker else { writerStatus = "left_changed_clipboard_untouched"; return }
        let items = original.map { types -> NSPasteboardItem in
            let item = NSPasteboardItem(); for (type, data) in types { item.setData(data, forType: type) }; return item
        }
        board.clearContents()
        writerStatus = items.isEmpty || board.writeObjects(items) ? "restored_original" : "restore_failed"
    }
    func state() -> [String: Any] {
        var bold = 0, italic = 0
        if let text = editor.textStorage {
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
                if let font = font as? NSFont {
                    if font.fontDescriptor.symbolicTraits.contains(.bold) { bold += range.length }
                    if font.fontDescriptor.symbolicTraits.contains(.italic) { italic += range.length }
                }
            }
        }
        let board = NSPasteboard.general
        return ["visible":window.isVisible,"key":window.isKeyWindow,"windowId":window.windowNumber,
                "frame":["x":window.frame.minX,"y":window.frame.minY,"width":window.frame.width,"height":window.frame.height],
                "backingScale":window.backingScaleFactor,"minimized":window.isMiniaturized,
                "selection":[editor.selectedRange().location,editor.selectedRange().length],
                "text":editor.string,"boldUTF16Length":bold,"italicUTF16Length":italic,"pastes":pastes,
                "writerStatus":writerStatus,"writerStillOwnsClipboard":ownedCount == board.changeCount && marker != nil && board.string(forType:.string) == marker]
    }
}

/// Opt-in return/settling oracle. The lab owns its one pending timer; reset
/// invalidates it and advances generation before another trial can be armed.
@MainActor
final class DelayedEffectLab: NSObject {
    private enum Phase: String { case idle, armed, pending, applied }
    private enum Effect: String { case quiet, value, window, activation }
    let window: NSWindow
    private let field = NSTextField(string: "Delayed effect initial")
    private var effectWindow: NSWindow?
    private var pending: Timer?
    private var phase = Phase.idle
    private var effect = Effect.quiet
    private var delayMs = 0.0
    private var generation = 0
    private var actionCount = 0
    private var effectCount = 0
    private var events: [[String: Any]] = []
    private var eventsDropped = 0
    var changed: (() -> Void)?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 240, y: 180, width: 520, height: 280),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Companion Native Fixture — Delayed Effect"
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 280))
        let label = NSTextField(labelWithString: "Disposable action-return and settling lab")
        label.frame = NSRect(x: 24, y: 226, width: 470, height: 24)
        field.frame = NSRect(x: 24, y: 160, width: 470, height: 32)
        field.isEditable = false
        field.setAccessibilityIdentifier("fixture.delayed.value")
        let button = NSButton(title: "Trigger delayed effect", target: self, action: #selector(pressed(_:)))
        button.frame = NSRect(x: 24, y: 80, width: 240, height: 32)
        button.setAccessibilityIdentifier("fixture.delayed.trigger")
        content.addSubview(label); content.addSubview(field); content.addSubview(button)
        content.addSubview(ObservationMarker(frame: NSRect(x: 368, y: 254, width: 128, height: 12),
                                            bits: [1,1,0,1,0,0,0,1]))
        window.contentView = content
        reset()
    }

    private func record(_ kind: String, origin: String? = nil) {
        var entry: [String: Any] = ["kind": kind, "generation": generation,
                                   "wallMs": Date().timeIntervalSince1970 * 1000,
                                   "uptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
                                   "appActive": NSApp.isActive, "labKey": window.isKeyWindow,
                                   "resultKey": effectWindow?.isKeyWindow ?? false,
                                   "resultVisible": effectWindow?.isVisible ?? false]
        if kind == "scheduled" {
            entry["delayMs"] = delayMs
            entry["deadlineUptimeMs"] = ProcessInfo.processInfo.systemUptime * 1000 + delayMs
        }
        if let origin { entry["origin"] = origin }
        events.append(entry)
        if events.count > 128 {
            eventsDropped += events.count - 128
            events.removeFirst(events.count - 128)
        }
    }

    func reset() {
        generation += 1
        pending?.invalidate(); pending = nil
        effectWindow?.close(); effectWindow = nil
        phase = .idle; effect = .quiet; delayMs = 0
        actionCount = 0; effectCount = 0; events.removeAll(); eventsDropped = 0
        field.stringValue = "Delayed effect initial"
        record("reset")
    }

    func arm(mode: String, delayMs: Double) -> Bool {
        guard phase == .idle, let mode = Effect(rawValue: mode),
              delayMs.isFinite, (0...2000).contains(delayMs) else { return false }
        effect = mode; self.delayMs = delayMs; phase = .armed
        record("armed")
        return true
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func pressed(_ sender: NSButton) { trigger(origin: "button_action") }

    /// Validates the oracle without exercising a computer-use backend. Its
    /// origin is retained so these events cannot be counted as backend trials.
    func triggerSelfTest() { trigger(origin: "fixture_self_test") }

    private func trigger(origin: String) {
        actionCount += 1; record("action", origin: origin)
        guard phase == .armed else { record("refused_unarmed_action", origin: origin); changed?(); return }
        if effect == .quiet {
            phase = .applied; record("quiet_completed"); changed?(); return
        }
        phase = .pending
        let admittedGeneration = generation
        record("scheduled")
        let timer = Timer(timeInterval: delayMs / 1000, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == admittedGeneration, self.phase == .pending else { return }
                self.pending = nil
                self.record("timer_fired")
                self.applyEffect()
            }
        }
        pending = timer
        RunLoop.main.add(timer, forMode: .common)
        changed?()
    }

    private func applyEffect() {
        switch effect {
        case .quiet: return
        case .value:
            field.stringValue = "Delayed effect generation \(generation)"
            NSAccessibility.post(element: field, notification: .valueChanged)
        case .window, .activation:
            if effectWindow == nil {
                let child = NSWindow(contentRect: NSRect(x: 800, y: 180, width: 320, height: 160),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
                child.title = "Companion Native Fixture — Delayed Result"
                child.isReleasedWhenClosed = false
                effectWindow = child
            }
            if effect == .activation {
                record("activation_requested")
                if #available(macOS 14.0, *) { NSApp.activate() }
                else { NSApp.activate(ignoringOtherApps: true) }
                effectWindow?.makeKeyAndOrderFront(nil)
                record("activation_returned")
            } else { effectWindow?.orderFrontRegardless() }
        }
        effectCount += 1; phase = .applied
        record("effect_applied"); changed?()
    }

    func stop() {
        generation += 1; pending?.invalidate(); pending = nil
        phase = .idle; record("stopped")
    }

    func state() -> [String: Any] {
        ["generation": generation, "phase": phase.rawValue, "mode": effect.rawValue,
         "clockWallMs": Date().timeIntervalSince1970 * 1000,
         "clockUptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
         "delayMs": delayMs, "pendingTimer": pending != nil, "actionCount": actionCount,
         "effectCount": effectCount, "events": events, "eventsDropped": eventsDropped,
         "value": field.stringValue, "visible": window.isVisible, "key": window.isKeyWindow,
         "windowId": window.windowNumber,
         "frame": ["width": window.frame.width, "height": window.frame.height],
         "backingScale": window.backingScaleFactor,
         "visualMarker": ["bits": [1,1,0,1,0,0,0,1], "frame": ["x": 368, "y": 254, "width": 128, "height": 12]],
         "effectWindowId": effectWindow?.windowNumber ?? 0,
         "effectVisible": effectWindow?.isVisible ?? false,
         "effectKey": effectWindow?.isKeyWindow ?? false]
    }
}

/// Disposable UI oracle. Opt-in clipboard fingerprints never persist contents.
@MainActor
final class NativeFixture: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    private var windows: [NSWindow] = []
    private var fields: [NSTextField] = []
    private var clicks = 0
    private var clicksByWindow = [0, 0]
    private var lastClick: [String: Any] = [:]
    private var timer: Timer?
    private var lastCommand = ""
    private var blocked = false
    // Oracle-only foreground sampling. No foreign app identities, titles, or
    // window contents are retained. Every state publish is one sample.
    private var lastForegroundOwned: Bool?
    private var foregroundTransitionCount = 0
    private var externalForegroundSampleCount = 0
    private var clipboardFingerprint: [String: Any] = [:]
    private var clipboardCleanup = "not_requested"
    private var keyEvents: [[String: Any]] = []
    private var keyEventCount = 0
    private var keyEventsDropped = 0
    private var eventMonitor: Any?
    private var observeMouse = false
    private var mouseEvents: [[String: Any]] = []
    private var mouseEventCount = 0
    private var mouseEventsDropped = 0
    private var gestureWindow: NSWindow?
    private var refetchLab: RefetchLab?
    private var refetchCommandStatus = "not_requested"
    private var contextSignatureLab: ContextSignatureLab?
    private var contextSignatureCommandStatus = "not_requested"
    private var delayedLab: DelayedEffectLab?
    private var responderLab: ResponderProbeLab?
    private var richLab: RichPasteLab?
    private var identitySheet: NSWindow?
    private var delayedCommandStatus = "not_requested"
    private var scrollView: NSScrollView?
    private var gesturePad: GesturePad?
    private var scrollerProbe: ScrollerActionProbe?
    private weak var observedScroller: NSScroller?
    private var scrollerActions: [[String: Any]] = []
    private var scrollerActionCount = 0
    private var scrollerActionsDropped = 0
    private var viewportSamples: [[String: Any]] = []
    private var viewportSamplesDropped = 0
    private var editMenuPositiveControl: [String: Any] = ["status": "not_run"]
    private let directory: URL
    init(directory: URL) { self.directory = directory; super.init() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let item = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Fixture", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu; menu.addItem(item); NSApplication.shared.mainMenu = menu
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu; menu.addItem(editItem)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if [.keyDown, .keyUp, .flagsChanged].contains(event.type) {
                    self.keyEventCount += 1
                    self.keyEvents.append(["type": String(describing: event.type), "keyCode": event.keyCode,
                                           "flags": event.modifierFlags.rawValue,
                                           "window": event.windowNumber,
                                           "wallMs": Date().timeIntervalSince1970 * 1000,
                                           "uptimeMs": ProcessInfo.processInfo.systemUptime * 1000])
                    if self.keyEvents.count > 128 {
                        self.keyEventsDropped += self.keyEvents.count - 128
                        self.keyEvents.removeFirst(self.keyEvents.count - 128)
                    }
                } else if self.observeMouse {
                    self.mouseEventCount += 1
                    var recorded: [String: Any] = ["sequence": self.mouseEventCount, "type": String(describing: event.type),
                                             "kind": event.type == .scrollWheel ? "scroll" : "mouse", "window": event.windowNumber,
                                             "wallMs": Date().timeIntervalSince1970 * 1000,
                                             "uptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
                                             "deltaY": event.type == .scrollWheel ? event.scrollingDeltaY : 0,
                                             "deltaX": event.type == .scrollWheel ? event.scrollingDeltaX : 0]
                    recorded.merge(fixturePointFields(event.locationInWindow)) { _, value in value }
                    self.mouseEvents.append(recorded)
                    if self.mouseEvents.count > 128 {
                        let excess = self.mouseEvents.count - 128
                        self.mouseEventsDropped += excess; self.mouseEvents.removeFirst(excess)
                    }
                }
            }
            return event
        }
        for (index, name) in ["A", "B"].enumerated() {
            let window = NSWindow(contentRect: NSRect(x: 180 + index * 520, y: 300, width: 480, height: 260),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Companion Native Fixture — \(name)"
            window.isReleasedWhenClosed = false
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 260))
            view.addSubview(ObservationMarker(frame: NSRect(x: 24, y: 236, width: 128, height: 12),
                                             bits: index == 0 ? [1,0,1,1,0,0,1,0] : [0,1,0,0,1,1,0,1]))
            let label = NSTextField(labelWithString: "Disposable native computer-use fixture \(name)")
            label.frame = NSRect(x: 24, y: 200, width: 430, height: 24)
            let field = NSTextField(string: "Initial \(name): hello 👋 नमस्ते")
            field.frame = NSRect(x: 24, y: 130, width: 430, height: 32)
            field.setAccessibilityIdentifier("fixture.field.\(name)")
            field.setAccessibilityLabel("Fixture text \(name)")
            field.delegate = self
            let button = NSButton(title: "Count click \(name)", target: self, action: #selector(countClick(_:)))
            button.frame = NSRect(x: 24, y: 60, width: 180, height: 32)
            button.setAccessibilityIdentifier("fixture.button.\(name)")
            view.addSubview(label); view.addSubview(field); view.addSubview(button)
            window.contentView = view
            windows.append(window); fields.append(field)
            window.orderFront(nil)
        }
        // The mailbox belongs to the previous process until a new command is
        // written. In particular, never replay its shutdown on this launch.
        if let data = try? Data(contentsOf: directory.appendingPathComponent("command.json")),
           let previous = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            lastCommand = previous["id"] as? String ?? ""
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        publish()
    }

    @objc private func countClick(_ sender: NSButton) {
        clicks += 1
        if let index = windows.firstIndex(where: { $0 === sender.window }) { clicksByWindow[index] += 1 }
        lastClick = ["at": Date().timeIntervalSince1970, "button": sender.accessibilityIdentifier(),
                     "eventType": NSApplication.shared.currentEvent.map { String(describing: $0.type) } ?? "none"]
        publish()
    }
    func controlTextDidChange(_ notification: Notification) { publish() }
    private func tick() {
        let path = directory.appendingPathComponent("command.json")
        if let data = try? Data(contentsOf: path),
           let command = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let id = command["id"] as? String, id != lastCommand {
            lastCommand = id
            let index = command["window"] as? Int ?? 0
            if windows.indices.contains(index) {
                switch command["action"] as? String {
                case "snapshot": break
                case "selectAllSelfTest":
                    // Fixture-only positive control. Never counted as backend
                    // input: exercise AppKit's real menu/responder route from
                    // an empty selection before interpreting a key trial.
                    if windows[index].isKeyWindow, let editor = fields[index].currentEditor(),
                       let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                           modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: windows[index].windowNumber, context: nil,
                           characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0) {
                        editor.selectedRange = NSRange(location: 0, length: 0)
                        let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
                        editMenuPositiveControl = ["origin": "fixture_self_test", "status": "observed",
                            "handled": handled, "windowId": windows[index].windowNumber,
                            "expectedLength": (editor.string as NSString).length,
                            "selection": [editor.selectedRange.location, editor.selectedRange.length]]
                    } else { editMenuPositiveControl = ["origin": "fixture_self_test", "status": "precondition_unavailable"] }
                case "showRichPaste":
                    if richLab == nil { richLab = RichPasteLab(); richLab?.changed = { [weak self] in self?.publish() } }
                    richLab?.show()
                case "resetRichPaste": richLab?.reset()
                case "armNewerClipboardWriter": richLab?.armWriter(command["marker"] as? String ?? "")
                case "cleanupNewerClipboardWriter": richLab?.cleanupWriter()
                case "showResponderProbe":
                    if responderLab == nil {
                        responderLab = ResponderProbeLab()
                        responderLab?.changed = { [weak self] in self?.publish() }
                    }
                    responderLab?.show()
                case "triggerResponderSelfTest": responderLab?.triggerSelfTest()
                case "showRefetch":
                    if refetchLab == nil {
                        refetchLab = RefetchLab()
                        refetchLab?.changed = { [weak self] in self?.publish() }
                    }
                    refetchLab?.show(); refetchCommandStatus = "shown"
                case "resetRefetch":
                    if let refetchLab { refetchLab.reset(); refetchCommandStatus = "reset" }
                    else { refetchCommandStatus = "refused_lab_not_open" }
                case "mutateRefetch":
                    refetchCommandStatus = refetchLab?.mutate(command["variant"] as? String ?? "") == true
                        ? "mutated" : "refused_variant_or_state"
                case "showContextSignatureBackground":
                    if contextSignatureLab == nil { contextSignatureLab = ContextSignatureLab() }
                    contextSignatureLab?.showBackground(); contextSignatureCommandStatus = "background"
                case "focusContextSignatureB":
                    if let contextSignatureLab { contextSignatureLab.focusB(); contextSignatureCommandStatus = "foreground" }
                    else { contextSignatureCommandStatus = "refused_lab_not_open" }
                case "resetContextSignature":
                    if let contextSignatureLab { contextSignatureLab.reset(); contextSignatureCommandStatus = "reset" }
                    else { contextSignatureCommandStatus = "refused_lab_not_open" }
                case "mutateContextSignature":
                    contextSignatureCommandStatus = contextSignatureLab?.mutate(command["variant"] as? String ?? "") == true
                        ? "mutated" : "refused_variant_or_state"
                case "showDelayedEffect":
                    if delayedLab == nil {
                        delayedLab = DelayedEffectLab()
                        delayedLab?.changed = { [weak self] in self?.publish() }
                    }
                    delayedLab?.show(); delayedCommandStatus = "shown"
                case "resetDelayedEffect":
                    if let delayedLab { delayedLab.reset(); delayedCommandStatus = "reset" }
                    else { delayedCommandStatus = "refused_lab_not_open" }
                case "armDelayedEffect":
                    delayedCommandStatus = delayedLab?.arm(mode: command["mode"] as? String ?? "",
                                                          delayMs: command["delayMs"] as? Double ?? -1) == true
                        ? "armed" : "refused_variant_or_state"
                case "triggerDelayedEffectSelfTest":
                    if let delayedLab { delayedLab.triggerSelfTest(); delayedCommandStatus = "self_test_triggered" }
                    else { delayedCommandStatus = "refused_lab_not_open" }
                case "showGestures": showGestures()
                case "observeMouse":
                    mouseEvents.removeAll(); mouseEventCount = 0; mouseEventsDropped = 0; observeMouse = true
                    gesturePad?.resetEventsIfReleased()
                    scrollerActions.removeAll(); scrollerActionCount = 0; scrollerActionsDropped = 0
                    viewportSamples.removeAll(); viewportSamplesDropped = 0
                case "clipboardFingerprint": captureClipboardFingerprint()
                case "seedOwnedTestClipboard":
                    let board = NSPasteboard.general
                    if let expected = command["payload"] as? String,
                       expected.hasPrefix("Companion clipboard fixture "),
                       let count = command["changeCount"] as? Int,
                       board.changeCount == count, (board.pasteboardItems ?? []).isEmpty {
                        let first = NSPasteboardItem(), second = NSPasteboardItem()
                        first.setString(expected, forType: .string)
                        first.setData(expected.data(using: .utf16)!, forType: .init("public.utf16-external-plain-text"))
                        second.setString(expected + " second item", forType: .string)
                        board.clearContents()
                        clipboardCleanup = board.writeObjects([first, second]) ? "seeded_owned_test_payload" : "seed_failed"
                    } else { clipboardCleanup = "refused_nonempty_or_changed_clipboard" }
                case "clearOwnedTestClipboard":
                    // Only a known test payload can be cleaned up, and only
                    // against the caller's just-observed change count.
                    let board = NSPasteboard.general
                    let items = board.pasteboardItems ?? []
                    if let expected = command["payload"] as? String,
                       (expected.hasPrefix("Paste verified ") || expected.hasPrefix("Companion clipboard fixture ")),
                       let count = command["changeCount"] as? Int,
                       board.changeCount == count,
                       items.first?.string(forType: .string) == expected,
                       (items.count == 1 || (items.count == 2 && expected.hasPrefix("Companion clipboard fixture ") && items[1].string(forType: .string) == expected + " second item")) {
                        board.clearContents(); clipboardCleanup = "cleared_owned_test_payload"
                    } else { clipboardCleanup = "refused_changed_or_foreign_payload" }
                case "block":
                    // Fixture-only synchronization: publish proof of the stall
                    // before blocking AX responses on this app's main thread.
                    blocked = true; publish()
                    let duration = min(3000, max(0, command["durationMs"] as? Double ?? 0))
                    Thread.sleep(forTimeInterval: duration / 1000)
                    blocked = false
                case "showIdentitySheet":
                    if identitySheet == nil {
                        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                                             styleMask: [.titled], backing: .buffered, defer: false)
                        sheet.title = "Companion Identity Modal Guard"
                        sheet.isReleasedWhenClosed = false
                        sheet.contentView?.addSubview(NSTextField(labelWithString: "Disposable sheet blocks document editing"))
                        identitySheet = sheet
                        windows[index].beginSheet(sheet)
                    }
                case "endIdentitySheet":
                    dismissIdentitySheet()
                case "set": fields[index].stringValue = command["text"] as? String ?? ""
                case "focus": NSApplication.shared.activate(ignoringOtherApps: true); windows[index].makeKeyAndOrderFront(nil); windows[index].makeFirstResponder(fields[index])
                case "close": windows[index].close()
                case "minimize": windows[index].miniaturize(nil)
                case "restore": windows[index].deminiaturize(nil)
                default: break
                }
            }
            if command["action"] as? String == "quit" {
                dismissIdentitySheet()
                NSApplication.shared.terminate(nil)
            }
        }
        publish()
    }
    private func dismissIdentitySheet() {
        guard let sheet = identitySheet else { return }
        sheet.sheetParent?.endSheet(sheet)
        sheet.orderOut(nil); identitySheet = nil
    }
    private func showGestures() {
        if gestureWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 250, y: 100, width: 600, height: 480),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Companion Native Fixture — Gestures"; window.isReleasedWhenClosed = false
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 480))
            let scroll = NSScrollView(frame: NSRect(x: 20, y: 200, width: 560, height: 260))
            scroll.hasVerticalScroller = true
            scroll.setAccessibilityIdentifier("fixture.scroll")
            let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 540, height: 3000))
            text.isEditable = false; text.isSelectable = false; text.isVerticallyResizable = true
            text.string = (1...150).map { "Disposable scroll row \($0)" }.joined(separator: "\n")
            text.setAccessibilityIdentifier("fixture.scroll.text")
            scroll.documentView = text
            let pad = GesturePad(frame: NSRect(x: 20, y: 20, width: 560, height: 140))
            pad.setAccessibilityElement(true); pad.setAccessibilityRole(.group)
            pad.setAccessibilityIdentifier("fixture.drag.pad"); pad.setAccessibilityLabel("Disposable drag target")
            pad.changed = { [weak self] in self?.publish() }
            content.addSubview(scroll); content.addSubview(pad); window.contentView = content
            gestureWindow = window; scrollView = scroll; gesturePad = pad
            if let scroller = scroll.verticalScroller, let target = scroller.target, let action = scroller.action {
                let probe = ScrollerActionProbe(target: target, action: action)
                probe.observed = { [weak self] sender, phase, forwarded in
                    guard let self, self.observeMouse else { return }
                    if phase == "begin" { self.scrollerActionCount += 1 }
                    self.scrollerActions.append(["sequence": self.scrollerActionCount, "phase": phase,
                        "at": Date().timeIntervalSince1970 * 1000, "part": sender.hitPart.rawValue,
                        "forwarded": forwarded.map { $0 as Any } ?? NSNull(),
                        "scrollY": self.scrollView?.documentVisibleRect.minY ?? 0])
                    if self.scrollerActions.count > 128 {
                        self.scrollerActionsDropped += self.scrollerActions.count - 128
                        self.scrollerActions.removeFirst(self.scrollerActions.count - 128)
                    }
                }
                scroller.target = probe; scroller.action = #selector(ScrollerActionProbe.forwardAction(_:))
                scrollerProbe = probe; observedScroller = scroller
            }
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        gestureWindow?.makeKeyAndOrderFront(nil)
    }
    private func gestureState() -> [String: Any] {
        guard let window = gestureWindow, let pad = gesturePad, let scroll = scrollView else { return ["visible": false] }
        func frame(_ view: NSView) -> [String: Double] {
            let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            return ["x": rect.minX, "y": top - rect.maxY, "width": rect.width, "height": rect.height]
        }
        return ["visible": window.isVisible, "key": window.isKeyWindow, "scrollY": scroll.documentVisibleRect.minY,
                "windowWidth": window.frame.width, "windowHeight": window.frame.height,
                "viewportHeight": scroll.documentVisibleRect.height,
                "documentHeight": scroll.documentView?.bounds.height ?? 0, "held": pad.held,
                "events": pad.events, "padScreenFrame": frame(pad), "scrollScreenFrame": frame(scroll)]
    }
    private func captureClipboardFingerprint() {
        let board = NSPasteboard.general
        let before = board.changeCount
        let items = board.pasteboardItems ?? []
        guard items.count <= 64 else { clipboardFingerprint = ["status": "limit"]; return }
        var hash = SHA256(), total = 0, count = 0
        func append(_ data: Data) {
            var length = UInt64(data.count).littleEndian
            withUnsafeBytes(of: &length) { hash.update(data: Data($0)) }
            hash.update(data: data)
        }
        append(Data(String(items.count).utf8))
        for item in items {
            let types = item.types.sorted { $0.rawValue < $1.rawValue }
            guard types.count <= 128 else { clipboardFingerprint = ["status": "limit"]; return }
            append(Data(String(types.count).utf8))
            for type in types {
                guard let data = item.data(forType: type) else { clipboardFingerprint = ["status": "unreadable"]; return }
                total += data.count; count += 1
                guard total <= 32 * 1024 * 1024 else { clipboardFingerprint = ["status": "limit"]; return }
                append(Data(type.rawValue.utf8)); append(data)
            }
        }
        guard before == board.changeCount else { clipboardFingerprint = ["status": "unstable"]; return }
        clipboardFingerprint = ["status": "captured", "sha256": hash.finalize().map { String(format: "%02x", $0) }.joined(),
                                "items": items.count, "representations": count, "bytes": total, "changeCount": before]
    }
    private var scrollerProbeHealthy: Bool {
        guard let scroller = scrollView?.verticalScroller, let scrollerProbe else { return false }
        return scroller === observedScroller && (scroller.target as AnyObject?) === scrollerProbe
            && scroller.action == #selector(ScrollerActionProbe.forwardAction(_:))
    }
    private func publish() {
        let publishedAt = Date().timeIntervalSince1970 * 1000
        let foregroundOwned = NSWorkspace.shared.frontmostApplication?.processIdentifier
            == ProcessInfo.processInfo.processIdentifier
        if let lastForegroundOwned, lastForegroundOwned != foregroundOwned {
            foregroundTransitionCount += 1
        }
        if !foregroundOwned { externalForegroundSampleCount += 1 }
        lastForegroundOwned = foregroundOwned
        if observeMouse, let scrollView {
            let offset = Double(scrollView.documentVisibleRect.minY)
            if (viewportSamples.last?["scrollY"] as? Double) != offset {
                viewportSamples.append(["at": publishedAt, "scrollY": offset])
                if viewportSamples.count > 128 {
                    viewportSamplesDropped += viewportSamples.count - 128
                    viewportSamples.removeFirst(viewportSamples.count - 128)
                }
            }
        }
        let state: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier, "publishedAt": publishedAt, "clicks": clicks,
            "clockUptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
            "lastClick": lastClick,
            "lastCommand": lastCommand, "blocked": blocked, "active": NSApplication.shared.isActive,
            "foregroundOwned": foregroundOwned,
            "foregroundTransitionCount": foregroundTransitionCount,
            "externalForegroundSampleCount": externalForegroundSampleCount,
            "clipboardFingerprint": clipboardFingerprint,
            "clipboardCleanup": clipboardCleanup, "keyEvents": keyEvents, "keyEventCount": keyEventCount,
            "keyEventsDropped": keyEventsDropped,
            "mouseEvents": mouseEvents, "observingMouse": observeMouse,
            "mouseEventCount": mouseEventCount, "mouseEventsDropped": mouseEventsDropped,
            "gestures": gestureState(),
            "refetch": refetchLab?.state() ?? ["visible": false], "refetchCommandStatus": refetchCommandStatus,
            "contextSignature": contextSignatureLab?.state() ?? ["visible": false],
            "contextSignatureCommandStatus": contextSignatureCommandStatus,
            "responderProbe": responderLab?.state() ?? ["visible": false],
            "richPaste": richLab?.state() ?? ["visible": false],
            "identitySheet": ["visible": identitySheet?.isVisible ?? false,
                              "key": identitySheet?.isKeyWindow ?? false,
                              "windowId": identitySheet?.windowNumber ?? 0,
                              "parentWindowId": identitySheet?.sheetParent?.windowNumber ?? 0],
            "editMenuPositiveControl": editMenuPositiveControl,
            "delayedEffect": delayedLab?.state() ?? ["visible": false], "delayedCommandStatus": delayedCommandStatus,
            "scrollerProbeInstalled": scrollerProbe != nil, "scrollerProbeHealthy": scrollerProbeHealthy,
            "scrollerActions": scrollerActions, "scrollerActionCount": scrollerActionCount,
            "scrollerActionsDropped": scrollerActionsDropped,
            "viewportSamples": viewportSamples, "viewportSamplesDropped": viewportSamplesDropped,
            "axChildren": NSApplication.shared.accessibilityChildren()?.count ?? -1, "windows": windows.enumerated().map { index, window -> [String: Any] in
                var value: [String: Any] = ["title": window.title, "visible": window.isVisible,
                    "windowId": window.windowNumber,
                    "visualMarker": ["bits": index == 0 ? [1,0,1,1,0,0,1,0] : [0,1,0,0,1,1,0,1],
                                     "frame": ["x": 24, "y": 236, "width": 128, "height": 12]],
                    "key": window.isKeyWindow, "main": window.isMainWindow, "clicks": clicksByWindow[index],
                    "frame": ["x": window.frame.origin.x, "y": window.frame.origin.y,
                              "width": window.frame.width, "height": window.frame.height],
                    "backingScale": window.backingScaleFactor,
                    "minimized": window.isMiniaturized, "text": fields[index].stringValue]
                if let editor = fields[index].currentEditor() {
                    value["text"] = editor.string
                    value["selection"] = [editor.selectedRange.location, editor.selectedRange.length]
                }
                return value
            }]
        if let data = fixtureStateData(state) {
            try? data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        richLab?.cleanupWriter()
        timer?.invalidate()
        delayedLab?.stop()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        publish()
    }
}

let arguments = CommandLine.arguments
if arguments.dropFirst() == ["--serialization-self-test"] {
    let valid: [String: Any] = ["pid": 1, "lastCommand": "valid", "nested": [1, 2.5, true]]
    precondition(JSONSerialization.isValidJSONObject(valid))
    let good = try JSONSerialization.jsonObject(with: fixtureStateData(valid)!) as! [String: Any]
    precondition(good["publicationFailure"] == nil && good["lastCommand"] as? String == "valid")
    for (value, suffix) in [(Double.nan as Any, "non_finite"), (Double.infinity as Any, "non_finite"), (Date() as Any, "unsupported_type")] {
        let bad: [String: Any] = ["pid": 1, "lastCommand": "invalid", "nested": ["value": value]]
        let result = try JSONSerialization.jsonObject(with: fixtureStateData(bad)!) as! [String: Any]
        precondition(result["publicationFailure"] as? String == "invalid_json_state")
        precondition(result["invalidFields"] as? [String] == ["$.nested.value:" + suffix])
        precondition(result["lastCommand"] as? String == "invalid")
    }
    let missingPoint = fixturePointFields(NSPoint(x: CGFloat.nan, y: CGFloat.infinity))
    precondition(missingPoint["positionValid"] as? Bool == false)
    precondition(missingPoint["x"] is NSNull && missingPoint["y"] is NSNull)
    precondition(JSONSerialization.isValidJSONObject(missingPoint))
    let validPoint = fixturePointFields(NSPoint(x: 12, y: 34))
    precondition(validPoint["positionValid"] as? Bool == true && validPoint["x"] as? CGFloat == 12)
    print("{\"serializationChecks\":6,\"passed\":true}")
    exit(0)
}
guard arguments.count == 2 else { fatalError("Expected a disposable fixture output directory") }
let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let application = NSApplication.shared
// A standalone Swift 6 fixture entry point is not implicitly actor-isolated;
// this synchronous bootstrap runs on the process's original main thread.
let delegate = MainActor.assumeIsolated { NativeFixture(directory: directory) }
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
