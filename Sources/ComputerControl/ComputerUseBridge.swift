import Foundation

/// Revocation and native Stop run synchronously on the same actor as AppKit.
@MainActor
final class ComputerUseRun {
    let id: UUID
    private(set) var revoked = false
    fileprivate weak var session: ComputerUseScriptSession?
    init(id: UUID) { self.id = id }
    func revoke() { revoked = true; session?.stop() }
}

/// One owner across worker replacements. Failed cleanup keeps the old turn
/// fenced; a replacement never acquires its helper, handles or App authority.
@MainActor
final class ComputerUseBridge {
    typealias Factory = @MainActor (ResourcePermissionContext, @escaping @MainActor (ComputerUseCallDiagnostic) -> Void) throws -> ComputerUseScriptSession
    private struct Turn {
        let run: ComputerUseRun
        let conversation: UUID
        let policy: ComputerControlPolicy
        var context: ResourcePermissionContext?
        var session: ComputerUseScriptSession?
        var retirement: Task<Void, Error>?
    }
    private let makeSession: Factory
    private let diagnostics: DiagnosticStore?
    private var diagnosticContext: DiagnosticContext?
    private var turn: Turn?
    private var closed = false

    init(diagnostics: DiagnosticStore? = nil, makeSession: @escaping Factory) {
        self.makeSession = makeSession; self.diagnostics = diagnostics
    }

    convenience init(store: ResourcePermissionStore, diagnostics: DiagnosticStore? = .shared,
                     select: @escaping @MainActor () -> Result<SceneTarget, SceneCaptureFailure>) {
        self.init(diagnostics: diagnostics) { context, record in
            let operations = ComputerUseOperations(driver: .init(configuration: try .bundled()),
                access: .init(store: store, context: context), select: select, record: record)
            return .init(configuration: try .bundled(), operations: operations)
        }
    }

    func register(_ run: ComputerUseRun, policy: ComputerControlPolicy, conversationID: UUID) throws {
        guard !closed, turn == nil, !run.revoked else { throw ComputerUseProcessFailure.cleanupUnconfirmed }
        turn = .init(run: run, conversation: conversationID, policy: policy)
    }

    func execute(code: String?, timeout: Duration? = nil, context: ResourcePermissionContext,
                 diagnosticContext: DiagnosticContext? = nil) async -> ScriptCellResult {
        guard var current = turn, !closed, !current.run.revoked, current.retirement == nil,
              current.run.id == context.runID, current.conversation == context.conversationID,
              current.context == nil || current.context == context else {
            return .init(failure: .init(.stopped))
        }
        guard current.policy.enabled else {
            return .init(failure: .init(.unavailable, message: "Computer use is disabled for this turn."))
        }
        self.diagnosticContext = diagnosticContext
        do {
            if current.session == nil {
                current.context = context
                current.session = try makeSession(context) { [weak self] call in
                    guard let self else { return }
                    self.diagnostics?.emit("computerUseCall", subsystem: .control, context: self.diagnosticContext,
                                           details: .init(computerUseCall: call))
                }
                current.run.session = current.session
                turn = current
            }
            guard let session = current.session else { throw ComputerUseProcessFailure.unavailable }
            if let code { return await session.evaluate(code, timeout: timeout) }
            try await session.reset()
            return .init(stateLost: true)
        } catch {
            return .init(failure: .init(error as? ComputerUseProcessFailure == .cleanupUnconfirmed ? .cleanupUnconfirmed : .unavailable), stateLost: true)
        }
    }

    func end(_ run: ComputerUseRun, reason: String = "turn_end") async throws {
        run.revoke()
        guard let current = turn, current.run === run else { return }
        let cleanup = current.retirement ?? Task { try await current.session?.shutdown() }
        turn?.retirement = cleanup
        do {
            try await cleanup.value
            if turn?.run === run { turn = nil; diagnosticContext = nil }
        } catch {
            if turn?.run === run { turn?.retirement = nil }
            throw ComputerUseProcessFailure.cleanupUnconfirmed
        }
    }
    func disconnect() async throws { if let run = turn?.run { try await end(run, reason: "stop") } }
    func reconnect() async throws -> String {
        try await disconnect()
        guard !closed else { throw ComputerUseProcessFailure.unavailable }
        return "Native computer use is ready for the next turn."
    }
    func shutdown() async throws { closed = true; try await disconnect() }
}
