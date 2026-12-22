import AppKit
import SwiftUI
import DynamicNotchKit
import IslandCore

/// Owns only island windows, timers and pointer observation. The host owns the
/// conversation window and all execution. start/stop are generation fenced.
@MainActor
public final class IslandController: ObservableObject {
    @Published public private(set) var state: IslandViewState
    @Published public var gradientAudioBars = true
    let requestContent: @MainActor (String) -> AnyView
    let responseContent: @MainActor (String) -> AnyView
    let composerContent: @MainActor (IslandController) -> AnyView
    let commandContent: (@MainActor (IslandController, CGFloat) -> AnyView)?
    let onReaderLayout: @MainActor (IslandReaderLayoutObservation) -> Void
    @Published public private(set) var commandQuery: String?
    @Published public private(set) var commandIndex = 0
    @Published private(set) var readerViewportHeight: CGFloat = IslandLayout.minimumReaderHeight
    private var readerLayout = IslandReadingLayout()
    private enum EditorFocus { case composer, request(String) }
    private var editorFocus: EditorFocus?
    private var pendingComposerFocus = false
    public var commands: [IslandCommand] { commandQuery.map(IslandCommand.matching) ?? [] }
    public var selectedCommand: IslandCommand? { commands.indices.contains(commandIndex) ? commands[commandIndex] : nil }
    public func setCommandText(_ text: String) {
        let query = text.hasPrefix("/") ? String(text.dropFirst()) : nil
        guard commandQuery != query else { return }
        commandQuery = query; commandIndex = 0
        if query == nil { measureReader(readerLayout.natural) }
    }
    public func selectCommand(_ index: Int) { commandIndex = min(max(0, index), max(0, commands.count - 1)) }
    public func moveCommand(_ delta: Int) { selectCommand(commandIndex + delta) }
    public func runSelectedCommand() { if let selectedCommand { runCommand(selectedCommand) } }
    func runCommand(_ command: IslandCommand) {
        guard let action = command.action(for: state.snapshot) else { return }
        dispatch(.interaction(.actionSelected(.clearNotchCommand)))
        setCommandText("")
        dispatch(.interaction(.actionSelected(action)))
    }
    func measureReader(_ height: CGFloat) {
        readerLayout.measure(height, cap: readingHeight,
            preserve: state.presentation == .details || state.snapshot.phase.isActive,
            commanding: commandQuery != nil)
        if readerViewportHeight != readerLayout.held {
            readerViewportHeight = readerLayout.held; readerContentHeightChanged()
        }
    }
    var readingHeight: CGFloat {
        // The backing window stays fixed through morphs. Budget for a full-height
        // editor so typing cannot squeeze the conversation out of the surface.
        max(IslandLayout.minimumReaderHeight, min(IslandLayout.maximumReaderHeight,
            ((selectedScreen ?? NSScreen.main)?.frame.height ?? 832) * IslandLayout.backingHeightFraction
                - IslandLayout.composerMaximumHeight - 96))
    }
    func readerContentHeightChanged() {
        // Physical-notch geometry is measured inside the fixed native host.
        // The notchless panel owns an intrinsic outer frame and must remeasure
        // after a shared request form settles its asynchronous content height.
        if state.displayKind == .notchless && state.presentation == .details { requestRender() }
    }
    @Published var onboardingCard: AnyView?
    @Published private(set) var setupDownload: IslandSetupDownload?
    /// What setup waits for outside its card, as the host last reported it.
    private var setupWait: IslandLiveActivity?
    /// The setup card's cross: the host ends what cannot run folded, then calls `putSetupAway()`.
    var laterOnboarding: (() -> Void)?
    public func presentOnboarding(_ card: AnyView?, later: (() -> Void)? = nil) {
        if card == nil {
            notch?.setRequestKeyboardFocus(false); floating?.setRequestKeyboardFocus(false)
        }
        onboardingCard = card
        laterOnboarding = later
        if card == nil { setupDownload = nil; setupWait = nil }
        dispatch(.interaction(.setupChanged(hostSetupMode)))
        requestRender()
    }
    /// The host's view of setup: the voice download's line, and what setup waits for
    /// outside its card. With nothing to wait for, the card asks and stays open.
    public func updateOnboarding(download: IslandSetupDownload?, waiting: IslandLiveActivity?) {
        setupDownload = download; setupWait = waiting
        guard onboardingCard != nil else { return }
        dispatch(.interaction(.setupChanged(hostSetupMode)))
    }
    private var hostSetupMode: IslandSetupMode {
        guard onboardingCard != nil else { return .none }
        return setupWait.map(IslandSetupMode.waiting) ?? .required
    }
    /// Hover is read first, so a click is never mistaken for a press without the pointer.
    func openCompactSurface() {
        reconcilePointer()
        dispatch(.interaction(.compactSelected))
    }
    /// Folds the open setup card into the notch until the person comes back to it.
    public func putSetupAway() {
        guard onboardingCard != nil else { return }
        dispatch(.interaction(.setupPutAway))
    }
    /// Brings a folded setup card back: ⌃Space, or a shortcut setup refuses.
    public func openSetupCard() {
        guard onboardingCard != nil, state.presentation != .details else { return }
        openCompactSurface()
    }
    public func toggleDetails(focusComposer: Bool = true) {
        if state.presentation == .details {
            collapseDetails()
        } else {
            expandDetails(focusComposer: focusComposer)
        }
    }
    public func expandDetails(focusComposer: Bool = true) {
        let wasDetails = state.presentation == .details
        pendingComposerFocus = focusComposer
        dispatch(.interaction(.expandDetails))
        if wasDetails && focusComposer && state.presentation == .details {
            pendingComposerFocus = false
            focusComposerEditor()
        }
    }
    public func collapseDetails() {
        pendingComposerFocus = false
        dispatch(.interaction(.collapseDetails))
    }
    private let source: any IslandAgentEventSource
    private let action: @MainActor (IslandHostAction) -> Void
    private let onCopyDraft: @MainActor (String) -> Bool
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
    private var selectedGeometry: DisplayGeometry?
    private var approachFrame: CGRect?
    private var notch: NotchSurface?
    private var floating: FloatingEventSurface?

    public init(eventSource: any IslandAgentEventSource, timing: IslandTiming = .init(),
                requestContent: @escaping @MainActor (String) -> AnyView = { _ in AnyView(EmptyView()) },
                responseContent: @escaping @MainActor (String) -> AnyView = { AnyView(Text($0).font(.system(size: 13)).textSelection(.enabled)) },
                composerContent: @escaping @MainActor (IslandController) -> AnyView = { _ in AnyView(EmptyView()) },
                commandContent: (@MainActor (IslandController, CGFloat) -> AnyView)? = nil,
                onReaderLayout: @escaping @MainActor (IslandReaderLayoutObservation) -> Void = { _ in },
                copyDraft: @escaping @MainActor (String) -> Bool = { _ in false },
                action: @escaping @MainActor (IslandHostAction) -> Void) {
        self.requestContent = requestContent
        self.composerContent = composerContent
        self.commandContent = commandContent
        self.onReaderLayout = onReaderLayout
        self.onCopyDraft = copyDraft
        source = eventSource; self.timing = timing; self.action = action; self.responseContent = responseContent
        state = .init(displayKind: IslandDisplayClassifier.kind(on: IslandDisplayClassifier.preferredScreen()))
    }
    func copyDraft(messageID: String) -> Bool {
        guard running else { return false }
        let action = IslandHostAction.copyDraft(messageID: messageID)
        let transition = reduce(state: state, input: .interaction(.actionSelected(action)), timing: timing)
        guard transition.effects.contains(.hostAction(action)) else { return false }
        return onCopyDraft(messageID)
    }
    func focusCanvas(id: String) {
        dispatch(.interaction(.actionSelected(.focusCanvas(id: id))))
    }
    public func start(observeDesktop: Bool = true) {
        guard !running else { return }
        running = true; native = observeDesktop; lifecycle &+= 1
        let generation = lifecycle
        if observeDesktop {
            selectedScreen = IslandDisplayClassifier.preferredScreen()
            selectedGeometry = selectedScreen.map(DisplayGeometry.init(screen:))
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.running, self.lifecycle == generation else { return }
                    self.displaysChanged()
                }
            }
            let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseUp, .leftMouseDown, .rightMouseDown]
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated {
                    if event.type == .leftMouseDown || event.type == .rightMouseDown {
                        self?.handleOutsideClickIfNeeded()
                        self?.handleSetupCardClickIfNeeded()
                    }
                    self?.reconcilePointer()
                }
                return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated {
                    if event.type == .leftMouseDown || event.type == .rightMouseDown {
                        self?.handleOutsideClickIfNeeded()
                    }
                    self?.reconcilePointer()
                }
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
        running = false; onboardingCard = nil; setupDownload = nil; setupWait = nil; laterOnboarding = nil; lifecycle &+= 1; approachFrame = nil
        sourceTask?.cancel(); sourceTask = nil; renderTask?.cancel(); renderTask = nil
        timers.values.forEach { $0.cancel() }; timers.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }; screenObserver = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }; globalMonitor = nil
        notch?.stop(); notch = nil; floating?.dismiss(); floating = nil; selectedScreen = nil; selectedGeometry = nil
        state = .init(displayKind: state.displayKind)
        editorFocus = nil; commandQuery = nil; readerLayout = .init(); readerViewportHeight = IslandLayout.minimumReaderHeight
    }
    public func dispatch(_ input: IslandInput) {
        guard running else { return }
        let before = state
        if case .interaction(.pointerEntered) = input, state.presentation != .details { approachFrame = hoverFrame ?? visibleFrame }
        let transition = reduce(state: state, input: input, timing: timing)
        if transition.state != state { state = transition.state }
        let leftReader = before.presentation == .details && state.presentation != .details
        let changedConversation = before.snapshot.conversationID != state.snapshot.conversationID
        let retiredRequest: Bool
        if case .request(let id) = editorFocus { retiredRequest = id != state.snapshot.requestPrompt?.id }
        else { retiredRequest = false }
        if retiredRequest || leftReader || changedConversation {
            notch?.setRequestKeyboardFocus(false); floating?.setRequestKeyboardFocus(false)
            editorFocus = nil
        }
        if changedConversation {
            // Explicit navigation resets scroll identity, but a hovered notch
            // still keeps its composer under the pointer until the user leaves.
            commandQuery = nil
            measureReader(IslandLayout.minimumReaderHeight)
        } else if state.presentation != .details && !state.snapshot.phase.isActive {
            readerLayout.settle(cap: readingHeight); readerViewportHeight = readerLayout.held
        }
        notch?.update(state)
        if !state.hovered && state.presentation != .details { approachFrame = nil }
        let valid = Set([state.attentionToken, state.dwellToken, state.exitToken, state.setupToken, state.answerLineToken].compactMap { $0 })
        for id in Array(timers.keys) where !valid.contains(id) { timers.removeValue(forKey: id)?.cancel() }
        for effect in transition.effects { execute(effect) }
        if before.presentation != state.presentation || before.snapshot.canStop != state.snapshot.canStop ||
            (state.displayKind == .notchless && (before.headerCue != state.headerCue || before.liveActivity != state.liveActivity || before.snapshot.title != state.snapshot.title || before.snapshot.detail != state.snapshot.detail || before.snapshot.responsePreview != state.snapshot.responsePreview || before.compactAnswerLine != state.compactAnswerLine)) { requestRender() }
    }
    private func execute(_ effect: IslandEffect) {
        switch effect {
        case .hostAction(let selected): action(selected)
        case .attentionExpiry(let token, let after): schedule(token, after, .attentionDeadlineReached(token: token))
        case .hoverExpansion(let token, let after): schedule(token, after, .hoverDwellDeadlineReached(token: token))
        case .hoverCollapse(let token, let after): schedule(token, after, .hoverGraceDeadlineReached(token: token))
        case .setupTuck(let token, let after): schedule(token, after, .setupTuckDeadlineReached(token: token))
        case .answerLineExpiry(let token, let after): schedule(token, after, .answerLineDeadlineReached(token: token))
        }
    }
    private func schedule(_ token: UInt64, _ delay: Duration, _ event: IslandInteraction) {
        let generation = lifecycle
        timers[token] = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, self.running, self.lifecycle == generation else { return }
            self.timers.removeValue(forKey: token)
            if case .hoverGraceDeadlineReached = event { self.reconcilePointer() }
            if case .setupTuckDeadlineReached = event { self.reconcilePointer() }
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
            if self.pendingComposerFocus && self.state.presentation == .details {
                self.pendingComposerFocus = false
                self.focusComposerEditor()
            }
            self.reconcilePointer()
        }
    }
    private func displaysChanged() {
        let nextScreen = IslandDisplayClassifier.preferredScreen()
        let nextGeometry = nextScreen.map(DisplayGeometry.init(screen:))
        let nextKind = IslandDisplayClassifier.kind(on: nextScreen)
        let surfaceReady = nextKind == .physicalNotch ? notch != nil : floating != nil
        if nextKind == state.displayKind, nextGeometry == selectedGeometry, surfaceReady {
            selectedScreen = nextScreen
            return
        }
        approachFrame = nil
        notch?.stop(); notch = nil; floating?.dismiss(); floating = nil
        selectedScreen = nextScreen
        selectedGeometry = nextGeometry
        dispatch(.interaction(.displayChanged(nextKind)))
        requestRender()
    }
    func reconcilePointer() {
        guard native, running else { return }
        let point = NSEvent.mouseLocation, expanded = state.presentation == .details
        let frame = expanded ? visibleFrame : hoverFrame
        notch?.updatePointerLocation(point)
        // A burst can be wider than the expanded card. Retain its measured
        // entry area until the pointer reaches the card, avoiding hover loops.
        if expanded && IslandHoverRegion.contains(point, visibleFrame: frame, expanded: true) { approachFrame = nil }
        let inside = IslandHoverRegion.contains(point, visibleFrame: frame, expanded: expanded, approachFrame: approachFrame)
        if inside != state.hovered { dispatch(.interaction(inside ? .pointerEntered : .pointerExited)) }
    }
    /// A click in a peeked, put-away setup card makes its question the person's again.
    /// The cross's own click arrives here first, then puts the card away.
    private func handleSetupCardClickIfNeeded() {
        guard native, running, state.setupPutAway, state.presentation == .details,
              let frame = visibleFrame, frame.contains(NSEvent.mouseLocation) else { return }
        dispatch(.interaction(.compactSelected))
    }
    private func handleOutsideClickIfNeeded() {
        guard native, running, state.presentation == .details, onboardingCard == nil else { return }
        let point = NSEvent.mouseLocation
        if let frame = visibleFrame, !frame.contains(point) {
            collapseDetails()
        }
    }
    public func focusRequestEditor(requestID: String) {
        guard (state.presentation == .details || onboardingCard != nil), state.snapshot.requestPrompt?.id == requestID else { return }
        editorFocus = .request(requestID)
        notch?.setRequestKeyboardFocus(true)
        floating?.setRequestKeyboardFocus(true)
    }
    /// The setup card takes the keyboard while it shows a field, and gives it back after.
    public func focusOnboardingEditor(_ focused: Bool = true) {
        guard onboardingCard != nil else { return }
        notch?.setRequestKeyboardFocus(focused); floating?.setRequestKeyboardFocus(focused)
    }
    public func focusComposerEditor() {
        guard state.presentation == .details else { return }
        editorFocus = .composer
        notch?.setRequestKeyboardFocus(true); floating?.setRequestKeyboardFocus(true)
    }
    public var visibleFrame: CGRect? { state.displayKind == .physicalNotch ? notch?.visibleFrame : floating?.visibleFrame }
    private var hoverFrame: CGRect? { state.displayKind == .physicalNotch ? notch?.hoverFrame : floating?.hoverFrame }
    public var pendingTimerCount: Int { timers.count }
}
