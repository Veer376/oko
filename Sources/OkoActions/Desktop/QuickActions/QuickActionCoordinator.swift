import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Snapshot of the frontmost app's focused Accessibility element for pre/post typing verification.
struct FocusedFieldState: Equatable, Sendable {
    var isEditable: Bool
    var value: String?
}

/// Abstraction over Accessibility focus/value reads so `type_text` verification is unit-testable.
@MainActor
protocol QuickActionFieldVerifying: AnyObject {
    func focusedField(pid: Int32?) -> FocusedFieldState?
}

@MainActor
final class NativeQuickActionFieldVerifier: QuickActionFieldVerifying {
    private static let editableRoles: Set<String> = [
        "AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXTextView"
    ]

    func focusedField(pid: Int32?) -> FocusedFieldState? {
        guard AXIsProcessTrusted() else { return nil }
        let targetPID = pid ?? NativeProcessIdentity.frontmostProcessID
        guard let targetPID else { return nil }
        let app = AXUIElementCreateApplication(targetPID)
        AXUIElementSetMessagingTimeout(app, 0.15)
        // Chromium/Electron expose web inputs lazily until manual accessibility is requested.
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard err == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = focusedRef as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)

        let role = stringAttr(element, kAXRoleAttribute) ?? ""
        let subrole = stringAttr(element, kAXSubroleAttribute) ?? ""
        if role.localizedCaseInsensitiveContains("secure") || subrole.localizedCaseInsensitiveContains("secure") {
            return FocusedFieldState(isEditable: true, value: nil)
        }
        let valueSettable = isSettable(element, kAXValueAttribute)
        let selectedSettable = isSettable(element, kAXSelectedTextAttribute)
        let isEditable = Self.editableRoles.contains(role) || valueSettable || selectedSettable
        let value = stringAttr(element, kAXValueAttribute)
        return FocusedFieldState(isEditable: isEditable, value: value)
    }

    private func stringAttr(_ element: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private func isSettable(_ element: AXUIElement, _ attr: String) -> Bool {
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attr as CFString, &flag) == .success && flag.boolValue
    }
}

/// Shared per-turn coordinator enforcing per-turn action limits, sequential chaining,
/// turn ownership, display-signature staleness verification, interruptible cursor flight,
/// and Accessibility permission fallback across `click`, `type_text`, and `press_key`.
@MainActor
final class QuickActionCoordinator {
    static let maxActionsPerTurn = 2

    private let snapshots: DisplaySnapshotStore
    private let presenter: any ScreenPointerPresenting
    private let injector: any InputInjecting
    private let probe: any DisplayEnvironmentProbing
    private let verifier: DisplaySignatureVerifier
    private let fieldVerifier: any QuickActionFieldVerifying
    private let ledger: HostActionLedger?
    private let diagnostics: DiagnosticStore?

    private var activeSubmission: AgentSubmissionIdentity?
    private var actionsThisTurn = 0
    private var pendingTasks: [Task<Void, Never>] = []
    private var runningTaskIDs: Set<UUID> = []

    var isRunning: Bool { !runningTaskIDs.isEmpty }

    init(snapshots: DisplaySnapshotStore,
         presenter: any ScreenPointerPresenting,
         injector: any InputInjecting = NativeInputInjector(),
         probe: any DisplayEnvironmentProbing = NativeDisplayEnvironmentProbe(),
         verifier: DisplaySignatureVerifier = DisplaySignatureVerifier(strictWindowBoundsCheck: true),
         fieldVerifier: any QuickActionFieldVerifying = NativeQuickActionFieldVerifier(),
         ledger: HostActionLedger? = nil,
         diagnostics: DiagnosticStore? = .shared) {
        self.snapshots = snapshots
        self.presenter = presenter
        self.injector = injector
        self.probe = probe
        self.verifier = verifier
        self.fieldVerifier = fieldVerifier
        self.ledger = ledger
        self.diagnostics = diagnostics
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        cancel()
        activeSubmission = identity
        actionsThisTurn = 0
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        cancel()
        activeSubmission = turn
        actionsThisTurn = 0
    }

    func cancel() {
        for task in pendingTasks { task.cancel() }
        pendingTasks.removeAll()
        runningTaskIDs.removeAll()
    }

    /// Executes `click(x:, y:, button:, label:, id:)`.
    func executeClick(x: Int,
                      y: Int,
                      button: QuickClickButton,
                      label: String?,
                      requestedID: String?,
                      context: OkoActionContext) {
        guard claimTurnSlot(context: context) else { return }

        let snapshot = snapshots.current
        let live = probe.probe(windowID: snapshot?.signature.frontmostWindowID)

        switch verifier.verify(x: x, y: y, requestedSnapshotID: requestedID, snapshot: snapshot, live: live) {
        case .failure(let reason):
            record(.failed, kind: .quickClick, message: Self.failureMessage(reason), event: "quickActionRejected", context: context)
            return
        case .success(let mapped):
            guard let signature = snapshot?.signature else { return }
            let cleanLabel = Self.cleanLabel(label)
            guard injector.isAccessibilityTrusted() else {
                presenter.show(point: mapped, label: cleanLabel ?? "Click here", signature: signature)
                record(.unconfirmed, kind: .quickClick,
                       message: "Allow Accessibility to click automatically — pointed instead.",
                       event: "quickActionAccessibilityFallback", context: context)
                return
            }

            let targetSubmission = context.submission
            enqueue(for: targetSubmission) { [weak self] in
                guard let self else { return }
                let completedFlight = await self.presenter.performActionFlight(
                    to: mapped,
                    label: cleanLabel,
                    signature: signature,
                    mode: .clickTap
                )
                guard !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
                guard completedFlight else {
                    self.record(.unconfirmed, kind: .quickClick,
                                message: "Cancelled — mouse or keyboard moved.",
                                event: "quickActionAbortedByUser", context: context)
                    return
                }
                // Re-verify scene freshness right before firing the CGEvent.
                let freshLive = self.probe.probe(windowID: signature.frontmostWindowID)
                guard case .success(let freshMapped) = self.verifier.verify(
                    x: x, y: y, requestedSnapshotID: requestedID, snapshot: snapshot, live: freshLive
                ) else {
                    self.presenter.dismiss(reason: .appSwitch)
                    self.record(.failed, kind: .quickClick,
                                message: "The screen changed before clicking.",
                                event: "quickActionRejected", context: context)
                    return
                }

                await self.injector.click(at: freshMapped.quartzPoint, button: button)
                let summary = cleanLabel.map { "Clicked \($0)" } ?? (button == .right ? "Right-clicked" : (button == .double ? "Double-clicked" : "Clicked"))
                self.record(.done, kind: .quickClick, message: summary, event: "quickActionExecuted", context: context)
            }
        }
    }

    /// Executes `type_text(text:, x?:, y?:, submit?:, label?:, id?:)`.
    func executeTypeText(text: String,
                         x: Int?,
                         y: Int?,
                         submit: Bool,
                         label: String?,
                         requestedID: String?,
                         context: OkoActionContext) {
        guard claimTurnSlot(context: context) else { return }

        guard !text.isEmpty, text.count <= 500 else {
            record(.failed, kind: .quickTypeText, message: "Text to type was empty or too long.", event: "quickActionRejected", context: context)
            return
        }

        let snapshot = snapshots.current
        let live = probe.probe(windowID: snapshot?.signature.frontmostWindowID)
        let cleanLabel = Self.cleanLabel(label)

        // Optional click-to-focus path when (x, y) are supplied.
        if let x, let y {
            switch verifier.verify(x: x, y: y, requestedSnapshotID: requestedID, snapshot: snapshot, live: live) {
            case .failure(let reason):
                record(.failed, kind: .quickTypeText, message: Self.failureMessage(reason), event: "quickActionRejected", context: context)
                return
            case .success(let mapped):
                guard let signature = snapshot?.signature else { return }
                guard injector.isAccessibilityTrusted() else {
                    presenter.show(point: mapped, label: cleanLabel ?? "Type here", signature: signature)
                    record(.unconfirmed, kind: .quickTypeText,
                           message: "Allow Accessibility to type automatically — pointed instead.",
                           event: "quickActionAccessibilityFallback", context: context)
                    return
                }

                let targetSubmission = context.submission
                enqueue(for: targetSubmission) { [weak self] in
                    guard let self else { return }
                    let completedFlight = await self.presenter.performActionFlight(
                        to: mapped,
                        label: cleanLabel,
                        signature: signature,
                        mode: .clickTap
                    )
                    guard !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
                    guard completedFlight else {
                        self.record(.unconfirmed, kind: .quickTypeText,
                                    message: "Cancelled — mouse or keyboard moved.",
                                    event: "quickActionAbortedByUser", context: context)
                        return
                    }
                    let freshLive = self.probe.probe(windowID: signature.frontmostWindowID)
                    guard case .success(let freshMapped) = self.verifier.verify(
                        x: x, y: y, requestedSnapshotID: requestedID, snapshot: snapshot, live: freshLive
                    ) else {
                        self.presenter.dismiss(reason: .appSwitch)
                        self.record(.failed, kind: .quickTypeText,
                                    message: "The screen changed before typing.",
                                    event: "quickActionRejected", context: context)
                        return
                    }
                    let targetPID = signature.frontmostPID ?? freshLive.frontmostPID
                    await self.injector.click(at: freshMapped.quartzPoint, button: .left)
                    var focused = await self.waitForEditableFocus(pid: targetPID, attempts: 6, intervalMS: 50)
                    guard !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
                    if let state = focused, !state.isEditable {
                        // Retry click once in case the first click only activated the window.
                        await self.injector.click(at: freshMapped.quartzPoint, button: .left)
                        focused = await self.waitForEditableFocus(pid: targetPID, attempts: 5, intervalMS: 50)
                        guard !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
                    }
                    if let state = focused, !state.isEditable {
                        self.record(.unconfirmed, kind: .quickTypeText,
                                    message: "Clicked target, but no text field took focus — nothing was typed.",
                                    event: "quickActionFocusNotAcquired", context: context)
                        return
                    }
                    await self.typeAndVerify(text: text, submit: submit, pid: targetPID,
                                             beforeValue: focused?.value, cleanLabel: cleanLabel,
                                             at: freshMapped, signature: signature,
                                             targetSubmission: targetSubmission, context: context)
                }
            }
            return
        }

        // Bare focus-only typing path (no coordinates).
        guard injector.isAccessibilityTrusted() else {
            record(.failed, kind: .quickTypeText,
                   message: "Allow Accessibility in System Settings to type automatically.",
                   event: "quickActionAccessibilityFallback", context: context)
            return
        }
        if let snapshot, !Self.isFrontmostStillMatching(snapshot: snapshot, live: live) {
            record(.failed, kind: .quickTypeText,
                   message: "The active app changed before typing.",
                   event: "quickActionRejected", context: context)
            return
        }

        let targetPID = snapshot?.signature.frontmostPID ?? live.frontmostPID
        let isChainedAction = actionsThisTurn > 1
        let targetSubmission = context.submission
        let fallbackSignature = snapshot?.signature
        enqueue(for: targetSubmission) { [weak self] in
            guard let self, !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
            if isChainedAction {
                // Give a preceding keystroke (e.g. ctrl+u) a moment to take effect before reading focus.
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
            }
            let beforeFocus = self.fieldVerifier.focusedField(pid: targetPID)
            if let beforeFocus, !beforeFocus.isEditable {
                self.record(.unconfirmed, kind: .quickTypeText,
                            message: "No editable text field is focused — click the field or pass x, y.",
                            event: "quickActionFocusNotAcquired", context: context)
                return
            }
            await self.typeAndVerify(text: text, submit: submit, pid: targetPID,
                                     beforeValue: beforeFocus?.value, cleanLabel: cleanLabel,
                                     at: nil, signature: fallbackSignature,
                                     targetSubmission: targetSubmission, context: context)
        }
    }

    private func waitForEditableFocus(pid: Int32?, attempts: Int, intervalMS: Int) async -> FocusedFieldState? {
        var lastState: FocusedFieldState?
        for attempt in 0..<attempts {
            try? await Task.sleep(for: .milliseconds(intervalMS))
            guard !Task.isCancelled else { return nil }
            let state = fieldVerifier.focusedField(pid: pid)
            lastState = state
            if state?.isEditable == true { return state }
            if state == nil && attempt >= 2 { return nil }
        }
        return lastState
    }

    private func typeAndVerify(text: String, submit: Bool, pid: Int32?, beforeValue: String?,
                               cleanLabel: String?, at mapped: DisplayCoordinateMapper.MappedPoint?,
                               signature: DisplaySignature?, targetSubmission: AgentSubmissionIdentity,
                               context: OkoActionContext) async {
        if let signature {
            presenter.showTypedText(text: text, submit: submit, at: mapped, signature: signature)
        }
        await injector.typeText(text, submit: false)
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled, activeSubmission == targetSubmission else { return }

        let afterType = fieldVerifier.focusedField(pid: pid)
        if let before = beforeValue, let after = afterType?.value, after == before {
            record(.unconfirmed, kind: .quickTypeText,
                   message: "Typed text didn't appear in the focused field — check focus.",
                   event: "quickActionTypeUnconfirmed", context: context)
            return
        }

        if submit {
            injector.pressKey(ParsedKeyCombo(keyCode: CGKeyCode(kVK_Return), flags: [], displayLabel: "Return"))
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, activeSubmission == targetSubmission else { return }
            let afterSubmit = fieldVerifier.focusedField(pid: pid)
            if let typedVal = afterType?.value, let subVal = afterSubmit?.value,
               !typedVal.isEmpty, subVal == typedVal {
                record(.unconfirmed, kind: .quickTypeText,
                       message: "Typed text, but pressing Return didn't clear the input — check if it submitted.",
                       event: "quickActionSubmitUnconfirmed", context: context)
                return
            }
        }

        let summary = cleanLabel ?? (submit ? "Typed and submitted" : "Typed text")
        record(.done, kind: .quickTypeText, message: summary, event: "quickActionExecuted", context: context)
    }

    /// Executes `press_key(keys:, label?:)`.
    func executePressKey(rawKeys: String, label: String?, context: OkoActionContext) {
        guard claimTurnSlot(context: context) else { return }

        guard let combo = KeyComboParser.parse(rawKeys) else {
            record(.failed, kind: .quickPressKey, message: "Unrecognized key shortcut \"\(rawKeys)\".", event: "quickActionRejected", context: context)
            return
        }
        guard injector.isAccessibilityTrusted() else {
            record(.failed, kind: .quickPressKey,
                   message: "Allow Accessibility in System Settings to press keys.",
                   event: "quickActionAccessibilityFallback", context: context)
            return
        }

        if let snapshot = snapshots.current {
            let live = probe.probe(windowID: snapshot.signature.frontmostWindowID)
            if !Self.isFrontmostStillMatching(snapshot: snapshot, live: live) {
                record(.failed, kind: .quickPressKey,
                       message: "The active app changed before pressing \(combo.displayLabel).",
                       event: "quickActionRejected", context: context)
                return
            }
        }

        let cleanLabel = Self.cleanLabel(label)
        let summary = cleanLabel ?? "Pressed \(combo.displayLabel)"
        let executeKey = { [weak self] in
            guard let self else { return }
            self.presenter.showKeyPress(combo: combo, label: summary, signature: self.snapshots.current?.signature)
            self.injector.pressKey(combo)
            self.record(.done, kind: .quickPressKey, message: summary, event: "quickActionExecuted", context: context)
        }
        if pendingTasks.isEmpty {
            executeKey()
        } else {
            enqueue(for: context.submission) { executeKey() }
        }
    }

    // MARK: - Helpers

    private func enqueue(for submission: AgentSubmissionIdentity,
                         _ work: @escaping @MainActor () async -> Void) {
        let previous = pendingTasks.last
        let taskID = UUID()
        runningTaskIDs.insert(taskID)
        let task = Task { @MainActor [weak self] in
            defer { self?.runningTaskIDs.remove(taskID) }
            if let previous {
                await previous.value
            }
            guard let self, !Task.isCancelled, self.activeSubmission == submission else { return }
            await work()
        }
        pendingTasks.append(task)
    }

    private func claimTurnSlot(context: OkoActionContext) -> Bool {
        guard activeSubmission == context.submission, actionsThisTurn < Self.maxActionsPerTurn else { return false }
        actionsThisTurn += 1
        return true
    }

    private func record(_ state: HostActionOutcome.State,
                        kind: OkoActionKind,
                        message: String,
                        event: String,
                        context: OkoActionContext) {
        ledger?.record(
            .init(kind: kind, state: state, message: message),
            row: context.itemID,
            position: context.position,
            announce: context.submission
        )
        let outcome: DiagnosticOutcome = state == .done ? .completed : .rejected
        diagnostics?.emit(event, subsystem: .ui, context: context.diagnosticContext, details: .init(outcome: outcome))
    }

    private static func cleanLabel(_ label: String?) -> String? {
        guard let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return String(trimmed.prefix(48))
    }

    private static func isFrontmostStillMatching(snapshot: DisplaySnapshot, live: LiveDisplayEnvironment) -> Bool {
        if let expectedPID = snapshot.signature.frontmostPID,
           let livePID = live.frontmostPID,
           expectedPID != livePID {
            return false
        }
        if let expectedBundle = snapshot.signature.frontmostBundleID,
           let liveBundle = live.frontmostBundleID,
           expectedBundle != liveBundle {
            return false
        }
        return true
    }

    private static func failureMessage(_ failure: DisplayVerificationFailure) -> String {
        switch failure {
        case .missingSnapshot: return "No screen capture was attached for this action."
        case .snapshotMismatch: return "Action referenced a different screenshot."
        case .invalidCoordinates: return "Action coordinates were out of bounds."
        case .displayChanged: return "Display layout changed since capture."
        case .staleScene: return "The screen changed before acting."
        }
    }
}
