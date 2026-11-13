import Foundation

public enum IslandAgentEvent: Sendable {
    case snapshotChanged(IslandActivitySnapshot)
    case notificationReceived(IslandNotification)
}
public enum IslandInteraction: Sendable {
    case pointerEntered, pointerExited
    case hoverDwellDeadlineReached(token: UInt64)
    case attentionDeadlineReached(token: UInt64)
    case hoverGraceDeadlineReached(token: UInt64)
    case setupChanged(IslandSetupMode)
    case setupTuckDeadlineReached(token: UInt64)
    case compactSelected
    case actionSelected(IslandHostAction)
    case displayChanged(IslandDisplayKind)
}
public enum IslandInput: Sendable { case agent(IslandAgentEvent), interaction(IslandInteraction) }
public enum IslandEffect: Equatable, Sendable {
    case attentionExpiry(token: UInt64, after: Duration)
    case hoverExpansion(token: UInt64, after: Duration)
    case hoverCollapse(token: UInt64, after: Duration)
    case setupTuck(token: UInt64, after: Duration)
    case hostAction(IslandHostAction)
}
public struct IslandTransition: Sendable {
    public let state: IslandViewState
    public let effects: [IslandEffect]
}
public struct IslandTiming: Sendable {
    public var attention: Duration
    public var hoverDwell: Duration
    public var hoverExitGrace: Duration
    public var setupTuck: Duration
    public init(attention: Duration = .seconds(2), hoverDwell: Duration = .milliseconds(150), hoverExitGrace: Duration = .milliseconds(220), setupTuck: Duration = .milliseconds(2600)) {
        self.attention = attention; self.hoverDwell = hoverDwell; self.hoverExitGrace = hoverExitGrace
        self.setupTuck = setupTuck
    }
}
