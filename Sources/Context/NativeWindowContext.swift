import AppKit
import ApplicationServices

/// The only OS boundary used by semantic acquisition. No field-editing API.
protocol ContextAXAccess {
    var isTrusted: Bool { get }
    var uptime: TimeInterval { get }
    func processMatches(_ source: WindowContextSource) -> Bool
    func application(_ processID: Int32) -> AXUIElement
    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError)
    func settable(_ node: AXUIElement, _ name: String) -> Bool?
    func requestManualAccessibility(_ app: AXUIElement) -> AXError
    func invocationWindowStatus(_ target: SceneTarget) -> String
    func waitForAccessibility()
}

struct NativeContextAXAccess: ContextAXAccess {
    var isTrusted: Bool { AXIsProcessTrusted() }
    var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func processMatches(_ source: WindowContextSource) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: source.processID), !app.isTerminated,
              app.bundleIdentifier == source.bundleID, let date = NativeProcessIdentity.startDate(app) else { return false }
        return WindowContextPacket.timestamp(date) == source.processLaunchedAt
    }
    func application(_ processID: Int32) -> AXUIElement { AXUIElementCreateApplication(processID) }
    func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        AXUIElementSetMessagingTimeout(node, 0.2)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(node, name as CFString, &value)
        return (value, error)
    }
    func settable(_ node: AXUIElement, _ name: String) -> Bool? {
        var value = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(node, name as CFString, &value) == .success ? value.boolValue : nil
    }
    func requestManualAccessibility(_ app: AXUIElement) -> AXError {
        // Electron documents this opt-in. It exposes AX; it grants no TCC access
        // and performs no edit, activation, or screen-reader-mode change.
        AXUIElementSetMessagingTimeout(app, 0.2)
        return AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
    func invocationWindowStatus(_ target: SceneTarget) -> String {
        guard CGPreflightScreenCaptureAccess(),
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let current = NativeWindowCapture.selectWindow(processID: target.processID, rows: rows) else { return "unavailable" }
        return NativeWindowCapture.matches(target, row: current) ? "unchanged" : "changed"
    }
    func waitForAccessibility() { Thread.sleep(forTimeInterval: 0.05) }
}

/// Captures evidence without activation, editing or permission prompts. The only AX handle
/// that outlives a capture is the focused editable composer, kept as a `ComposerTarget`.
struct NativeWindowContext: WindowContextCapturing {
    private static let lane = DispatchQueue(label: "oko.invocation-context.ax", qos: .userInitiated)
    var screenshots: any WindowScreenshotCapturing = NativeWindowCapture()
    var displayCapture: (any DisplayCapturing)? = nil

    func capture(_ source: WindowContextSource?, invokedAt: Date) async throws -> WindowContextCapture {
        let started = ProcessInfo.processInfo.systemUptime, cancellation = ContextCancellation()
        // The immutable Quartz target is chosen at the gesture, independently of AX.
        async let imageOutcome = captureVisual(source: source, invokedAt: invokedAt)
        var result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WindowContextCapture, Error>) in
                Self.lane.async {
                    do { continuation.resume(returning: try ContextAXCaptureReader().read(source, invokedAt: invokedAt, cancellation: cancellation)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { cancellation.cancel() }
        let outcome = await imageOutcome
        try Task.checkCancellation()
        result.image = outcome.image
        result.packet.screenshotStatus = outcome.status
        if let pixels = outcome.image {
            result.packet.screenshotStatus = "captured"
            result.packet.screenshotScope = outcome.displaySignature == nil ? "window" : "display"
            result.packet.screenshotWindowID = source?.screenshotTarget?.windowID
            result.packet.imageWidth = pixels.width; result.packet.imageHeight = pixels.height
            result.packet.imageCapturedAt = WindowContextPacket.timestamp(pixels.capturedAt)
            if let signature = outcome.displaySignature {
                let snapshot = DisplaySnapshot(
                    invokedAt: invokedAt,
                    capturedAt: pixels.capturedAt,
                    signature: signature,
                    encodedWidth: min(HarnessScreenshot.screenMaxPixelSize, pixels.width),
                    encodedHeight: min(HarnessScreenshot.screenMaxPixelSize, pixels.height),
                    imagePath: ""
                )
                result.packet.displaySignature = signature
                result.packet.displaySnapshotID = snapshot.shortID
                result.displaySnapshot = snapshot
            }
        }
        result.packet.durationMS = max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
        return result
    }

    private func captureVisual(source: WindowContextSource?, invokedAt: Date) async -> (image: SceneImage?, status: String, displaySignature: DisplaySignature?) {
        if let displayCapture {
            do {
                let captured = try await displayCapture.captureDisplay(for: source, invokedAt: invokedAt)
                return (captured.image, "captured", captured.signature)
            } catch {
                return (nil, (error as? SceneCaptureFailure)?.rawValue ?? "captureFailed", nil)
            }
        }
        guard let target = source?.screenshotTarget else {
            return (nil, CGPreflightScreenCaptureAccess() ? "targetUnavailable" : "permissionDenied", nil)
        }
        do { return (try await screenshots.capture(target), "captured", nil) }
        catch { return (nil, (error as? SceneCaptureFailure)?.rawValue ?? "captureFailed", nil) }
    }
}

/// Native handles stay on the acquisition lane. Tests exercise this same reader through AX access.
struct ContextAXCaptureReader {
    var access: any ContextAXAccess = NativeContextAXAccess()
    func read(_ source: WindowContextSource?, invokedAt: Date, cancellation: ContextCancellation) throws -> WindowContextCapture {
        var packet = WindowContextPacket(source: source, invokedAt: invokedAt)
        packet.axStartedAt = WindowContextPacket.timestamp(Date())
        var nodes: [ContextAXNode] = []
        var composer: ComposerTarget?, composerSkip: String?
        func finish() -> WindowContextCapture {
            packet.axEndedAt = WindowContextPacket.timestamp(Date()); packet.nodeCount = nodes.count
            let excerpt = ContextTextFormatting.excerpt(nodes)
            packet.compactAX = excerpt.0
            if excerpt.1 { packet.warnings.append("Inline AX excerpt is truncated; saved nodes are also bounded.") }
            return .init(packet: packet, nodes: nodes, composer: composer,
                         composerSkip: composer == nil ? composerSkip ?? packet.axStatus : nil)
        }
        try cancellation.check()
        guard let source else { packet.axStatus = "sourceUnavailable"; return finish() }
        guard access.processMatches(source) else { packet.axStatus = "sourceChanged"; return finish() }
        guard access.isTrusted else {
            packet.axStatus = "permissionDenied"; packet.focusQueryStatus = "permissionDenied"
            packet.warnings.append("\(AppBrand.displayName) needs \(PrivacySettings.current.controlPage) in System Settings to read focused-field context. Open that page explicitly.")
            return finish()
        }
        let deadline = access.uptime + 2
        let app = access.application(source.processID)
        // Chromium enables portions of AX lazily. Request only its documented
        // accessibility opt-in; never use the legacy screen-reader-mode fallback.
        _ = attribute(app, kAXRoleAttribute)
        let manual = attribute(app, "AXManualAccessibility")
        let manualEnabled: Bool
        if manual.value as? Bool == true {
            packet.accessibilityStatus = "alreadyEnabled"; manualEnabled = true
        } else {
            try cancellation.check()
            let request = access.requestManualAccessibility(app)
            packet.accessibilityStatus = request == .success ? "requested" : status(request)
            manualEnabled = request == .success
        }
        let windowRead = attribute(app, kAXFocusedWindowAttribute)
        packet.windowQueryStatus = windowRead.error == .success && element(windowRead.value) == nil ? "invalidType" : status(windowRead.error)
        guard let window = element(windowRead.value) else {
            packet.axStatus = "focusedWindowUnavailable"; packet.focusQueryStatus = "notQueried:windowUnavailable"; return finish()
        }
        // Tying the accessibility window to the screenshot decides only what the model is
        // shown. The composer is the focused editable field of the invoked app either way.
        func declineField() -> WindowContextCapture {
            (composer, composerSkip) = composerOnly(app: app, window: window, source: source)
            return finish()
        }
        let title = text(window, kAXTitleAttribute), document = text(window, kAXDocumentAttribute), bounds = frame(window)
        packet.windowTitle = title.map { String($0.prefix(2000)) }; packet.document = document.map { String($0.prefix(2000)) }
        packet.windowBounds = bounds.map { [$0.minX, $0.minY, $0.width, $0.height] }
        // Detect a real invocation-target switch using the same Quartz catalogue
        // used at the gesture. AX/Quartz titles are not interchangeable identities.
        if let target = source.screenshotTarget {
            packet.invocationWindowStatus = access.invocationWindowStatus(target)
            if packet.invocationWindowStatus == "changed" {
                packet.axStatus = "windowChanged"; packet.focusQueryStatus = "notQueried:invocationWindowChanged"
                packet.warnings.append("The invocation's Quartz window is no longer current; no substitute field captured.")
                return declineField()
            }
        }
        let association = ContextTextFormatting.matchesInvocationWindow(source.screenshotTarget, title: title, bounds: bounds)
        if association == false {
            packet.axStatus = "windowAssociationUnavailable"; packet.focusQueryStatus = "notQueried:boundsMismatch"
            packet.screenshotWindowAssociation = "boundsDiffer"
            packet.warnings.append("AX and invocation screenshot bounds differ; their window association is unverified. Both observations are retained locally.")
            return declineField()
        }
        if association == true { packet.screenshotWindowAssociation = "titleAndBoundsMatch" }
        else if let target = source.screenshotTarget, bounds == target.bounds {
            packet.screenshotWindowAssociation = "boundsMatchTitleDiffers"
            packet.warnings.append("AX and screenshot title forms differ. Matching bounds are an association hint, not exact window identity.")
        }
        if let target = source.screenshotTarget, bounds == target.bounds,
           let windows = attribute(app, kAXWindowsAttribute).value as? [AXUIElement] {
            var matching: [AXUIElement] = [window]
            guard windows.count <= 64 else {
                packet.axStatus = "windowAssociationUnavailable"; packet.focusQueryStatus = "notQueried:windowInventoryLimit"
                packet.screenshotWindowAssociation = "unverified"
                packet.warnings.append("AX window inventory exceeds the bounded association check; no field chosen.")
                return declineField()
            }
            for candidate in windows {
                try cancellation.check()
                guard access.uptime < deadline else {
                    packet.axStatus = "windowAssociationUnavailable"; packet.focusQueryStatus = "notQueried:windowInventoryDeadline"
                    packet.screenshotWindowAssociation = "unverified"
                    packet.warnings.append("AX window association check exceeded its cooperative budget; no field chosen.")
                    return declineField()
                }
                if frame(candidate) == target.bounds && !matching.contains(where: { CFEqual($0, candidate) }) { matching.append(candidate) }
            }
            if matching.count > 1 {
                packet.axStatus = "windowAssociationUnavailable"; packet.focusQueryStatus = "notQueried:ambiguousWindow"
                packet.screenshotWindowAssociation = "ambiguousBounds"
                packet.warnings.append("Multiple AX windows share the invocation bounds; no field was chosen using geometry alone.")
                return declineField()
            }
        }
        var focusRead = focusedElement(app, window: window)
        packet.focusQueryAttempts = 1
        packet.focusQueryStatus = focusRead.status; packet.focusQuerySource = focusRead.source
        // A successful accessibility opt-in materializes asynchronously. Wait only
        // for unavailable focus, within a separate one-second share of the AX budget.
        let focusDeadline = min(deadline, access.uptime + 1)
        while manualEnabled && focusRead.element == nil && focusRead.retryable && access.uptime < focusDeadline {
            try cancellation.check()
            guard access.processMatches(source) else { packet.axStatus = "sourceChanged"; return finish() }
            access.waitForAccessibility()
            try cancellation.check()
            focusRead = focusedElement(app, window: window)
            packet.focusQueryAttempts = (packet.focusQueryAttempts ?? 0) + 1
            packet.focusQueryStatus = focusRead.status; packet.focusQuerySource = focusRead.source
        }
        try cancellation.check()
        packet.focusQueryStatus = focusRead.status; packet.focusQuerySource = focusRead.source
        let focus = focusRead.element
        var focusBelongs = false
        if let focus {
            let membership = membership(focus, window: window)
            packet.windowMembershipStatus = membership.status; focusBelongs = membership.belongs
            if focusBelongs { packet.focusedField = field(focus, window: window) }
        } else { packet.windowMembershipStatus = "focusUnavailable" }
        let originalField = packet.focusedField
        let searchOutsideSelection = focusBelongs && packet.focusedField?.protectedContent != true &&
            !(packet.focusedField.map { isEditableTextField($0) && $0.selection.status == "selected" } ?? false)
        var pending: [(AXUIElement, Int, String?)] = [(window, 0, nil)], visited: [AXUIElement] = []
        // Selection may belong to a read-only webpage/PDF node instead of the
        // keyboard-focused text editor. Search only a bounded number of nodes;
        // never infer a selection from a screenshot or clipboard contents.
        var externalCandidates: [(node: AXUIElement, text: String, role: String)] = []
        var selectionReads = 0
        var bytes = 0
        while !pending.isEmpty {
            try cancellation.check()
            guard nodes.count < 500, bytes < 128_000, access.uptime < deadline else { packet.truncated = true; break }
            let (node, depth, parent) = pending.removeFirst()
            if visited.contains(where: { CFEqual($0, node) }) { packet.truncated = true; continue }
            visited.append(node)
            let protected = isProtected(node) || (parent.flatMap { id in nodes.first { $0.snapshotLocalID == id } }?.text.status == "protected")
            let raw = protected ? nil : text(node, kAXValueAttribute)
            let id = String(nodes.count)
            let signature = signature(node, protected: protected)
            if searchOutsideSelection, !protected, selectionReads < 48, access.uptime < deadline,
               ["AXWebArea", "AXStaticText", "AXText", "AXDocument", "AXPDFDocument", "AXTextArea", "AXTextField"].contains(signature.role),
               !(focus.map { CFEqual($0, node) } ?? false) {
                selectionReads += 1
                if let selected = text(node, kAXSelectedTextAttribute), !selected.isEmpty {
                    // A range, if available, must agree with the selected text.
                    let range = selection(node)
                    if range == nil || ContextTextFormatting.selection(
                        value: text(node, kAXValueAttribute), selected: selected, range: range, protected: false
                    ).status == "selected" {
                        externalCandidates.append((node, selected, signature.role))
                    }
                }
            }
            let value = ContextText(status: protected ? "protected" : raw == nil ? "unavailable" : "available",
                                    text: raw.map { String($0.prefix(2000)) }, startUTF16: raw == nil ? nil : 0,
                                    truncated: (raw?.count ?? 0) > 2000)
            nodes.append(.init(snapshotLocalID: id, parentLocalID: parent, depth: depth, signature: signature, text: value))
            bytes += (value.text?.utf8.count ?? 0) + (signature.label?.utf8.count ?? 0)
            if let focus, CFEqual(node, focus) { packet.focusedField?.snapshotLocalID = id }
            let childrenRead = attribute(node, kAXChildrenAttribute)
            let children = childrenRead.value as? [AXUIElement] ?? []
            if ![AXError.success, .attributeUnsupported, .noValue].contains(childrenRead.error) { packet.truncated = true }
            if depth < 16 {
                let available = max(0, 500 - nodes.count - pending.count)
                if children.count > available { packet.truncated = true }
                pending += children.prefix(available).map { ($0, depth + 1, id) }
            } else if !children.isEmpty { packet.truncated = true }
        }
        try cancellation.check()
        let finalFocus = focusedElement(app, window: window).element
        let sameFocus = (focus == nil && finalFocus == nil) || (focus != nil && finalFocus != nil && CFEqual(focus!, finalFocus!))
        guard access.processMatches(source), let finalWindow = element(attribute(app, kAXFocusedWindowAttribute).value),
              source.screenshotTarget.map({ access.invocationWindowStatus($0) != "changed" }) ?? true,
              CFEqual(window, finalWindow), text(window, kAXTitleAttribute) == title,
              text(window, kAXDocumentAttribute) == document, sameFocus else {
            packet.axStatus = "sourceChanged"; packet.focusedField = nil; nodes = []
            packet.screenshotWindowAssociation = "unverified"
            packet.warnings.append("Window or focus changed during acquisition; no stale field substituted."); return finish()
        }
        if let focus, focusBelongs {
            var current = field(focus, window: window)
            let localID = packet.focusedField?.snapshotLocalID
            guard current == originalField else {
                packet.axStatus = "fieldChanged"; packet.focusedField = nil; nodes = []
                packet.warnings.append("Focused-field evidence changed during acquisition."); return finish()
            }
            current.snapshotLocalID = localID; packet.focusedField = current
        }
        if let field = packet.focusedField, !field.protectedContent,
           !isEditableTextField(field), let focus,
           ["selected", "unavailable"].contains(field.selection.status),
           let selected = text(focus, kAXSelectedTextAttribute), !selected.isEmpty,
           text(focus, kAXSelectedTextAttribute) == selected {
            // Some read-only web/PDF views expose AXSelectedText but no range.
            // Inconsistent or invalid ranges still refuse rather than falling back.
            packet.outsideSelection = .init(text: String(selected.prefix(6000)), role: field.signature.role,
                                            partial: selected.count > 6000)
            packet.focusedField = nil
        } else if let focus, focusBelongs, packet.focusedField?.protectedContent != true,
                  packet.focusedField?.selection.status != "selected", externalCandidates.count == 1 {
            let candidate = externalCandidates[0]
            // Re-read on the original AX node after the entire traversal. If
            // selection changed, fail closed rather than sending stale text.
            if text(candidate.node, kAXSelectedTextAttribute) == candidate.text,
               membership(candidate.node, window: window).belongs,
               (isDescendant(candidate.node, of: focus) || isDescendant(focus, of: candidate.node)) {
                packet.outsideSelection = .init(text: String(candidate.text.prefix(6000)),
                                                role: candidate.role, partial: candidate.text.count > 6000)
                packet.focusedField = nil
            }
        }
        if let field = packet.focusedField, !isEditableTextField(field) { packet.focusedField = nil }
        if externalCandidates.count > 1 {
            packet.warnings.append("Multiple selection owners exposed by Accessibility; selection omitted.")
        }
        packet.axStatus = packet.truncated || (packet.focusedField == nil && packet.outsideSelection == nil) ? "partial" : "captured"
        if focus == nil { packet.warnings.append("Focused element unavailable (\(packet.focusQueryStatus)); selected text was not captured.") }
        else if !focusBelongs { packet.warnings.append("Focused element's AX window membership is unverified (\(packet.windowMembershipStatus)); selected text was not captured.") }
        if let field = packet.focusedField, !field.protectedContent, field.text.text == nil && field.selection.status == "unavailable" {
            packet.axStatus = "partial"
            packet.warnings.append("The focused element exposes neither readable field text nor a selection; editor compatibility is unknown.")
        }
        if packet.truncated { packet.warnings.append("AX traversal is partial; omitted content is unknown.") }
        // The focused editable field is the insertion target. Its full text and selection
        // stay in memory, for the unchanged check made at insertion.
        if let focus, focusBelongs, let field = packet.focusedField, !field.protectedContent {
            composer = composerTarget(focus, field, window: window, source: source)
        } else {
            composerSkip = focus == nil ? "noFocus" : !focusBelongs ? "focusOutsideWindow"
                : packet.focusedField == nil ? "notEditable:\(originalField?.signature.role ?? "unknown")" : "protected"
        }
        return finish()
    }
    private func focusedElement(_ app: AXUIElement, window: AXUIElement) -> (element: AXUIElement?, status: String, source: String, retryable: Bool) {
        let direct = attribute(app, kAXFocusedUIElementAttribute)
        if let focus = element(direct.value) { return (focus, status(direct.error), "application", false) }
        let local = attribute(window, kAXFocusedUIElementAttribute)
        if let focus = element(local.value) { return (focus, status(local.error), "window", false) }
        let directStatus = direct.error == .success ? "invalidType" : status(direct.error)
        let localStatus = local.error == .success ? "invalidType" : status(local.error)
        return (nil, "application:\(directStatus);window:\(localStatus)", "applicationAndWindow",
                [.noValue, .attributeUnsupported].contains(direct.error))
    }
    private func composerTarget(_ focus: AXUIElement, _ field: ContextFocusedField, window: AXUIElement,
                                source: WindowContextSource) -> ComposerTarget {
        .init(element: focus, source: source, signature: field.signature, value: text(focus, kAXValueAttribute),
              selection: selection(focus), capturedAt: Date(), web: insideWebArea(focus, window: window))
    }
    /// Reads only the focused field, for a capture that shows the model no field.
    private func composerOnly(app: AXUIElement, window: AXUIElement, source: WindowContextSource) -> (ComposerTarget?, String?) {
        guard let focus = focusedElement(app, window: window).element else { return (nil, "noFocus") }
        guard membership(focus, window: window).belongs else { return (nil, "focusOutsideWindow") }
        let candidate = field(focus, window: window)
        if candidate.protectedContent { return (nil, "protected") }
        guard isEditableTextField(candidate) else { return (nil, "notEditable:\(candidate.signature.role)") }
        return (composerTarget(focus, candidate, window: window, source: source), nil)
    }
    private func insideWebArea(_ node: AXUIElement, window: AXUIElement) -> Bool {
        var current = element(attribute(node, kAXParentAttribute).value)
        for _ in 0..<32 {
            guard let parent = current, !CFEqual(parent, window) else { return false }
            if text(parent, kAXRoleAttribute) == "AXWebArea" { return true }
            current = element(attribute(parent, kAXParentAttribute).value)
        }
        return false
    }
    private func field(_ node: AXUIElement, window: AXUIElement) -> ContextFocusedField {
        var ancestors: [ContextElementSignature] = [], parent = element(attribute(node, kAXParentAttribute).value)
        var protected = isProtected(node), visited: [AXUIElement] = [node]
        for _ in 0..<32 {
            guard let current = parent, !visited.contains(where: { CFEqual($0, current) }) else { break }
            visited.append(current); protected = protected || isProtected(current)
            if ancestors.count < 3 { ancestors.append(signature(current, protected: protected)) }
            if CFEqual(current, window) { break }
            parent = element(attribute(current, kAXParentAttribute).value)
        }
        if protected {
            ancestors = ancestors.map { .init(role: $0.role, subrole: $0.subrole, label: "Protected field") }
        }
        let valueRead = protected ? (value: nil as CFTypeRef?, error: AXError.noValue) : attribute(node, kAXValueAttribute)
        let value = valueRead.value as? String
        let range = protected ? nil : selection(node)
        let selected = protected ? nil : text(node, kAXSelectedTextAttribute)
        var surrounding = ContextTextFormatting.surrounding(value, range: range, protected: protected)
        if value == nil && !protected { surrounding.status = valueRead.error == .success ? "nonTextValue" : status(valueRead.error) }
        var capturedSelection = ContextTextFormatting.selection(value: value, selected: selected, range: range, protected: protected)
        // Some editors publish AXSelectedText but no selected range. We can
        // infer the range only if a complete AXValue contains one exact match;
        // repeated text remains ambiguous rather than choosing the first hit.
        if !protected, range == nil, capturedSelection.status == "unavailable",
           let value, let selected, !selected.isEmpty,
           let match = value.range(of: selected),
           value.range(of: selected, range: match.upperBound..<value.endIndex) == nil {
            capturedSelection = ContextTextFormatting.selection(
                value: value, selected: selected, range: NSRange(match, in: value), protected: false)
        }
        return .init(signature: signature(node, protected: protected), ancestors: ancestors, protectedContent: protected,
                     text: surrounding, selection: capturedSelection,
                     valueSettable: protected ? nil : settable(node, kAXValueAttribute),
                     selectionTextSettable: protected ? nil : settable(node, kAXSelectedTextAttribute))
    }

    private func isEditableTextField(_ field: ContextFocusedField) -> Bool {
        guard !field.protectedContent else { return true }
        let role = field.signature.role
        if ["AXWebArea", "AXStaticText", "AXText", "AXDocument", "AXPDFDocument", "AXGroup", "AXWindow"].contains(role) {
            return false
        }
        guard ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXTextView"].contains(role) else {
            return field.valueSettable == true || field.selectionTextSettable == true
        }
        // An explicit read-only signal outweighs a role that looks editable.
        return field.valueSettable != false || field.selectionTextSettable != false
    }

    private func isDescendant(_ node: AXUIElement, of ancestor: AXUIElement) -> Bool {
        var current = node
        var visited: [AXUIElement] = []
        for _ in 0..<16 {
            if CFEqual(current, ancestor) { return true }
            if visited.contains(where: { CFEqual($0, current) }) { return false }
            visited.append(current)
            guard let parent = element(attribute(current, kAXParentAttribute).value) else { return false }
            current = parent
        }
        return false
    }
    private func membership(_ node: AXUIElement, window: AXUIElement) -> (belongs: Bool, status: String) {
        let read = attribute(node, kAXWindowAttribute)
        if let owner = element(read.value) { return (CFEqual(owner, window), CFEqual(owner, window) ? "windowAttribute" : "differentWindow") }
        var current = node, visited: [AXUIElement] = []
        for _ in 0..<32 {
            if CFEqual(current, window) { return (true, "ancestorWindow") }
            if visited.contains(where: { CFEqual($0, current) }) { break }
            visited.append(current)
            guard let parent = element(attribute(current, kAXParentAttribute).value) else { break }
            current = parent
        }
        return (false, "unverified:" + status(read.error))
    }
    private func signature(_ node: AXUIElement, protected: Bool) -> ContextElementSignature {
        Self.signature(protected: protected) { text(node, $0) }
    }
    private func isProtected(_ node: AXUIElement) -> Bool { Self.isProtected { text(node, $0) } }
    /// Shared with insertion, which must describe a field exactly as capture did.
    static func signature(protected: Bool, text: (String) -> String?) -> ContextElementSignature {
        .init(role: text(kAXRoleAttribute) ?? "AXUnknown", subrole: text(kAXSubroleAttribute),
              label: protected ? "Protected field" : [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { text($0) }.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).map { String($0.prefix(500)) },
              identifier: protected ? nil : text(kAXIdentifierAttribute).map { String($0.prefix(500)) },
              placeholder: protected ? nil : text(kAXPlaceholderValueAttribute).map { String($0.prefix(500)) })
    }
    static func isProtected(text: (String) -> String?) -> Bool {
        [text(kAXRoleAttribute), text(kAXSubroleAttribute)].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password") }
    }
    private func attribute(_ node: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        let read = access.attribute(node, name)
        return (read.error == .success ? read.value : nil, read.error)
    }
    private func text(_ node: AXUIElement, _ name: String) -> String? { attribute(node, name).value as? String }
    private func element(_ raw: CFTypeRef?) -> AXUIElement? {
        guard let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    private func selection(_ node: AXUIElement) -> NSRange? {
        guard let raw = attribute(node, kAXSelectedTextRangeAttribute).value, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = raw as! AXValue
        var range = CFRange()
        guard AXValueGetType(value) == .cfRange, AXValueGetValue(value, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
    private func settable(_ node: AXUIElement, _ name: String) -> Bool? {
        access.settable(node, name)
    }
    private func frame(_ node: AXUIElement) -> CGRect? {
        guard let position = attribute(node, kAXPositionAttribute).value, let size = attribute(node, kAXSizeAttribute).value,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
    private func status(_ error: AXError) -> String {
        switch error {
        case .success: "available"
        case .attributeUnsupported: "unsupported"
        case .noValue: "noValue"
        case .cannotComplete: "cannotComplete"
        case .apiDisabled: "permissionDenied"
        default: "axError:\(error.rawValue)"
        }
    }
}

final class ContextCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func check() throws {
        lock.lock(); let value = cancelled; lock.unlock()
        if value { throw CancellationError() }
    }
}
