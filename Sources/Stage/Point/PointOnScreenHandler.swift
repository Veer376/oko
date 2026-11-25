// File: PointOnScreenHandler.swift
// Executes single-shot `point_on_screen(x:, y:, label:, id:)` actions after verifying
// turn ownership, coordinate bounds, display topology, and scene freshness.

import Foundation

@MainActor
final class PointOnScreenHandler: OkoActionHandler {
    var actionName: String { OkoActionKind.pointOnScreen.rawValue }

    private let snapshots: DisplaySnapshotStore
    private let presenter: any ScreenPointerPresenting
    private let probe: any DisplayEnvironmentProbing
    private let verifier: DisplaySignatureVerifier
    private let ledger: HostActionLedger?
    private let diagnostics: DiagnosticStore?
    var onSoundCue: (@MainActor (ShortcutSoundPlayer.Cue) -> Void)?

    private var activeSubmission: AgentSubmissionIdentity?
    private var pointedThisTurn = false

    init(snapshots: DisplaySnapshotStore,
         presenter: any ScreenPointerPresenting = StageOverlayController(),
         probe: any DisplayEnvironmentProbing = NativeDisplayEnvironmentProbe(),
         verifier: DisplaySignatureVerifier = DisplaySignatureVerifier(strictWindowBoundsCheck: true),
         ledger: HostActionLedger? = nil,
         diagnostics: DiagnosticStore? = .shared) {
        self.snapshots = snapshots
        self.presenter = presenter
        self.probe = probe
        self.verifier = verifier
        self.ledger = ledger
        self.diagnostics = diagnostics
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        activeSubmission = identity
        pointedThisTurn = false
        presenter.dismiss(reason: .superseded)
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        activeSubmission = turn
        pointedThisTurn = false
        presenter.dismiss(reason: .superseded)
    }

    func dismiss() {
        presenter.dismiss(reason: .superseded)
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        // Strict turn ownership & single-point-per-turn cap
        guard activeSubmission == context.submission, !pointedThisTurn else { return }

        guard let x = action.argument(named: "x", positionalIndex: 0)?.intValue,
              let y = action.argument(named: "y", positionalIndex: 1)?.intValue else {
            recordFailure("Invalid pointer coordinates.", context: context)
            return
        }
        let label = action.argument(named: "label", positionalIndex: 2)?.stringValue
        let requestedID = action.argument(named: "id")?.stringValue

        let snapshot = snapshots.current
        let live = probe.probe(windowID: snapshot?.signature.frontmostWindowID)

        switch verifier.verify(x: x, y: y, requestedSnapshotID: requestedID, snapshot: snapshot, live: live) {
        case .failure(let reason):
            recordFailure(Self.failureMessage(reason), context: context)
        case .success(let mapped):
            guard let signature = snapshot?.signature else { return }
            pointedThisTurn = true
            presenter.show(point: mapped, label: label, signature: signature)
            onSoundCue?(.markLand)
            let summary = (label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Pointed on screen"
            ledger?.record(
                .init(kind: .pointOnScreen, state: .done, message: summary),
                row: context.itemID,
                position: context.position,
                announce: context.submission
            )
            diagnostics?.emit("pointOnScreenShown", subsystem: .ui, context: context.diagnosticContext,
                              details: .init(outcome: .completed))
        }
    }

    private func recordFailure(_ message: String, context: OkoActionContext) {
        ledger?.record(
            .init(kind: .pointOnScreen, state: .failed, message: message),
            row: context.itemID,
            position: context.position,
            announce: context.submission
        )
        diagnostics?.emit("pointOnScreenRejected", subsystem: .ui, context: context.diagnosticContext,
                          details: .init(outcome: .rejected))
    }

    private static func failureMessage(_ failure: DisplayVerificationFailure) -> String {
        switch failure {
        case .missingSnapshot: return "No screen capture was attached for pointing."
        case .snapshotMismatch: return "Pointer referenced a different screenshot."
        case .invalidCoordinates: return "Pointer coordinates were out of bounds."
        case .displayChanged: return "Display layout changed since capture."
        case .staleScene: return "The screen changed before pointing."
        }
    }
}
