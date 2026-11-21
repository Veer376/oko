import Foundation

/// Handles `click(x:, y:, button?:, label?:, id?:)` calls in bare ```` ```oko ```` blocks.
@MainActor
final class ClickActionHandler: OkoCallActionHandler {
    let callName = "click"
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

    func run(_ call: OkoCall, context: AgentBlockContext) {
        guard let x = call.argument(named: "x", positionalIndex: 0)?.intValue,
              let y = call.argument(named: "y", positionalIndex: 1)?.intValue else {
            return
        }
        let rawButton = call.argument(named: "button")?.stringValue?.lowercased() ?? "left"
        let button = QuickClickButton(rawValue: rawButton) ?? .left
        let label = call.argument(named: "label", positionalIndex: 2)?.stringValue
        let requestedID = call.argument(named: "id")?.stringValue
        coordinator.executeClick(x: x, y: y, button: button, label: label, requestedID: requestedID, context: context)
    }
}

/// Handles `type_text(text:, x?:, y?:, submit?:, label?:, id?:)` calls in bare ```` ```oko ```` blocks.
@MainActor
final class TypeTextActionHandler: OkoCallActionHandler {
    let callName = "type_text"
    private let coordinator: QuickActionCoordinator

    init(coordinator: QuickActionCoordinator) {
        self.coordinator = coordinator
    }

    func run(_ call: OkoCall, context: AgentBlockContext) {
        guard let text = call.argument(named: "text", positionalIndex: 0)?.stringValue else { return }
        let x = call.argument(named: "x")?.intValue
        let y = call.argument(named: "y")?.intValue
        // If only one coordinate was provided, reject rather than guessing.
        if (x == nil) != (y == nil) { return }
        let submit = call.argument(named: "submit")?.boolValue ?? false
        let label = call.argument(named: "label")?.stringValue
        let requestedID = call.argument(named: "id")?.stringValue
        coordinator.executeTypeText(text: text, x: x, y: y, submit: submit, label: label, requestedID: requestedID, context: context)
    }
}

/// Handles `press_key(keys:, label?:)` calls in bare ```` ```oko ```` blocks.
@MainActor
final class PressKeyActionHandler: OkoCallActionHandler {
    let callName = "press_key"
    private let coordinator: QuickActionCoordinator

    init(coordinator: QuickActionCoordinator) {
        self.coordinator = coordinator
    }

    func run(_ call: OkoCall, context: AgentBlockContext) {
        guard let keys = call.argument(named: "keys", positionalIndex: 0)?.stringValue else { return }
        let label = call.argument(named: "label", positionalIndex: 1)?.stringValue
        coordinator.executePressKey(rawKeys: keys, label: label, context: context)
    }
}
