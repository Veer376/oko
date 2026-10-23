import AppKit
import SwiftUI
import MVCIslandCore

/// Owns the visual transition only. Agent state, action availability and
/// notification expiry remain exclusively owned by MVCIslandCore.
///
/// The first event can arrive before DynamicNotchKit has created its window.
/// A short, cancellable reveal ensures both compact wings have one rendered
/// starting frame, rather than mounting immediately at full attention width.
@MainActor
final class CompactWingAnimationState: ObservableObject {
    @Published private(set) var expanded = false
    @Published private(set) var title = ""
    @Published private(set) var detail = ""
    @Published private(set) var severity: IslandNotificationSeverity = .progress

    private var pendingReveal: Task<Void, Never>?

    func update(from state: IslandViewState) {
        guard state.presentation == .attention else {
            pendingReveal?.cancel()
            pendingReveal = nil
            setExpanded(false)
            return
        }

        if let notification = state.attention {
            title = notification.title
            detail = notification.detail
            severity = notification.severity
        }

        guard !expanded, pendingReveal == nil else { return }
        pendingReveal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled else { return }
            self?.pendingReveal = nil
            self?.setExpanded(true)
        }
    }

    func stop() {
        pendingReveal?.cancel()
        pendingReveal = nil
        setExpanded(false)
    }

    private func setExpanded(_ next: Bool) {
        guard expanded != next else { return }
        let animation: Animation? = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? nil : .smooth(duration: 0.48, extraBounce: 0)
        withAnimation(animation) { expanded = next }
    }
}
