import Foundation

/// Presentation lifetime only. Recording and agent work are never controlled
/// by the cursor companion's visibility preference.
struct PillVisibilityLifetime {
    private(set) var keepVisible: Bool
    private(set) var temporarilyVisible = false
    private(set) var generation: UInt64 = 0

    init(keepVisible: Bool = false) {
        self.keepVisible = keepVisible
    }

    var isVisible: Bool { keepVisible || temporarilyVisible }

    func needsIdleDismissal(isBusy: Bool) -> Bool {
        !keepVisible && temporarilyVisible && !isBusy
    }

    mutating func beginInteraction() {
        generation &+= 1
        temporarilyVisible = true
    }

    /// Turning the preference off during active work preserves the pill until
    /// that interaction finishes; turning it off when idle hides it immediately.
    mutating func setKeepVisible(_ enabled: Bool, isBusy: Bool) {
        guard keepVisible != enabled else { return }
        generation &+= 1
        keepVisible = enabled
        temporarilyVisible = !enabled && isBusy
    }

    mutating func dismissIdleInteraction(expectedGeneration: UInt64, isBusy: Bool) {
        guard generation == expectedGeneration, needsIdleDismissal(isBusy: isBusy) else { return }
        temporarilyVisible = false
        generation &+= 1
    }

    mutating func resetTransient() {
        generation &+= 1
        temporarilyVisible = false
    }
}

/// The app owns this deadline and its wake-up task. Pointer movement alone is
/// not an interaction; blocking work/hover starts a fresh grace period on exit.
struct PillIdlePolicy {
    private var lifetime = PillVisibilityLifetime()
    private(set) var deadline: TimeInterval?
    var isVisible: Bool { lifetime.isVisible }
    mutating func beginInteraction() { lifetime.beginInteraction(); deadline = nil }
    @discardableResult
    mutating func update(now: TimeInterval, busy: Bool, protected: Bool) -> Bool {
        guard lifetime.isVisible else { deadline = nil; return false }
        guard !busy && !protected else { deadline = nil; return false }
        if deadline == nil { deadline = now + 8 }
        guard let deadline, now >= deadline else { return false }
        lifetime.dismissIdleInteraction(expectedGeneration: lifetime.generation, isBusy: false)
        self.deadline = nil
        return true
    }
}
