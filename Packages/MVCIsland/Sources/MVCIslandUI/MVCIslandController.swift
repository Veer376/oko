import AppKit
import SwiftUI
import MVCIslandCore

/// Owns only island windows, timers and pointer observation. The host owns the
/// conversation window and all execution. start/stop are generation fenced.
@MainActor
public final class MVCIslandController: ObservableObject {
    @Published public private(set) var state: IslandViewState
    @Published private(set) var readingExpanded = false
    let requestContent: @MainActor (String) -> AnyView
    let responseContent: @MainActor (String) -> AnyView
    var readingHeight: CGFloat {
        // DynamicNotchKit keeps a fixed half-screen backing view. Reserve the
        // camera/header, margins and shell inset inside that stable envelope.
        max(80, min(340, ((selectedScreen ?? NSScreen.main)?.frame.height ?? 832) / 2 - 88))
    }
    func setReadingExpanded(_ expanded: Bool) {
        guard readingExpanded != expanded else { return }
        let motion: Animation? = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? nil : .smooth(duration: 0.32, extraBounce: 0)
        withAnimation(motion) { readingExpanded = expanded }
        if state.displayKind == .notchless { requestRender() }
    }
    func readerContentHeightChanged() {
        // Physical-notch geometry is measured inside the fixed native host.
        // The notchless panel owns an intrinsic outer frame and must remeasure
        // after a shared request form settles its asynchronous content height.
        if state.displayKind == .notchless && state.presentation == .details { requestRender() }
    }
    private let source: any IslandAgentEventSource
    private let action: @MainActor (IslandHostAction) -> Void
    private let timing: IslandTiming
    private var sourceTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var timers: [UInt64: Task<Void, Never>] = [:]
    private var screenObserver: NSObjectProtocol?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var lifecycle: UInt64 = 0
    private var running = false
    private var native = true
    private var selectedScreen: NSScreen?
    private var approachFrame: CGRect?
    private var notch: NotchSurface?
    private var floating: FloatingEventSurface?

    public init(eventSource: any IslandAgentEventSource, timing: IslandTiming = .init(),
                requestContent: @escaping @MainActor (String) -> AnyView = { _ in AnyView(EmptyView()) },
                responseContent: @escaping @MainActor (String) -> AnyView = { AnyView(Text($0).font(.system(size: 13))) }, action: @escaping @MainActor (IslandHostAction) -> Void) {
        self.requestContent = requestContent
        source = eventSource; self.timing = timing; self.action = action; self.responseContent = responseContent
        state = .init(displayKind: IslandDisplayClassifier.kind(on: IslandDisplayClassifier.preferredScreen()))
    }
    public func start(observeDesktop: Bool = true) {
        guard !running else { return }
        running = true; native = observeDesktop; lifecycle &+= 1
        let generation = lifecycle
        if observeDesktop {
            selectedScreen = IslandDisplayClassifier.preferredScreen()
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.running, self.lifecycle == generation else { return }
                    self.displaysChanged()
                }
            }
            let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseUp]
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated { self?.reconcilePointer() }; return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconcilePointer() }
            }
        }
        sourceTask = Task { [weak self, source] in
            for await event in source.makeEvents() {
                guard !Task.isCancelled, let self, self.running, self.lifecycle == generation else { break }
                self.dispatch(.agent(event))
            }
        }
        dispatch(.interaction(.displayChanged(IslandDisplayClassifier.kind(on: selectedScreen))))
        requestRender()
    }
    public func stop() {
        running = false; lifecycle &+= 1; approachFrame = nil; readingExpanded = false
        sourceTask?.cancel(); sourceTask = nil; renderTask?.cancel(); renderTask = nil
        timers.values.forEach { $0.cancel() }; timers.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }; screenObserver = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }; globalMonitor = nil
        notch?.stop(); notch = nil; floating?.dismiss(); floating = nil; selectedScreen = nil
        state = .init(displayKind: state.displayKind)
    }
    public func dispatch(_ input: IslandInput) {
        guard running else { return }
        let before = state
        if case .interaction(.pointerEntered) = input, state.presentation != .details { approachFrame = visibleFrame }
        let transition = reduce(state: state, input: input, timing: timing)
        if transition.state != state { state = transition.state }
        if before.snapshot.id != state.snapshot.id || (before.presentation == .details && state.presentation != .details) { readingExpanded = false }
        if before.snapshot.requestPrompt?.id != state.snapshot.requestPrompt?.id ||
            (before.presentation == .details && state.presentation != .details) {
            notch?.setRequestKeyboardFocus(false); floating?.setRequestKeyboardFocus(false)
        }
        notch?.update(state)
        if !state.hovered && state.presentation != .details { approachFrame = nil }
        let valid = Set([state.attentionToken, state.dwellToken, state.exitToken].compactMap { $0 })
        for id in Array(timers.keys) where !valid.contains(id) { timers.removeValue(forKey: id)?.cancel() }
        for effect in transition.effects { execute(effect) }
        if before.presentation != state.presentation || before.snapshot.canStop != state.snapshot.canStop ||
            (state.displayKind == .notchless && (before.headerCue != state.headerCue || before.liveActivity != state.liveActivity || before.snapshot.title != state.snapshot.title || before.snapshot.detail != state.snapshot.detail || before.snapshot.responsePreview != state.snapshot.responsePreview)) { requestRender() }
    }
    private func execute(_ effect: IslandEffect) {
        switch effect {
        case .hostAction(let selected): action(selected)
        case .attentionExpiry(let token, let after): schedule(token, after, .attentionDeadlineReached(token: token))
        case .hoverExpansion(let token, let after): schedule(token, after, .hoverDwellDeadlineReached(token: token))
        case .hoverCollapse(let token, let after): schedule(token, after, .hoverGraceDeadlineReached(token: token))
        }
    }
    private func schedule(_ token: UInt64, _ delay: Duration, _ event: IslandInteraction) {
        let generation = lifecycle
        timers[token] = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, self.running, self.lifecycle == generation else { return }
            self.timers.removeValue(forKey: token)
            if case .hoverGraceDeadlineReached = event { self.reconcilePointer() }
            self.dispatch(.interaction(event))
        }
    }
    private func requestRender() {
        guard running, native else { return }
        renderTask?.cancel()
        let generation = lifecycle
        renderTask = Task { [weak self] in
            guard let self, self.running, !Task.isCancelled, self.lifecycle == generation, let screen = self.selectedScreen else { return }
            if self.state.displayKind == .physicalNotch {
                self.floating?.hide()
                if self.notch == nil { self.notch = NotchSurface(controller: self) }
                await self.notch?.display(self.state, on: screen)
            } else {
                self.notch?.stop(); self.notch = nil
                if self.floating == nil { self.floating = FloatingEventSurface(controller: self) }
                self.floating?.display(self.state.presentation, on: screen)
            }
            guard self.running, self.lifecycle == generation, !Task.isCancelled else { return }
            self.reconcilePointer()
        }
    }
    private func displaysChanged() {
        approachFrame = nil
        notch?.stop(); notch = nil; floating?.dismiss(); floating = nil
        selectedScreen = IslandDisplayClassifier.preferredScreen()
        dispatch(.interaction(.displayChanged(IslandDisplayClassifier.kind(on: selectedScreen))))
        requestRender()
    }
    func reconcilePointer() {
        guard native, running else { return }
        let frame = state.displayKind == .physicalNotch ? notch?.visibleFrame : floating?.visibleFrame
        let point = NSEvent.mouseLocation, expanded = state.presentation == .details
        notch?.updatePointerLocation(point)
        // A burst can be wider than the expanded card. Retain its measured
        // entry area until the pointer reaches the card, avoiding hover loops.
        if expanded && IslandHoverRegion.contains(point, visibleFrame: frame, expanded: true) { approachFrame = nil }
        let inside = IslandHoverRegion.contains(point, visibleFrame: frame, expanded: expanded, approachFrame: approachFrame)
        if inside != state.hovered { dispatch(.interaction(inside ? .pointerEntered : .pointerExited)) }
    }
    public func focusRequestEditor(requestID: String) {
        guard state.presentation == .details, state.snapshot.requestPrompt?.id == requestID else { return }
        notch?.setRequestKeyboardFocus(true)
        floating?.setRequestKeyboardFocus(true)
    }
    public var visibleFrame: CGRect? { state.displayKind == .physicalNotch ? notch?.visibleFrame : floating?.visibleFrame }
    public var pendingTimerCount: Int { timers.count }
}
