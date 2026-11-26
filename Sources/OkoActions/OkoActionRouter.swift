// File: OkoActionRouter.swift
// Single-layer dispatcher routing ```oko block events to registered `OkoActionHandler`s.
// Executes every complete action immediately as it streams, and deduplicates by call index
// when the closing fence arrives.

import Foundation

/// Execution context identifying which turn, message, and block an action came from.
struct OkoActionContext: Equatable, Sendable {
    var submission: AgentSubmissionIdentity
    var turnID: String
    var itemID: String
    /// The block's index among the ```oko blocks of its message (or compound index for multi-action blocks).
    var position: Int
    var diagnosticContext: DiagnosticContext? = nil
}

/// Handles one named action inside an ```oko block.
@MainActor
protocol OkoActionHandler: AnyObject {
    var actionName: String { get }
    func turnStarted(_ identity: AgentSubmissionIdentity)
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity)
    func run(_ action: OkoAction, context: OkoActionContext)
}

extension OkoActionHandler {
    func turnStarted(_ identity: AgentSubmissionIdentity) {}
    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {}
}

/// Parses and dispatches ```oko block events directly to registered `OkoActionHandler`s.
/// Streamed calls execute as soon as their statement finishes; block close only runs any
/// calls that were not already dispatched mid-stream (e.g. non-streamed completions).
@MainActor
final class OkoActionRouter {
    private var handlers: [String: any OkoActionHandler] = [:]
    private var dispatchedStreamingCalls: [String: Set<Int>] = [:]
    private let diagnostics: DiagnosticStore?
    private var diagnosticContext: DiagnosticContext?
    var onActionDispatched: (@MainActor (OkoActionKind, OkoActionContext) -> Void)?
    var onActionExecuted: (@MainActor (OkoActionKind, OkoAction, OkoActionContext) -> Void)?

    init(diagnostics: DiagnosticStore? = .shared) {
        self.diagnostics = diagnostics
    }

    func register(_ handler: any OkoActionHandler) {
        handlers[handler.actionName] = handler
    }

    func turnStarted(_ identity: AgentSubmissionIdentity, context: DiagnosticContext? = nil) {
        diagnosticContext = context
        dispatchedStreamingCalls.removeAll()
        for handler in handlers.values { handler.turnStarted(identity) }
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity, context: DiagnosticContext? = nil) {
        if let context { diagnosticContext = context }
        for handler in handlers.values { handler.turnSteered(turn, by: input) }
    }

    func dispatch(_ event: OkoBlockEvent, identity: AgentSubmissionIdentity) {
        let context = OkoActionContext(
            submission: identity,
            turnID: event.turnID,
            itemID: event.itemID,
            position: event.position,
            diagnosticContext: diagnosticContext
        )
        switch event.stage {
        case .opened, .partialCall:
            return
        case .call(let callIndex):
            dispatchStreamingCall(event.block.body, callIndex: callIndex, context: context)
        case .finished:
            dispatchClosedBlock(event.block, context: context)
        }
    }

    private func dispatchStreamingCall(_ rawCall: String, callIndex: Int, context: OkoActionContext) {
        let key = blockKey(context)
        guard dispatchedStreamingCalls[key, default: []].insert(callIndex).inserted else { return }
        switch OkoActionParser.parse(rawCall) {
        case .failure:
            var details = DiagnosticDetails(outcome: .rejected)
            details.okoBlock = .init(OkoBlock(body: rawCall, closed: false), position: context.position, disposition: .forwarded)
            diagnostics?.emit("okoActionBlockRejected", subsystem: .agent, context: context.diagnosticContext, details: details)
        case .success(let actions):
            for action in actions {
                dispatchAction(
                    action,
                    callIndex: callIndex,
                    totalCalls: max(2, callIndex + 1),
                    block: OkoBlock(body: rawCall, closed: false),
                    context: context
                )
            }
        }
    }

    private func dispatchClosedBlock(_ block: OkoBlock, context: OkoActionContext) {
        guard block.closed else { return }
        let alreadyDispatched = dispatchedStreamingCalls.removeValue(forKey: blockKey(context)) ?? []
        switch OkoActionParser.parse(block.body) {
        case .failure:
            var details = DiagnosticDetails(outcome: .rejected)
            details.okoBlock = .init(block, position: context.position, disposition: .forwarded)
            diagnostics?.emit("okoActionBlockRejected", subsystem: .agent, context: context.diagnosticContext, details: details)
        case .success(let actions):
            for (index, action) in actions.enumerated() {
                guard !alreadyDispatched.contains(index) else { continue }
                dispatchAction(action, callIndex: index, totalCalls: actions.count, block: block, context: context)
            }
        }
    }

    private func blockKey(_ context: OkoActionContext) -> String {
        "\(context.turnID):\(context.itemID):\(context.position)"
    }

    private func dispatchAction(_ action: OkoAction, callIndex: Int, totalCalls: Int, block: OkoBlock, context: OkoActionContext) {
        guard let handler = handlers[action.name] else {
            var details = DiagnosticDetails()
            details.okoBlock = .init(block, position: context.position, disposition: .unknownAction)
            diagnostics?.emit("okoActionUnhandled", subsystem: .agent, context: context.diagnosticContext, details: details)
            return
        }
        var actionContext = context
        if totalCalls > 1 {
            actionContext.position = context.position * 100 + callIndex
        }
        if let kind = OkoActionKind(rawValue: action.name) {
            onActionDispatched?(kind, actionContext)
            onActionExecuted?(kind, action, actionContext)
        }
        handler.run(action, context: actionContext)
    }
}
