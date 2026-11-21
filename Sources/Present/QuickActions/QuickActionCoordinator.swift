import Foundation

/// Shared per-turn coordinator enforcing single-shot discipline, turn ownership,
/// display-signature staleness verification, interruptible cursor flight, and
/// Accessibility permission fallback across `click`, `type_text`, and `press_key`.
@MainActor
final class QuickActionCoordinator {
    private let snapshots: DisplaySnapshotStore
    private let presenter: any ScreenPointerPresenting
    private let injector: any InputInjecting
    private let probe: any DisplayEnvironmentProbing
    private let verifier: DisplaySignatureVerifier
    private let ledger: HostActionLedger?
    private let diagnostics: DiagnosticStore?

    private var activeSubmission: AgentSubmissionIdentity?
    private var actedThisTurn = false
    private var pendingTask: Task<Void, Never>?

    init(snapshots: DisplaySnapshotStore,
         presenter: any ScreenPointerPresenting,
         injector: any InputInjecting = NativeInputInjector(),
         probe: any DisplayEnvironmentProbing = NativeDisplayEnvironmentProbe(),
         verifier: DisplaySignatureVerifier = DisplaySignatureVerifier(strictWindowBoundsCheck: true),
         ledger: HostActionLedger? = nil,
         diagnostics: DiagnosticStore? = .shared) {
        self.snapshots = snapshots
        self.presenter = presenter
        self.injector = injector
        self.probe = probe
        self.verifier = verifier
        self.ledger = ledger
        self.diagnostics = diagnostics
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        pendingTask?.cancel()
        pendingTask = nil
        activeSubmission = identity
        actedThisTurn = false
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        pendingTask?.cancel()
        pendingTask = nil
        activeSubmission = turn
        actedThisTurn = false
    }

    func cancel() {
        pendingTask?.cancel()
        pendingTask = nil
    }

    /// Executes `click(x:, y:, button:, label:, id:)`.
    func executeClick(x: Int,
                      y: Int,
                      button: QuickClickButton,
                      label: String?,
                      requestedID: String?,
                      context: AgentBlockContext) {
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
            pendingTask = Task { @MainActor [weak self] in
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
                         context: AgentBlockContext) {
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
                pendingTask = Task { @MainActor [weak self] in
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
                    await self.injector.click(at: freshMapped.quartzPoint, button: .left)
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
                    await self.injector.typeText(text, submit: submit)
                    let summary = cleanLabel ?? (submit ? "Typed and submitted" : "Typed text")
                    self.record(.done, kind: .quickTypeText, message: summary, event: "quickActionExecuted", context: context)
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

        let targetSubmission = context.submission
        pendingTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.activeSubmission == targetSubmission else { return }
            await self.injector.typeText(text, submit: submit)
            let summary = cleanLabel ?? (submit ? "Typed and submitted" : "Typed text")
            self.record(.done, kind: .quickTypeText, message: summary, event: "quickActionExecuted", context: context)
        }
    }

    /// Executes `press_key(keys:, label?:)`.
    func executePressKey(rawKeys: String, label: String?, context: AgentBlockContext) {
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

        injector.pressKey(combo)
        let cleanLabel = Self.cleanLabel(label)
        let summary = cleanLabel ?? "Pressed \(combo.displayLabel)"
        record(.done, kind: .quickPressKey, message: summary, event: "quickActionExecuted", context: context)
    }

    // MARK: - Helpers

    private func claimTurnSlot(context: AgentBlockContext) -> Bool {
        guard activeSubmission == context.submission, !actedThisTurn else { return false }
        actedThisTurn = true
        return true
    }

    private func record(_ state: HostActionOutcome.State,
                        kind: HostActionKind,
                        message: String,
                        event: String,
                        context: AgentBlockContext) {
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
