import Foundation

/// Only this call is held for consent. The runner receives a fresh snapshot, never a model-selected policy.
@MainActor
struct HarnessCommandConsent {
    let store: ResourcePermissionStore?
    let context: ResourcePermissionContext
    let authority: ResourcePermissionLease?

    struct Failure: Error {
        let cause: ResourcePermissionDenial
        let resources: [ResourcePermissionResource]
        var message: String {
            guard cause == .userDeclined else { return cause.message }
            let names = resources.map { $0.kind == .network ? "Internet and local network" : "\($0.access.title.lowercased()) access to \($0.path)" }
            return "The user declined \(names.joined(separator: "; ")). Respect that decision and continue with available resources if possible."
        }
    }

    private func checkOwner() throws {
        try Task.checkCancellation()
        guard authority?.isValid != false, store?.current(context) != false else { throw CancellationError() }
    }

    func admit(_ command: HarnessCommandTool.Prepared, trace: HarnessCommandTrace, onWait: () -> Void) async throws -> CommandRequest {
        var request = command.request
        func policy() -> CommandSandboxPolicy {
            store.map { command.request.policy.applying($0.snapshot(conversationID: context.conversationID)) } ?? command.request.policy
        }
        func missing(_ policy: CommandSandboxPolicy) throws -> [ResourcePermissionResource] {
            do { return try policy.missing(command.resources) }
            catch { throw Failure(cause: (error as? ResourcePermissionError) == .protectedResource ? .restrictedResource : .invalidRequest,
                                  resources: command.resources) }
        }
        try checkOwner()
        request.policy = policy()
        let needed = try missing(request.policy)
        if !needed.isEmpty {
            guard let store else { throw Failure(cause: .invalidRequest, resources: needed) }
            let card = try ResourcePermissionRequest(resources: needed, reason: command.description, command: command.command, context: context)
            onWait()
            trace.emit("harnessConsentRequested", .init(outcome: .started, pendingCount: needed.count))
            let decision = await store.request(card)
            let cause = decision.denial
            let outcome: DiagnosticOutcome = switch cause {
            case nil: .completed
            case .userDeclined, .restrictedResource: .rejected
            case .timedOut: .timedOut
            case .cancelled, .staleRequest, .revoked: .cancelled
            case .storageFailure, .invalidRequest: .failed
            }
            trace.emit("harnessConsentResolved", .init(outcome: outcome, permissionDenial: cause))
            try checkOwner()
            if let cause {
                if cause == .cancelled || cause == .staleRequest { throw CancellationError() }
                throw Failure(cause: cause, resources: needed)
            }
            request.policy = policy()
            guard try missing(request.policy).isEmpty else { throw Failure(cause: .invalidRequest, resources: needed) }
        }
        request.authority = authority
        return request
    }
}

/// Emit local call IDs, outcomes and PID only; model arguments and resource paths never enter these records.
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
        diagnostics?.emit(event, subsystem: .codex, context: context, details: enriched)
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
