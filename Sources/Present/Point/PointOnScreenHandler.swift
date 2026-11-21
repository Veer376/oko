import Foundation

/// Executes `point_on_screen(x:, y:, label:, id:)` calls from bare ```` ```oko ```` blocks.
/// Verifies turn ownership, coordinate bounds, display topology, and scene freshness before
/// rendering the click-through pointer overlay.
@MainActor
final class PointOnScreenHandler: OkoCallActionHandler {
    let callName = "point_on_screen"

    private let snapshots: DisplaySnapshotStore
    private let presenter: any ScreenPointerPresenting
    private let probe: any DisplayEnvironmentProbing
    private let verifier: DisplaySignatureVerifier
    private let ledger: HostActionLedger?
    private let diagnostics: DiagnosticStore?

    private var activeSubmission: AgentSubmissionIdentity?
    private var pointedThisTurn = false

    init(snapshots: DisplaySnapshotStore,
         presenter: any ScreenPointerPresenting = ScreenPointerOverlayController(),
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

    func run(_ call: OkoCall, context: AgentBlockContext) {
        // Strict turn ownership & v1 single-point-per-turn cap
        guard activeSubmission == context.submission, !pointedThisTurn else { return }

        guard let x = call.argument(named: "x", positionalIndex: 0)?.intValue,
              let y = call.argument(named: "y", positionalIndex: 1)?.intValue else {
            recordFailure("Invalid pointer coordinates.", context: context)
            return
        }
        let label = call.argument(named: "label", positionalIndex: 2)?.stringValue
        let requestedID = call.argument(named: "id")?.stringValue

        let snapshot = snapshots.current
        let live = probe.probe(windowID: snapshot?.signature.frontmostWindowID)

        switch verifier.verify(x: x, y: y, requestedSnapshotID: requestedID, snapshot: snapshot, live: live) {
        case .failure(let reason):
            recordFailure(Self.failureMessage(reason), context: context)
        case .success(let mapped):
            guard let signature = snapshot?.signature else { return }
            pointedThisTurn = true
            presenter.show(point: mapped, label: label, signature: signature)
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

    private func recordFailure(_ message: String, context: AgentBlockContext) {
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
