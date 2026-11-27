import Foundation

/// The gate every command passes just before it runs.
///
///     reviewer says run ─────────────────────────► the command runs
///     reviewer says ask ──► card ──► Allow ──────► the command runs
///                                └─► Not now ────► Failure(.declined): the model is told and replans
///     reviewer says refuse ──────────────────────► Failure(.refused): the model is told not to work around it
///
/// With no reviewer the command runs; with a reviewer and no store to show a card, an "ask" does not run.
@MainActor
struct HarnessCommandConsent {
    let store: ResourcePermissionStore?
    let context: ResourcePermissionContext
    let authority: ResourcePermissionLease?
    var reviewer: (any CommandReviewing)? = nil
    /// The user's words for this turn: what the reviewer measures a command against.
    var words = ""
    var workspace = ""

    struct Failure: Error {
        enum Cause { case declined, refused, unavailable }
        let cause: Cause
        let message: String
    }

    private func checkOwner() throws {
        try Task.checkCancellation()
        guard authority?.isValid != false, store?.current(context) != false else { throw CancellationError() }
    }

    func admit(_ command: HarnessCommandTool.Prepared, model: String, trace: HarnessCommandTrace, onWait: () -> Void) async throws -> CommandRequest {
        try checkOwner()
        if let reviewer {
            let started = ContinuousClock.now
            let verdict = await reviewer.review(words: words, command: command.command,
                workdir: command.request.workingDirectory.path, workspace: workspace, model: model)
            let parts = started.duration(to: .now).components
            let reviewMS = Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000)
            try checkOwner()
            switch verdict {
            case .run:
                trace.emit("harnessCommandReviewed", .init(outcome: .completed, durationMS: reviewMS))
            case .refuse(let reason):
                trace.emit("harnessCommandReviewed", .init(outcome: .rejected, durationMS: reviewMS))
                throw Failure(cause: .refused, message: "\(AppBrand.displayName) refused to run this: \(reason) Do not work around it; tell the user what you could not do.")
            case .ask(let question):
                trace.emit("harnessCommandReviewed", .init(outcome: .started, durationMS: reviewMS))
                guard let store else {
                    throw Failure(cause: .unavailable, message: "This needs the user's approval, which is unavailable here. It was not run.")
                }
                onWait()
                trace.emit("harnessConsentRequested", .init(outcome: .started, pendingCount: 1))
                let denial = await store.request(.init(confirming: question, command: command.command, context: context)).denial
                let outcome: DiagnosticOutcome = switch denial {
                case nil: .completed
                case .userDeclined, .restrictedResource: .rejected
                case .timedOut: .timedOut
                case .cancelled, .staleRequest, .revoked: .cancelled
                case .storageFailure, .invalidRequest: .failed
                }
                trace.emit("harnessConsentResolved", .init(outcome: outcome, permissionDenial: denial))
                try checkOwner()
                switch denial {
                case nil: break
                case .cancelled, .staleRequest: throw CancellationError()
                case .userDeclined:
                    throw Failure(cause: .declined, message: "The user was asked \"\(question)\" and said no. Respect that; do not try another way to do the same thing.")
                case .some(let other):
                    throw Failure(cause: .unavailable, message: "The user was asked \"\(question)\" and gave no answer. It was not run. " + other.message)
                }
            }
        }
        var request = command.request
        request.authority = authority
        return request
    }
}

/// Emit local call IDs, outcomes and PID only; model arguments never enter these records.
struct HarnessCommandTrace: Sendable {
    let diagnostics: DiagnosticStore?
    let context: DiagnosticContext?
    let modelCallIndex: Int?
    init(_ diagnostics: DiagnosticStore?, _ parent: DiagnosticContext?, modelCallIndex: Int? = nil) {
        self.diagnostics = diagnostics
        self.modelCallIndex = modelCallIndex
        var context = parent ?? diagnostics?.context()
        context?.toolCallID = UUID()
        self.context = context
    }
    func emit(_ event: String, _ details: DiagnosticDetails) {
        var enriched = details
        if enriched.modelCallIndex == nil { enriched.modelCallIndex = modelCallIndex }
        diagnostics?.emit(event, subsystem: .agent, context: context, details: enriched)
    }
    func spawned(_ pid: Int32) { emit("harnessCommandSpawned", .init(outcome: .started, pid: pid, running: true)) }
    func ended(_ result: CommandResult, durationMS: Int, outputBytes: Int? = nil, truncated: Bool? = nil) {
        let outcome: DiagnosticOutcome, code: Int?
        switch result.end {
        case .exited(let status): outcome = status == 0 ? .completed : .failed; code = Int(status)
        case .signalled(let signal):
            emit("harnessCommandSignalled", .init(outcome: .failed, code: Int(signal), durationMS: durationMS, pid: result.processID, byteCount: outputBytes, running: false, outputTruncated: truncated)); return
        case .stopped, .accessRevoked: outcome = .cancelled; code = nil
        case .timedOut: outcome = .timedOut; code = nil
        case .couldNotStart, .statusUnavailable: outcome = .failed; code = nil
        }
        let event = result.processID == nil ? "harnessCommandNotStarted" : (result.end == .statusUnavailable ? "harnessCommandStatusUnavailable" : "harnessCommandEnded")
        emit(event, .init(outcome: outcome, code: code, durationMS: durationMS, pid: result.processID, byteCount: outputBytes, running: false, outputTruncated: truncated))
    }
}
