import Foundation

@MainActor
public protocol IslandAgentEventSource: Sendable {
    func makeEvents() -> AsyncStream<IslandAgentEvent>
}
