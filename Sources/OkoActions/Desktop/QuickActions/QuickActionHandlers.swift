// File: QuickActionHandlers.swift
// Thin `OkoActionHandler` adapters routing `click`, `type_text`, and `press_key` actions
// into `QuickActionCoordinator`.

import Foundation

/// Handles `click(x:, y:, button?:, label?:, id?:)` actions.
@MainActor
final class ClickActionHandler: OkoActionHandler {
    var actionName: String { OkoActionKind.quickClick.rawValue }
    private let coordinator: QuickActionCoordinator

    init(coordinator: QuickActionCoordinator) {
        self.coordinator = coordinator
    }

    func turnStarted(_ identity: AgentSubmissionIdentity) {
        coordinator.turnStarted(identity)
    }

    func turnSteered(_ turn: AgentSubmissionIdentity, by input: AgentSubmissionIdentity) {
        coordinator.turnSteered(turn, by: input)
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        guard let x = action.argument(named: "x", positionalIndex: 0)?.intValue,
              let y = action.argument(named: "y", positionalIndex: 1)?.intValue else {
            return
        }
        let rawButton = action.argument(named: "button")?.stringValue?.lowercased() ?? "left"
        let button = QuickClickButton(rawValue: rawButton) ?? .left
        let label = action.argument(named: "label", positionalIndex: 2)?.stringValue
        let requestedID = action.argument(named: "id")?.stringValue
        coordinator.executeClick(x: x, y: y, button: button, label: label, requestedID: requestedID, context: context)
    }
}

/// Handles `type_text(text:, x?:, y?:, submit?:, label?:, id?:)` actions.
@MainActor
final class TypeTextActionHandler: OkoActionHandler {
    var actionName: String { OkoActionKind.quickTypeText.rawValue }
    private let coordinator: QuickActionCoordinator

    init(coordinator: QuickActionCoordinator) {
        self.coordinator = coordinator
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        guard let text = action.argument(named: "text", positionalIndex: 0)?.stringValue else { return }
        let x = action.argument(named: "x")?.intValue
        let y = action.argument(named: "y")?.intValue
        if (x == nil) != (y == nil) { return }
        let submit = action.argument(named: "submit")?.boolValue ?? false
        let label = action.argument(named: "label")?.stringValue
        let requestedID = action.argument(named: "id")?.stringValue
        coordinator.executeTypeText(text: text, x: x, y: y, submit: submit, label: label, requestedID: requestedID, context: context)
    }
}

/// Handles `press_key(keys:, label?:)` actions.
@MainActor
final class PressKeyActionHandler: OkoActionHandler {
    var actionName: String { OkoActionKind.quickPressKey.rawValue }
    private let coordinator: QuickActionCoordinator

    init(coordinator: QuickActionCoordinator) {
        self.coordinator = coordinator
    }

    func run(_ action: OkoAction, context: OkoActionContext) {
        guard let keys = action.argument(named: "keys", positionalIndex: 0)?.stringValue else { return }
        let label = action.argument(named: "label", positionalIndex: 1)?.stringValue
        coordinator.executePressKey(rawKeys: keys, label: label, context: context)
    }
}
