import Foundation

/// The sole owner of notification expiry, hover grace and attention ordering.
public func reduce(state initial: IslandViewState, input: IslandInput, timing: IslandTiming = .init()) -> IslandTransition {
    var state = initial
    var effects: [IslandEffect] = []
    func token() -> UInt64 { state.generation &+= 1; return state.generation }
    func activate(_ event: IslandNotification) {
        state.attention = event
        let id = token(); state.attentionToken = id
        if state.presentation != .details { state.presentation = .attention }
        effects.append(.attentionExpiry(token: id, after: timing.attention))
    }
    func advance() {
        if let index = state.queuedNotifications.indices.max(by: {
            state.queuedNotifications[$0].severity.rawValue < state.queuedNotifications[$1].severity.rawValue
        }) {
            activate(state.queuedNotifications.remove(at: index))
        } else {
            state.attention = nil; state.attentionToken = nil; state.presentation = state.defaultPresentation
        }
    }
    switch input {
    case .agent(.snapshotChanged(let snapshot)):
        guard snapshot.revision > state.snapshot.revision else { break }
        if snapshot.id != state.snapshot.id {
            state.attention = nil; state.attentionToken = nil; state.queuedNotifications.removeAll()
            if state.presentation != .details { state.presentation = .compact }
        }
        state.snapshot = snapshot
        if state.presentation == .compact || state.presentation == .hidden { state.presentation = state.defaultPresentation }
    case .agent(.notificationReceived(let event)):
        guard event.interactionID == state.snapshot.id,
              state.attention?.id != event.id,
              !state.queuedNotifications.contains(where: { $0.id == event.id }) else { break }
        if event.severity != .progress { state.queuedNotifications.removeAll { $0.severity == .progress } }
        if let current = state.attention {
            if current.severity.rawValue >= event.severity.rawValue {
                if event.severity == .progress { state.queuedNotifications.removeAll { $0.severity == .progress } }
                state.queuedNotifications.append(event)
            } else {
                if current.severity != .progress { state.queuedNotifications.append(current) }
                activate(event)
            }
            if state.queuedNotifications.count > 8 { state.queuedNotifications.removeFirst() }
        } else { activate(event) }
    case .interaction(let event):
        switch event {
        case .pointerEntered:
            guard state.presentation != .hidden, !state.hovered else { break }
            state.hovered = true; state.exitToken = nil
            let id = token(); state.dwellToken = id
            effects.append(.hoverExpansion(token: id, after: timing.hoverDwell))
        case .pointerExited:
            guard state.hovered else { break }
            state.hovered = false; state.dwellToken = nil
            let id = token(); state.exitToken = id
            effects.append(.hoverCollapse(token: id, after: timing.hoverExitGrace))
        case .hoverDwellDeadlineReached(let id):
            guard state.hovered, state.dwellToken == id else { break }
            state.dwellToken = nil; state.presentation = .details
        case .attentionDeadlineReached(let id):
            guard state.attentionToken == id else { break }
            state.attentionToken = nil
            if !state.hovered && state.presentation != .details { advance() }
        case .hoverGraceDeadlineReached(let id):
            guard !state.hovered, state.exitToken == id else { break }
            state.exitToken = nil
            if state.attentionToken != nil { state.presentation = .attention }
            else { advance() }
        case .actionSelected(let action):
            switch action {
            case .stop: if state.snapshot.canStop { effects.append(.hostAction(action)) }
            case .newConversation: if state.snapshot.canNavigate { effects.append(.hostAction(action)) }
            case .openConversation, .settings: effects.append(.hostAction(action))
            case .permissionDetails:
                if state.snapshot.permissionRequest != nil { effects.append(.hostAction(action)) }
            case .permissionDecision(let id, _):
                if state.snapshot.permissionRequest?.id == id { effects.append(.hostAction(action)) }
            }
        case .displayChanged(let kind):
            state.displayKind = kind
            if state.presentation == .hidden || state.presentation == .compact { state.presentation = state.defaultPresentation }
        }
    }
    return .init(state: state, effects: effects)
}
