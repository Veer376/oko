import Foundation

/// Pure state reducer. It never reads input devices or manages windows.
struct InteractionState {
    enum Phase: Equatable {
        case hidden
        case held
        case released
    }

    private(set) var phase: Phase = .hidden
    private(set) var generation: UInt64 = 0

    /// A new press supersedes a pending release animation, but not another held key.
    mutating func press() -> UInt64? {
        guard phase != .held else { return nil }
        generation &+= 1
        phase = .held
        return generation
    }

    @discardableResult
    mutating func release() -> UInt64? {
        guard phase == .held else { return nil }
        phase = .released
        return generation
    }

    /// The generation guard prevents a stale animation/timeout hiding a newer pill.
    mutating func finish(expected generation: UInt64) -> Bool {
        guard self.generation == generation, phase == .released else { return false }
        phase = .hidden
        return true
    }

    @discardableResult
    mutating func cancel(expected generation: UInt64? = nil) -> Bool {
        guard generation == nil || generation == self.generation else { return false }
        self.generation &+= 1
        phase = .hidden
        return true
    }
}
