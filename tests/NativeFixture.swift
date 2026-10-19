import AppKit
import CryptoKit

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
    private var clipboardFingerprint: [String: Any] = [:]
    private var clipboardCleanup = "not_requested"
    private var keyEvents: [[String: Any]] = []
    private var keyEventCount = 0
    private var eventMonitor: Any?
    private var observeMouse = false
    private var mouseEvents: [[String: Any]] = []
    private var mouseEventCount = 0
    private var mouseEventsDropped = 0
    private var gestureWindow: NSWindow?
    private var refetchLab: RefetchLab?
    private var refetchCommandStatus = "not_requested"
    private var scrollView: NSScrollView?
    private var gesturePad: GesturePad?
    private var scrollerProbe: ScrollerActionProbe?
    private weak var observedScroller: NSScroller?
    private var scrollerActions: [[String: Any]] = []
    private var scrollerActionCount = 0
    private var scrollerActionsDropped = 0
    private var viewportSamples: [[String: Any]] = []
    private var viewportSamplesDropped = 0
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
        editItem.submenu = editMenu; menu.addItem(editItem)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if [.keyDown, .keyUp, .flagsChanged].contains(event.type) {
                    self.keyEventCount += 1
                    self.keyEvents.append(["type": String(describing: event.type), "keyCode": event.keyCode,
                                           "flags": event.modifierFlags.rawValue])
                    if self.keyEvents.count > 128 { self.keyEvents.removeFirst(self.keyEvents.count - 128) }
                } else if self.observeMouse {
                    self.mouseEventCount += 1
                    self.mouseEvents.append(["sequence": self.mouseEventCount, "type": String(describing: event.type),
                                             "kind": event.type == .scrollWheel ? "scroll" : "mouse", "window": event.windowNumber,
                                             "x": event.locationInWindow.x, "y": event.locationInWindow.y,
                                             "deltaY": event.type == .scrollWheel ? event.scrollingDeltaY : 0,
                                             "deltaX": event.type == .scrollWheel ? event.scrollingDeltaX : 0])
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
                case "set": fields[index].stringValue = command["text"] as? String ?? ""
                case "focus": NSApplication.shared.activate(ignoringOtherApps: true); windows[index].makeKeyAndOrderFront(nil); windows[index].makeFirstResponder(fields[index])
                case "close": windows[index].close()
                case "minimize": windows[index].miniaturize(nil)
                case "restore": windows[index].deminiaturize(nil)
                default: break
                }
            }
            if command["action"] as? String == "quit" { NSApplication.shared.terminate(nil) }
        }
        publish()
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
            "lastClick": lastClick,
            "lastCommand": lastCommand, "blocked": blocked, "active": NSApplication.shared.isActive,
            "clipboardFingerprint": clipboardFingerprint,
            "clipboardCleanup": clipboardCleanup, "keyEvents": keyEvents, "keyEventCount": keyEventCount,
            "mouseEvents": mouseEvents, "observingMouse": observeMouse,
            "mouseEventCount": mouseEventCount, "mouseEventsDropped": mouseEventsDropped,
            "gestures": gestureState(),
            "refetch": refetchLab?.state() ?? ["visible": false], "refetchCommandStatus": refetchCommandStatus,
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
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        publish()
    }
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else { fatalError("Expected a disposable fixture output directory") }
let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let application = NSApplication.shared
let delegate = NativeFixture(directory: directory)
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
