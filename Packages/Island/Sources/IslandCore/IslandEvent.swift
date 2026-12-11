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
    case answerLineDeadlineReached(token: UInt64)
    case compactSelected
    /// The person put the open setup card away (its cross, or ⌃Space). Closing the island
    /// otherwise leaves a setup question open.
    case setupPutAway
    case toggleDetails, expandDetails, collapseDetails
    case actionSelected(IslandHostAction)
    case displayChanged(IslandDisplayKind)
}
public enum IslandInput: Sendable { case agent(IslandAgentEvent), interaction(IslandInteraction) }
public enum IslandEffect: Equatable, Sendable {
    case attentionExpiry(token: UInt64, after: Duration)
    case hoverExpansion(token: UInt64, after: Duration)
    case hoverCollapse(token: UInt64, after: Duration)
    case setupTuck(token: UInt64, after: Duration)
    case answerLineExpiry(token: UInt64, after: Duration)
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
    /// How long the answer line stays after the response and its speech have ended.
    public var answerLinger: Duration
    public init(attention: Duration = .seconds(2), hoverDwell: Duration = .milliseconds(150), hoverExitGrace: Duration = .milliseconds(220), setupTuck: Duration = .milliseconds(2600),
                answerLinger: Duration = .seconds(4)) {
        self.attention = attention; self.hoverDwell = hoverDwell; self.hoverExitGrace = hoverExitGrace
        self.setupTuck = setupTuck; self.answerLinger = answerLinger
    }
}
