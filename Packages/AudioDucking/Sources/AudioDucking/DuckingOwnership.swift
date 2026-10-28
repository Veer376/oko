import Foundation

/// Pure ownership logic. The probe serializes this and native effects on its control queue.
/// A native startup/stop completion is accepted only for the current generation and phase.
public struct DuckingOwnership {
    public enum Reason: String, Sendable { case recording, playback }
    public struct Token: Hashable, Sendable {
        public let id = UUID()
        public let reason: Reason
        public init(_ reason: Reason) { self.reason = reason }
    }
    public enum Phase: Equatable, Sendable {
        case idle, starting(UInt64), active(UInt64), restoring(UInt64, UInt64), stopping(UInt64), failed
    }
    public enum Effect: Equatable, Sendable {
        case start(UInt64), attenuate(UInt64), restore(UInt64, UInt64), stop(UInt64)
    }
    public private(set) var phase: Phase = .idle
    public private(set) var enabled = true
    public private(set) var tokens: Set<Token> = []
    private var generation: UInt64 = 0
    private var restoration: UInt64 = 0
    public init() {}

    public mutating func acquire(_ token: Token) -> [Effect] {
        guard tokens.insert(token).inserted, enabled else { return [] }
        switch phase {
        case .idle: return start()
        case .restoring(let id, _): phase = .active(id); return [.attenuate(id)]
        default: return []
        }
    }
    public mutating func release(_ token: Token) -> [Effect] {
        guard tokens.remove(token) != nil, tokens.isEmpty else { return [] }
        switch phase {
        case .active(let id):
            restoration += 1
            phase = .restoring(id, restoration)
            return [.restore(id, restoration)]
        case .starting(let id): phase = .stopping(id); return [.stop(id)]
        case .failed: phase = .idle; return []
        default: return []
        }
    }
    public mutating func didStart(_ id: UInt64) -> [Effect] {
        guard phase == .starting(id) else { return [] }
        phase = .active(id)
        return [.attenuate(id)]
    }
    public mutating func didRestore(_ id: UInt64, _ revision: UInt64) -> [Effect] {
        guard phase == .restoring(id, revision), tokens.isEmpty else { return [] }
        phase = .stopping(id)
        return [.stop(id)]
    }
    public mutating func didStop(_ id: UInt64, clean: Bool) -> [Effect] {
        guard phase == .stopping(id) else { return [] }
        guard clean else { phase = .failed; enabled = false; return [] }
        phase = .idle
        return enabled && !tokens.isEmpty ? start() : []
    }
    public mutating func didFail(_ id: UInt64) -> [Effect] {
        let current: UInt64?
        switch phase {
        case .starting(let value), .active(let value), .restoring(let value, _): current = value
        default: current = nil
        }
        guard current == id else { return [] }
        // No retry loop with a held recording or silent output. Explicit re-enable can retry.
        phase = .stopping(id)
        enabled = false
        return [.stop(id)]
    }
    public mutating func setEnabled(_ value: Bool) -> [Effect] {
        enabled = value
        if value {
            if phase == .failed { phase = .idle }
            return phase == .idle && !tokens.isEmpty ? start() : []
        }
        switch phase {
        case .starting(let id), .active(let id), .restoring(let id, _):
            phase = .stopping(id); return [.stop(id)]
        default: return []
        }
    }
    public mutating func routeChanged() -> [Effect] {
        switch phase {
        case .starting(let id), .active(let id), .restoring(let id, _):
            phase = .stopping(id); return [.stop(id)]
        default: return []
        }
    }
    public mutating func reset() -> [Effect] {
        tokens.removeAll()
        return setEnabled(false)
    }
    private mutating func start() -> [Effect] {
        generation += 1
        phase = .starting(generation)
        return [.start(generation)]
    }
}
