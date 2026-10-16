import AppKit
import ApplicationServices
import CryptoKit
import Darwin

extension NativeComputerControl {
    static func selection(_ element: AXUIElement) -> CFRange? {
        guard let raw = value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(raw as! AXValue, .cfRange, &range) ? range : nil
    }
    private func validateReceiver(_ observation: Observation, requireField: Bool) throws {
        guard let expected = observation.axWindow else { throw ControlFailure("receiver_unproven", "Background event delivery requires an exact AX window receiver.") }
        let app = AXUIElementCreateApplication(observation.target.processID)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let focusedWindow = Self.value(app, kAXFocusedWindowAttribute), CFEqual(focusedWindow, expected) else {
            throw ControlFailure("receiver_unproven", "Target application's keyboard window differs from the snapshot window.")
        }
        if requireField {
            guard let raw = Self.value(app, kAXFocusedUIElementAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else {
                throw ControlFailure("receiver_unproven", "No focused input receiver in the target application.")
            }
            let field = raw as! AXUIElement
            guard !Self.secure(field), let window = Self.value(field, kAXWindowAttribute), CFEqual(window, expected) else {
                throw ControlFailure("receiver_unproven", "Focused input is secure or belongs to another window.")
            }
        }
    }

    /// All dispatch paths pass through this checkpoint. units includes possible
    /// effects (AX acceptance/activation), not an assertion that the app consumed them.
    func mutate(_ request: ControlRequest, lease: ControlLease) throws -> ControlReply {
        let args = request.arguments
        let known = ["act", "click", "edit", "key", "type", "paste", "scroll", "menu"]
        guard known.contains(request.command) else { throw ControlFailure("unknown_command", "Unknown control command.") }
        let mode = args["delivery"].text ?? "background"
        guard mode == "background" || mode == "foreground" else { throw ControlFailure("invalid_delivery", "delivery must be background or foreground.") }
        let foreground = mode == "foreground"
        try lease.check(foreground: foreground, mutation: true)
        guard AXIsProcessTrusted() else { throw ControlFailure("accessibility_denied", "Allow Accessibility for Companion before computer control.") }
        let observation = try current(args, lease: lease)
        let originalFront = Self.frontPID(), originalPointer = CGEvent(source: nil)?.location
        let frontElement: AXUIElement? = {
            guard let originalFront else { return nil }
            let app = AXUIElementCreateApplication(originalFront); AXUIElementSetMessagingTimeout(app, 0.5)
            guard let value = Self.value(app, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }()
        var units = 0, mechanism = "none"
        var clipboardRestoration: ControlClipboardLoan.Restoration?
        var inputReceiver: AXUIElement?
        func checkpoint() throws {
            try lease.check(foreground: foreground, mutation: true)
            guard let window = observation.axWindow else { throw ControlFailure("receiver_unproven", "No retained AX window.") }
            try ControlWindowRegistry.validate(observation.target, element: window)
            if foreground, Self.frontPID() != observation.target.processID {
                throw ControlFailure("focus_changed", "Foreground destination changed; stopped before further input.")
            }
            if !foreground {
                let frontChanged = originalFront.map { Self.frontPID() != $0 } ?? false
                let pointerChanged = originalPointer.flatMap { before in CGEvent(source: nil).map { $0.location != before } } ?? false
                var destinationChanged = false
                if let frontElement, let originalFront, Self.frontPID() == originalFront {
                    let app = AXUIElementCreateApplication(originalFront); AXUIElementSetMessagingTimeout(app, 0.5)
                    destinationChanged = Self.value(app, kAXFocusedUIElementAttribute).map { !CFEqual($0, frontElement) } ?? false
                }
                if frontChanged || pointerChanged || destinationChanged {
                    lease.pause()
                    throw ControlFailure("interaction_changed", "Foreground, pointer or input destination changed; remaining input was stopped. Observe before continuing.")
                }
            }
            try lease.check(foreground: foreground, mutation: true)
        }
        func ax(_ element: AXUIElement, action: String, requireKeyboardWindow: Bool = false) throws {
            guard foreground || action != kAXRaiseAction else {
                throw ControlFailure("foreground_not_allowed", "AXRaise requires explicit foreground delivery; no activation was dispatched.")
            }
            guard Self.actions(element).contains(action) else { throw ControlFailure("unsupported_action", "The target does not expose \(action).") }
            try checkpoint()
            if requireKeyboardWindow { try validateReceiver(observation, requireField: false) }
            try lease.check(foreground: foreground, mutation: true)
            mechanism = "accessibilityAction"; units += 1
            let error = AXUIElementPerformAction(element, action as CFString)
            guard error == .success else { throw ControlFailure("ax_action_failed", "AX dispatch returned \(error.rawValue); observe before retrying.") }
        }
        func post(_ event: CGEvent, cleanup: Bool = false) throws {
            if cleanup {
                // Never send a release to a recycled PID. The original window may have closed.
                guard let app = NSRunningApplication(processIdentifier: observation.target.processID), app.launchDate == observation.target.processLaunchedAt else { return }
            } else {
                try checkpoint()
                try validateReceiver(observation, requireField: inputReceiver != nil)
                if let inputReceiver {
                    let app = AXUIElementCreateApplication(observation.target.processID); AXUIElementSetMessagingTimeout(app, 0.5)
                    guard let now = Self.value(app, kAXFocusedUIElementAttribute), CFEqual(now, inputReceiver) else {
                        throw ControlFailure("receiver_changed", "Input receiver changed before the next event; observe before continuing.")
                    }
                }
            }
            if !cleanup { try lease.check(foreground: foreground, mutation: true) }
            if foreground { event.post(tap: .cghidEventTap) }
            else if args["route"].text == "experimental" {
                guard lease.policy.experimentalRouting, ExperimentalControlRouting.available else {
                    throw ControlFailure("experimental_unavailable", "Experimental routing is disabled or its symbols are unavailable.")
                }
                ExperimentalControlRouting.post(event, pid: observation.target.processID)
            } else { event.postToPid(observation.target.processID) }
            units += 1
        }
        func eventsReady(requireField: Bool) throws {
            guard let capture = observation.target.captureTarget,
                  capture.bounds == observation.target.bounds, NativeWindowCapture.validate(capture) else {
                throw ControlFailure("event_mapping_unavailable", "Raw input requires an exact current native window-ID and matching AX/Quartz geometry; semantic AX actions remain available.")
            }
            guard CGPreflightPostEventAccess() else { throw ControlFailure("event_permission", "Event Synthesizing permission is unavailable for Companion.") }
            if args["route"].text == "experimental", (!lease.policy.experimentalRouting || !ExperimentalControlRouting.available) {
                throw ControlFailure("experimental_unavailable", "Experimental route is disabled or unavailable.")
            }
            if !foreground { try validateReceiver(observation, requireField: requireField) }
            if requireField {
                let app = AXUIElementCreateApplication(observation.target.processID); AXUIElementSetMessagingTimeout(app, 0.5)
                if let raw = Self.value(app, kAXFocusedUIElementAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
                    let field = raw as! AXUIElement
                    guard !Self.secure(field) else { throw ControlFailure("secure_field", "Secure fields are not supported by this input interface.") }
                    inputReceiver = field
                } else if !foreground { throw ControlFailure("receiver_unproven", "No stable background input receiver.") }
            }
            mechanism = foreground ? "globalEvents" : args["route"].text == "experimental" ? "experimentalPIDEvents" : "publicPIDEvents"
        }
        func key(_ code: CGKeyCode, flags: CGEventFlags = [], unicode: [UniChar]? = nil) throws {
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { throw ControlFailure("event_creation", "Could not construct keyboard events.") }
            down.flags = flags; up.flags = flags
            if let unicode {
                unicode.withUnsafeBufferPointer { buffer in
                    down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                    up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                }
            }
            try ControlInputSequence.emit(press: { try post(down) }, release: { try? post(up, cleanup: true) }) {
                usleep(2_000)
            }
        }
        var reply: ControlReply
        do {
            if foreground {
                // Foreground activation is itself an external effect and is reported if later input fails.
                try lease.check(foreground: true, mutation: true)
                let pid = observation.target.processID
                let activated = Self.main { NSRunningApplication(processIdentifier: pid)?.activate(options: []) ?? false }
                units += 1; mechanism = "activation"
                guard activated else { throw ControlFailure("activation_failed", "Could not activate the target application.") }
                let until = ProcessInfo.processInfo.systemUptime + 2
                while Self.frontPID() != pid, ProcessInfo.processInfo.systemUptime < until {
                    try lease.check(foreground: true, mutation: true); usleep(10_000)
                }
                try checkpoint()
                guard let window = observation.axWindow else { throw ControlFailure("receiver_unproven", "Foreground delivery also requires an exact selected AX window.") }
                try ax(window, action: kAXRaiseAction)
                if Self.settable(window, kAXMainAttribute) {
                    try checkpoint(); units += 1
                    _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                }
                try validateReceiver(observation, requireField: false)
            }
            switch request.command {
            case "act":
                guard let ref = args["ref"].text, let action = args["action"].text else { throw ControlFailure("arguments", "act requires ref and action.") }
                try ax(element(ref, in: observation), action: action)
            case "edit":
                guard let ref = args["ref"].text, let text = args["text"].text, text.utf8.count <= 65_536,
                      let kind = args["mode"].text, let record = observation.elements[ref] else { throw ControlFailure("arguments", "edit requires ref, text (at most 64 KiB), and mode.") }
                let field = try element(ref, in: observation)
                guard let captured = record.observedValue,
                      let before = Self.fieldText(field) else {
                    throw ControlFailure("text_unavailable", "A complete readable field value is required before direct editing.")
                }
                guard before == captured else { throw ControlFailure("text_changed", "Field content changed since observation.") }
                let expected: String, attribute: String
                if kind == "replaceValue" { expected = text; attribute = kAXValueAttribute }
                else if kind == "replaceSelection" || kind == "insertAtCaret" {
                    guard let range = Self.selection(field), let captured = record.selection,
                          range.location == captured.location, range.length == captured.length,
                          range.location >= 0, range.length >= 0, range.location <= (before as NSString).length,
                          range.length <= (before as NSString).length - range.location,
                          kind != "insertAtCaret" || range.length == 0 else { throw ControlFailure("selection_changed", "Selection is missing, changed, or nonempty for insertAtCaret.") }
                    expected = (before as NSString).replacingCharacters(in: NSRange(location: range.location, length: range.length), with: text)
                    attribute = kAXSelectedTextAttribute
                } else { throw ControlFailure("arguments", "mode must be replaceValue, replaceSelection or insertAtCaret.") }
                guard Self.settable(field, attribute) else { throw ControlFailure("unsupported_edit", "The field does not support this direct edit; no key/paste fallback was performed.") }
                try checkpoint(); mechanism = "accessibilityValue"; units += 1
                let error = AXUIElementSetAttributeValue(field, attribute as CFString, text as CFString)
                guard error == .success else { throw ControlFailure("edit_unconfirmed", "AX edit returned \(error.rawValue); inspect content before retrying.") }
                let readBack = Self.fieldText(field)
                let confirmed = readBack == expected
                reply = .init(outcome: confirmed ? .verified : .dispatched, code: confirmed ? "text_verified" : "text_unverified",
                              message: confirmed ? "Exact field value read back after edit." : "Edit accepted but expected value was not observed.", mechanism: mechanism, dispatchedUnits: units,
                              data: .object(["ref": .string(ref), "valueReadBack": .bool(confirmed),
                                  "valueSHA256": readBack.map { .string(SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined()) } ?? .null,
                                  "observedAt": .string(Date().ISO8601Format())]))
                return finish(reply, observation: observation, foreground: foreground, originalFront: originalFront, originalPointer: originalPointer, frontElement: frontElement, lease: lease)
            case "click":
                let button = args["button"].text ?? "left", count = args["count"].int ?? 1
                guard ["left", "right", "middle"].contains(button), (1...3).contains(count) else { throw ControlFailure("arguments", "Unsupported button or click count.") }
                let route = args["route"].text ?? "auto"
                guard ["auto", "ax", "events", "experimental"].contains(route) else { throw ControlFailure("arguments", "route must be auto, ax, events or experimental.") }
                var point: CGPoint
                var semantic: AXUIElement?
                if let ref = args["ref"].text {
                    let field = try element(ref, in: observation)
                    guard let bounds = Self.frame(field) else { throw ControlFailure("no_bounds", "Element has no usable geometry.") }
                    point = CGPoint(x: bounds.midX, y: bounds.midY); semantic = field
                } else {
                    guard lease.policy.visualGroundingEnabled else { throw ControlFailure("grounding_not_validated", "Model-directed coordinates are disabled until the signed-app visual targeting acceptance is recorded.") }
                    guard let x = args["x"].double, let y = args["y"].double, let geometry = observation.geometry else { throw ControlFailure("arguments", "Coordinate clicks require screenshot-backed snapshotID, x and y in delivered image pixels.") }
                    point = try geometry.screenPoint(x: x, y: y)
                    if route == "auto" || route == "ax" {
                        let app = AXUIElementCreateApplication(observation.target.processID); AXUIElementSetMessagingTimeout(app, 0.5)
                        var hit: AXUIElement?
                        if AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
                           let hit, let expected = observation.axWindow, let owner = Self.value(hit, kAXWindowAttribute), CFEqual(owner, expected) {
                            semantic = hit
                        }
                    }
                }
                let action = button == "right" ? kAXShowMenuAction : kAXPressAction
                // Text caret placement and double clicks are not equivalent to AX focus/press.
                if (route == "auto" || route == "ax"), count == 1, button != "middle", let semantic,
                   Self.actions(semantic).contains(action), ControlClickSemantics.supportsEquivalentPress(role: Self.text(semantic, kAXRoleAttribute)) {
                    try ax(semantic, action: action)
                } else {
                    guard route != "ax" else { throw ControlFailure("unsupported_action", "No equivalent AX click is exposed at this target.") }
                    try eventsReady(requireField: false)
                    guard observation.target.bounds.contains(point) else { throw ControlFailure("out_of_bounds", "Click is outside the pinned window.") }
                    let cgButton: CGMouseButton = button == "right" ? .right : button == "middle" ? .center : .left
                    let downType: CGEventType = button == "right" ? .rightMouseDown : button == "middle" ? .otherMouseDown : .leftMouseDown
                    let upType: CGEventType = button == "right" ? .rightMouseUp : button == "middle" ? .otherMouseUp : .leftMouseUp
                    for index in 1...count {
                        guard let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: point, mouseButton: cgButton),
                              let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: point, mouseButton: cgButton) else { throw ControlFailure("event_creation", "Could not construct mouse events.") }
                        for event in [down, up] {
                            event.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(observation.target.windowID ?? 0))
                            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(observation.target.windowID ?? 0))
                        }
                        try ControlInputSequence.emit(press: { try post(down) }, release: { try? post(up, cleanup: true) }) {
                            usleep(2_000)
                        }
                    }
                }
            case "key":
                let chord = try ControlKeyChord.parse(args["key"].text ?? "")
                try eventsReady(requireField: true)
                try key(chord.code, flags: chord.flags)
            case "type":
                guard let text = args["text"].text, text.utf8.count <= 16_384 else { throw ControlFailure("arguments", "type requires text of at most 16 KiB.") }
                try eventsReady(requireField: true)
                for character in text {
                    if !foreground { try validateReceiver(observation, requireField: true) }
                    try key(0, unicode: Array(String(character).utf16))
                }
            case "paste":
                guard let text = args["text"].text, text.utf8.count <= 65_536 else { throw ControlFailure("arguments", "paste requires plain text fallback of at most 64 KiB.") }
                let html = args["html"].text
                guard (html?.utf8.count ?? 0) <= 262_144 else { throw ControlFailure("arguments", "HTML exceeds 256 KiB.") }
                try eventsReady(requireField: true); try checkpoint()
                let loan = try Self.main { Result { try ControlClipboardLoan.begin(text: text, html: html) } }.get()
                units += 1 // Clipboard borrowing is an external effect even if no key follows.
                mechanism += html == nil ? "+plainClipboard" : "+htmlClipboard"
                defer { clipboardRestoration = Self.main { loan.restore() } }
                try key(9, flags: .maskCommand)
                // Keep clipboard data alive until the exact receiver has had a chance to consume it.
                let until = ProcessInfo.processInfo.systemUptime + 0.25
                while ProcessInfo.processInfo.systemUptime < until { usleep(5_000) }
            case "scroll":
                let dx = args["dx"].int ?? 0
                guard let dy = args["dy"].int,
                      abs(Double(dx)) <= 10_000, abs(Double(dy)) <= 10_000 else { throw ControlFailure("arguments", "scroll requires dy, optional dx, each within ±10000 pixels.") }
                if let ref = args["ref"].text, args["route"].text != "events", args["route"].text != "experimental", dx == 0 {
                    let el = try element(ref, in: observation), action = dy < 0 ? "AXScrollUpByPage" : "AXScrollDownByPage"
                    // Semantic page scrolling is only requested explicitly; it is not pixel scrolling.
                    guard args["unit"].text == "page", abs(dy) == 1 else { throw ControlFailure("arguments", "AX scrolling accepts unit=page and dy=±1; use events for pixel scrolling.") }
                    try ax(el, action: action)
                } else {
                    try eventsReady(requireField: false)
                    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(-dy), wheel2: Int32(-dx), wheel3: 0) else { throw ControlFailure("event_creation", "Could not construct scroll event.") }
                    event.location = CGPoint(x: observation.target.bounds.midX, y: observation.target.bounds.midY)
                    event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(observation.target.windowID ?? 0))
                    try post(event)
                }
            case "menu":
                let labels = args["path"].values.compactMap(\.text)
                guard !labels.isEmpty, labels.count <= 8 else { throw ControlFailure("arguments", "menu requires an exact path of 1–8 labels.") }
                try validateReceiver(observation, requireField: false)
                let app = AXUIElementCreateApplication(observation.target.processID); AXUIElementSetMessagingTimeout(app, 0.5)
                guard let raw = Self.value(app, kAXMenuBarAttribute) else { throw ControlFailure("menu_unavailable", "No application menu bar.") }
                var parent = raw as! AXUIElement
                for label in labels {
                    let children = Self.value(parent, kAXChildrenAttribute) as? [AXUIElement] ?? []
                    let candidates = children + children.flatMap { Self.value($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
                    let matches = candidates.filter { Self.label($0) == label }
                    guard matches.count == 1, let hit = matches.first else { throw ControlFailure("menu_ambiguous", "Exact menu item is missing or ambiguous: \(label)") }
                    parent = hit
                }
                try ax(parent, action: kAXPressAction, requireKeyboardWindow: true)
            default: break
            }
            reply = .init(outcome: .dispatched, code: "dispatched_unverified", message: "Input dispatched. Observe the same target and verify the intended result before another mutation.", mechanism: mechanism, dispatchedUnits: units)
        } catch {
            let failure = error as? ControlFailure ?? ControlFailure("native_failed", "Native operation failed.")
            if failure.possibleDispatch { units += 1; mechanism += "+clipboardAttempt" }
            reply = .init(outcome: units > 0 ? .indeterminate : .refused, code: failure.code, message: failure.message,
                          mechanism: mechanism, dispatchedUnits: units)
        }
        if let clipboardRestoration {
            reply.data = .object(["clipboardRestoration": .string(clipboardRestoration.rawValue)])
            if clipboardRestoration == .failed {
                reply.outcome = .indeterminate; reply.code = "clipboard_restore_failed"
                reply.message += " Clipboard restoration failed; inspect it before retrying."
            }
        }
        return finish(reply, observation: observation, foreground: foreground, originalFront: originalFront, originalPointer: originalPointer, frontElement: frontElement, lease: lease)
    }
    private func finish(_ reply: ControlReply, observation: Observation, foreground: Bool, originalFront: Int32?, originalPointer: CGPoint?, frontElement: AXUIElement?, lease: ControlLease) -> ControlReply {
        var reply = reply
        let finalFront = Self.frontPID(), finalPointer = CGEvent(source: nil)?.location
        let frontChanged: Bool? = originalFront.flatMap { before in finalFront.map { $0 != before } }
        let pointerChanged: Bool? = originalPointer.flatMap { before in finalPointer.map { $0 != before } }
        var destinationChanged: Bool?
        if let frontElement, let originalFront, Self.frontPID() == originalFront {
            let app = AXUIElementCreateApplication(originalFront); AXUIElementSetMessagingTimeout(app, 0.5)
            destinationChanged = Self.value(app, kAXFocusedUIElementAttribute).map { !CFEqual($0, frontElement) }
        }
        var evidence: [String: ControlValue]
        if case .object(let existing) = reply.data { evidence = existing } else { evidence = [:] }
        evidence.merge(["target": Self.targetValue(observation.target), "foregroundChanged": frontChanged.map { .bool($0) } ?? .null,
                        "pointerChanged": pointerChanged.map { .bool($0) } ?? .null, "unrelatedDestinationChanged": destinationChanged.map { .bool($0) } ?? .null,
                        "delivery": .string(foreground ? "foreground" : "background")], uniquingKeysWith: { _, latest in latest })
        reply.data = .object(evidence)
        if !foreground && (frontChanged == true || pointerChanged == true || destinationChanged == true) {
            lease.pause()
            if reply.dispatchedUnits > 0 { reply.outcome = .indeterminate }
            reply.code = "interaction_changed"
            reply.message += " Foreground, pointer or unrelated input destination changed (possibly concurrent user input). Further mutations are paused for this run. Observation remains available."
        }
        return reply
    }
}

enum ControlInputSequence {
    /// Release a successfully emitted down even when cancellation interrupts the held prefix.
    static func emit(press: () throws -> Void, release: () -> Void, whileHeld: () throws -> Void) throws {
        try press()
        defer { release() }
        try whileHeld()
    }
}

enum ControlTextEvidence {
    /// A missing value is unknown. Only the public text character-count
    /// attribute can independently prove an empty editor; never coerce nil to "".
    static func fullValue(_ raw: CFTypeRef?, characterCount: CFTypeRef?) -> String? {
        if let text = raw as? String { return text }
        if let text = raw as? NSAttributedString { return text.string }
        if raw == nil, let count = characterCount as? NSNumber,
           CFGetTypeID(count) != CFBooleanGetTypeID(), count.doubleValue == 0 { return "" }
        return nil
    }

    /// Missing or partially retained evidence cannot authorize a destructive replacement.
    static func retain(_ value: String?, budget: inout Int) -> String? {
        guard let value, value.utf8.count <= budget else { return nil }
        budget -= value.utf8.count
        return value
    }
}

enum ControlClickSemantics {
    /// Containers, editable fields and canvas content have mouse-specific semantics.
    /// An exposed AXPress alone does not establish an equivalent pixel click.
    static func supportsEquivalentPress(role: String) -> Bool {
        ["AXButton", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuBarItem", "AXPopUpButton", "AXDisclosureTriangle", "AXLink"].contains(role)
    }
}

struct ControlKeyChord {
    let code: CGKeyCode
    let flags: CGEventFlags
    static func parse(_ input: String) throws -> Self {
        var parts = input.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.popLast() else { throw ControlFailure("invalid_key", "Use a named key or a chord such as command+shift+n.") }
        var flags: CGEventFlags = []
        for part in parts {
            switch part {
            case "command", "cmd": flags.insert(.maskCommand)
            case "option", "alt": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            case "control", "ctrl": flags.insert(.maskControl)
            default: throw ControlFailure("invalid_modifier", "Unknown key modifier.")
            }
        }
        let codes: [String: CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,
            "1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"9":25,"7":26,"8":28,"0":29,"o":31,"u":32,"i":34,"p":35,"return":36,"enter":36,"l":37,"j":38,"k":40,"n":45,"m":46,
            "tab":48,"space":49,"delete":51,"escape":53,"home":115,"end":119,"pageup":116,"pagedown":121,"left":123,"right":124,"down":125,"up":126]
        guard let code = codes[key] else { throw ControlFailure("invalid_key", "Unsupported key. Use type for Unicode text.") }
        return .init(code: code, flags: flags)
    }
}

/// This object contains bytes only. All pasteboard access stays on the main actor.
struct ControlClipboardLoan: Sendable {
    enum Restoration: String, Sendable { case restored, preservedNewer, failed }
    static let ownershipType = "dev.macvoicecompanion.control-paste-owner"
    let items: [[String: Data]]
    let writtenChangeCount: Int
    let ownershipMarker: Data
    static func shouldRestore(written: Int, current: Int) -> Bool { written == current }
    @MainActor static func begin(text: String, html: String?, access: any ControlClipboardAccess = SystemControlClipboard()) throws -> Self {
        let saved = try access.read()
        guard saved.flatMap(\.values).reduce(0, { $0 + $1.count }) <= 8_388_608 else { throw ControlFailure("clipboard_too_large", "Clipboard is too large to preserve for this paste.") }
        let marker = Data(UUID().uuidString.utf8)
        var fields = [NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8), Self.ownershipType: marker]
        if let html { fields[NSPasteboard.PasteboardType.html.rawValue] = Data(html.utf8) }
        guard access.write([fields]) else {
            let afterFailure = access.changeCount
            // A failed write may have cleared the board; do not overwrite a
            // nonempty payload copied by another process during that attempt.
            if (try? access.read().isEmpty) == true, Self.shouldRestore(written: afterFailure, current: access.changeCount) {
                _ = access.write(saved)
            }
            throw ControlFailure("clipboard_failed", "Could not write paste payload; inspect clipboard state before retrying.", possibleDispatch: true)
        }
        return .init(items: saved, writtenChangeCount: access.changeCount, ownershipMarker: marker)
    }
    @discardableResult @MainActor func restore(access: any ControlClipboardAccess = SystemControlClipboard()) -> Restoration {
        guard Self.shouldRestore(written: writtenChangeCount, current: access.changeCount) else { return .preservedNewer }
        guard access.ownershipMarker() == ownershipMarker,
              Self.shouldRestore(written: writtenChangeCount, current: access.changeCount) else { return .preservedNewer }
        return access.write(items) ? .restored : .failed
    }
}

@MainActor protocol ControlClipboardAccess {
    var changeCount: Int { get }
    func read() throws -> [[String: Data]]
    func write(_ items: [[String: Data]]) -> Bool
    func ownershipMarker() -> Data?
}
extension ControlClipboardAccess {
    func ownershipMarker() -> Data? { try? read().first?[ControlClipboardLoan.ownershipType] }
}
@MainActor struct SystemControlClipboard: ControlClipboardAccess {
    var changeCount: Int { NSPasteboard.general.changeCount }
    func ownershipMarker() -> Data? { NSPasteboard.general.data(forType: .init(ControlClipboardLoan.ownershipType)) }
    func read() throws -> [[String: Data]] {
        try (NSPasteboard.general.pasteboardItems ?? []).map { item in
            var fields: [String: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { throw ControlFailure("clipboard_unavailable", "Could not preserve every clipboard type; no paste was performed.") }
                fields[type.rawValue] = data
            }
            return fields
        }
    }
    func write(_ items: [[String: Data]]) -> Bool {
        let board = NSPasteboard.general
        let objects = items.map { fields -> NSPasteboardItem in
            let item = NSPasteboardItem(); fields.forEach { item.setData($0.value, forType: .init($0.key)) }; return item
        }
        board.clearContents()
        return objects.isEmpty || board.writeObjects(objects)
    }
}

/// Optional experiment, not a compatibility guarantee. No load-time fatalError.
enum ExperimentalControlRouting {
    private typealias Post = @convention(c) (pid_t, CGEvent) -> Void
    private static let function: Post? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symbol = dlsym(library, "SLEventPostToPid") else { return nil }
        return unsafeBitCast(symbol, to: Post.self)
    }()
    static var available: Bool { function != nil }
    static func post(_ event: CGEvent, pid: pid_t) { function?(pid, event) }
}
