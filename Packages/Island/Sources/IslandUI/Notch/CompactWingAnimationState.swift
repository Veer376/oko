import AppKit
import SwiftUI
import IslandCore

/// Owns the visual transition only. Agent state, action availability and
/// notification expiry remain exclusively owned by IslandCore.
///
/// The first event can arrive before DynamicNotchKit has created its window.
/// A short, cancellable reveal ensures both compact wings have one rendered
/// starting frame, rather than mounting immediately at full attention width.
@MainActor
final class CompactWingAnimationState: ObservableObject {
    @Published private(set) var expanded = false
    @Published private(set) var content: CompactWingContent?
    var cue: IslandHeaderCue? { if case .cue(let value) = content { value } else { nil } }
    var activity: IslandLiveActivity? { if case .activity(let value) = content { value } else { nil } }
    var shoulderWidth: CGFloat { content?.shoulderWidth ?? CompactWingMotion.liveWidth }
    /// The native adapter changes its clipping width in this same transaction.
    /// Cue expiry must not remove the hosted wing before this transition ends.
    var expansionChanged: (@MainActor (Bool) -> Void)?
    var title: String { cue?.title ?? activity?.title ?? "" }
    var detail: String { cue?.detail ?? "" }
    var severity: IslandNotificationSeverity { cue?.severity ?? .progress }

    private var pendingReveal: Task<Void, Never>?
    private var generation: UInt64 = 0

    func update(from state: IslandViewState, deferInitialReveal: Bool = true) {
        let next = CompactWingContent(state)
        if let next, content != next { content = next }
        guard state.presentation != .hidden, state.presentation != .details, next != nil else {
            cancelReveal()
            setExpanded(false)
            return
        }

        // The window can be created before its first rendered starting frame.
        // A repeated snapshot must not bypass the already scheduled staging.
        guard !expanded, pendingReveal == nil else { return }
        if !deferInitialReveal {
            setExpanded(true)
            return
        }
        generation &+= 1
        let token = generation
        pendingReveal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
            guard let self, !Task.isCancelled, generation == token else { return }
            pendingReveal = nil
            setExpanded(true)
        }
    }

    func stop() {
        cancelReveal()
        content = nil
        setExpanded(false)
    }

    private func cancelReveal() {
        generation &+= 1
        pendingReveal?.cancel()
        pendingReveal = nil
    }

    private func setExpanded(_ next: Bool) {
        guard expanded != next else { return }
        let animation = CompactWingMotion.shape(
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, opening: next)
        withAnimation(animation) {
            expanded = next
            expansionChanged?(next)
        }
    }
}

/// The two compact presentations share one owner and one pair of shoulders.
/// Outgoing content survives a close; application state remains authoritative.
enum CompactWingContent: Equatable {
    case cue(IslandHeaderCue)
    case activity(IslandLiveActivity)
    /// Nothing else is happening: the eyes stay beside the answer line until it leaves.
    case line(String)

    init?(_ state: IslandViewState) {
        if let cue = state.headerCue { self = .cue(cue) }
        else if let activity = state.liveActivity { self = .activity(activity) }
        else if let line = state.compactAnswerLine { self = .line(line) }
        else { return nil }
    }
    var shoulderWidth: CGFloat {
        switch self {
        case .cue(let cue): CompactWingMotion.shoulderWidth(for: cue)
        case .activity, .line: CompactWingMotion.liveWidth
        }
    }
}
