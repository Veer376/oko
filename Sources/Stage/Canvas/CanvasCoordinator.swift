// File: CanvasCoordinator.swift
// Manages native canvas presentation in Oko: owns the warm locked-down WKWebView + CanvasPanel,
// places canvases beside the user's active work window (preserving user-dragged position),
// manages auto-fade & idle teardown, handles interruptions without losing already-shown canvases,
// and emits privacy-safe diagnostics.

import AppKit
import Foundation
import QuartzCore

/// User-selected canvas surface material (applied via `data-canvas-style` on the stage root).
enum CanvasStyle: String, CaseIterable, Identifiable, Sendable {
    case glass
    case paper
    case glassPaper = "glass-paper"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .glass: "Glass"
        case .paper: "Paper"
        case .glassPaper: "Glass + Paper"
        }
    }
    /// Attribute value written to `data-canvas-style` on the stage root; `nil` removes the attribute (Glass).
    var webAttributeValue: String? {
        self == .glass ? nil : rawValue
    }
    var usesNativeBackdrop: Bool {
        self != .paper
    }
    var cornerRadius: CGFloat {
        switch self {
        case .glass: 22
        case .paper: 12
        case .glassPaper: 20
        }
    }
}

/// One canvas statement released by `StagePacer` on the voice/reading beat clock.
struct ReleasedCanvasStatement: Equatable, Sendable {
    let index: Int
    let beat: Int
    let actionName: String
    let rawText: String
    let canvasID: String?
    let keep: Bool?
    let title: String?

    init(index: Int, beat: Int, actionName: String, rawText: String, canvasID: String?, keep: Bool?, title: String? = nil) {
        self.index = index
        self.beat = beat
        self.actionName = actionName
        self.rawText = rawText
        self.canvasID = canvasID
        self.keep = keep
        self.title = title
    }
}

/// Compact summary of one currently open canvas, included in the agent's runtime context
/// so follow-up turns know what is already on screen without duplicating canvases.
struct OpenCanvasSummary: Equatable, Sendable {
    let id: String
    let title: String
    let x: Int
    let y: Int
    let w: Int
    let h: Int
    let collapsed: Bool
}

/// Protocol boundary so `StageCoordinator` and `CanvasCoordinator` lifecycle can be unit-tested
/// deterministically without spawning a live `WKWebView`.
@MainActor
protocol CanvasPresenting: AnyObject {
    var onSoundCue: ((ShortcutSoundPlayer.Cue) -> Void)? { get set }
    var openCanvases: [OpenCanvasSummary] { get }
    var onCanvasDismissed: ((String) -> Void)? { get set }
    /// A person pressed a control on a canvas that asks Oko something or opens a link.
    var onCanvasUserRequest: ((CanvasUserRequest) -> Void)? { get set }
    func applyCanvasStatement(_ statement: ReleasedCanvasStatement)
    /// A new answer began and counts its beats from 0 again; a canvas starts its marks afresh.
    func answerStarted()
    /// The voice reached `beat`; marks drawn on a canvas dim as it moves on.
    func beatStarted(_ beat: Int)
    /// The sentence being spoken changed (nil: none). A canvas lights what that sentence brought.
    func spokenBeatChanged(_ beat: Int?)
    func allowRemoteMediaURLs(from text: String)
    /// The display the model's screen picture shows (nil: none). A canvas arrow to a screen point lands on it.
    func setScreen(_ signature: DisplaySignature?)
    func setStyle(_ style: CanvasStyle)
    func focusCanvas(id: String)
    func turnCompleted()
    func interrupt()
    func dismissAll()
}

extension CanvasPresenting {
    func answerStarted() {}
    func beatStarted(_ beat: Int) {}
    func spokenBeatChanged(_ beat: Int?) {}
    func allowRemoteMediaURLs(from text: String) {}
    func setScreen(_ signature: DisplaySignature?) {}
    var openCanvases: [OpenCanvasSummary] { [] }
    func focusCanvas(id: String) {}
    var onSoundCue: ((ShortcutSoundPlayer.Cue) -> Void)? {
        get { nil }
        set {}
    }
    var onCanvasDismissed: ((String) -> Void)? {
        get { nil }
        set {}
    }
    var onCanvasUserRequest: ((CanvasUserRequest) -> Void)? {
        get { nil }
        set {}
    }
}

/// Abstracts the underlying canvas renderer surface so `CanvasCoordinator` can be tested offline.
@MainActor
protocol CanvasWebSurface: AnyObject {
    var latestLayout: CanvasLayout? { get }
    var onLayout: ((CanvasLayout) -> Void)? { get set }
    var onPolicyBlocked: ((String, String) -> Void)? { get set }
    var onWebContentTerminated: (() -> Void)? { get set }
    var onCanvasDismissed: ((String) -> Void)? { get set }
    var onUserInteraction: (() -> Void)? { get set }
    var onUserRequest: ((CanvasUserRequest) -> Void)? { get set }
    var onUserRequestRefused: ((CanvasUserRequest.Refusal) -> Void)? { get set }
    func allowRemoteMediaURLs(from text: String)
    /// The display the model's screen picture shows (nil: none), so the page can place screen points.
    func setScreen(_ signature: DisplaySignature?)
    func apply(_ raw: String, index: Int, beat: Int) async throws -> CanvasApplied
    /// A new answer began: the page counts its beats from 0 again and takes the last answer's marks off.
    func answerStarted() async throws
    func setBeat(_ beat: Int) async throws
    /// Lights what the sentence `beat` brought; nil puts everything back at rest.
    func setSpokenBeat(_ beat: Int?) async throws
    func setStyle(_ style: CanvasStyle) async throws
    func reset() async throws
    func dismiss() async throws
    func turnCompleted()
    func interrupt()
    func showPanel()
    func hidePanel()
    func focusCanvas(id: String)
    func placePanel(width: Double, height: Double, canvases: [CGRect], workWindow: CGRect?)
    func close()
}

extension CanvasWebSurface {
    func setScreen(_ signature: DisplaySignature?) {}
    func answerStarted() async throws {}
    func setBeat(_ beat: Int) async throws {}
    func setSpokenBeat(_ beat: Int?) async throws {}
    func allowRemoteMediaURLs(from text: String) {}
    func dismiss() async throws { try await reset() }
    func turnCompleted() {}
    func interrupt() {}
    func focusCanvas(id: String) {}
    var onCanvasDismissed: ((String) -> Void)? {
        get { nil }
        set {}
    }
    var onUserInteraction: (() -> Void)? {
        get { nil }
        set {}
    }
    var onUserRequest: ((CanvasUserRequest) -> Void)? {
        get { nil }
        set {}
    }
    var onUserRequestRefused: ((CanvasUserRequest.Refusal) -> Void)? {
        get { nil }
        set {}
    }
}

/// Production `CanvasWebSurface` backed by `CanvasWebView` + `CanvasPanel`.
@MainActor
final class LiveCanvasWebSurface: CanvasWebSurface {
    private let web: CanvasWebView
    private let panel: CanvasPanel
    private var lastViewportFrame: CGRect = .zero
    private var screenSignature: DisplaySignature?
    private var screenObserver: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?

    var latestLayout: CanvasLayout? { web.latestLayout }
    var onLayout: ((CanvasLayout) -> Void)? {
        get { web.onLayout }
        set { web.onLayout = newValue }
    }
    var onPolicyBlocked: ((String, String) -> Void)? {
        get { web.onPolicyBlocked }
        set { web.onPolicyBlocked = newValue }
    }
    var onWebContentTerminated: (() -> Void)? {
        get { web.onWebContentTerminated }
        set { web.onWebContentTerminated = newValue }
    }
    var onCanvasDismissed: ((String) -> Void)? {
        get { web.onCanvasDismissed }
        set { web.onCanvasDismissed = newValue }
    }
    var onUserInteraction: (() -> Void)? {
        didSet {
            let cb = onUserInteraction
            panel.onUserInteraction = cb
            web.onUserInteraction = cb.map { fn in { _ in fn() } }
        }
    }
    var onUserRequest: ((CanvasUserRequest) -> Void)? {
        get { web.onUserRequest }
        set { web.onUserRequest = newValue }
    }
    var onUserRequestRefused: ((CanvasUserRequest.Refusal) -> Void)? {
        get { web.onUserRequestRefused }
        set { web.onUserRequestRefused = newValue }
    }

    init(web: CanvasWebView, panel: CanvasPanel, style: CanvasStyle = .glass) {
        self.web = web
        self.panel = panel
        self.lastViewportFrame = panel.frame
        panel.setBackdropStyle(enabled: style.usesNativeBackdrop, cornerRadius: style.cornerRadius)
        panel.onCanvasMoved = { [weak web] id, x, y in
            web?.moveCanvas(id: id, x: Double(x), y: Double(y))
        }
        panel.onCanvasMoveEnded = { [weak web] id in
            web?.finishMove(id: id)
        }
        panel.onCanvasResized = { [weak web] id, x, y, width, height in
            web?.resizeCanvas(id: id, x: Double(x), y: Double(y), width: Double(width), height: Double(height))
        }
        panel.onCanvasResizeEnded = { [weak web] id in
            web?.finishResize(id: id)
        }
        panel.onCanvasFocused = { [weak web] id in
            web?.bringToFront(id: id)
        }
        panel.onCanvasToggleCollapse = { [weak web] id in
            web?.toggleCollapse(id: id)
        }
        panel.onCanvasClose = { [weak web] id in
            web?.closeCanvas(id: id)
        }
        panel.onCanvasHoverChanged = { [weak web] id, control in
            web?.setHover(canvasID: id, control: control?.rawValue)
        }
        panel.onCanvasPointerMoved = { [weak web] id, nx, ny in
            web?.setPointer(canvasID: id, nx: Double(nx), ny: Double(ny))
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncViewportIfNeeded(workWindow: CanvasCoordinator.frontmostWorkWindowFrame()) }
        }
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] app, _ in
            let isDark = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            Task { @MainActor [weak self] in
                try? await self?.web.setTheme(isDark ? "dark" : "light")
            }
        }
    }

    private func syncViewportIfNeeded(workWindow: CGRect?) {
        let screen = workWindow.flatMap { w in NSScreen.screens.first { $0.frame.intersects(w) } }
            ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 803)
        guard visible != lastViewportFrame else { return }
        lastViewportFrame = visible
        panel.placeFullscreen(in: visible)
        if screenSignature != nil { pushScreen() }
        let colX = CanvasPanel.columnTopLeft(size: CGSize(width: 422, height: 400), beside: workWindow, in: visible, margin: 24).x - visible.minX
        Task { @MainActor [weak self] in
            try? await self?.web.setViewport(width: Double(visible.width), height: Double(visible.height), columnX: Double(colX))
        }
    }

    func allowRemoteMediaURLs(from text: String) {
        web.allowRemoteMediaURLs(from: text)
    }

    func setScreen(_ signature: DisplaySignature?) {
        guard signature != screenSignature else { return }
        screenSignature = signature
        pushScreen()
    }

    /// Sends the page where the model's screen lies on it; the page covers `lastViewportFrame`.
    private func pushScreen() {
        let rect = screenSignature.flatMap { Self.screenRect(of: $0, onPageCovering: lastViewportFrame) }
        Task { @MainActor [weak self] in
            try? await self?.web.setScreen(rect)
        }
    }

    /// Where a display's `0...1000` square lies on a page covering `page` (AppKit points), in page
    /// points from the page's top-left. The page covers a visible frame, so the menu bar sits above it:
    ///
    ///     display (0, 0, 1512, 982), page = visible frame (0, 0, 1512, 949)  →  (0, −33, 1512, 982)
    ///     display on another screen                                       →  a rect off the page
    static func screenRect(of signature: DisplaySignature, onPageCovering page: CGRect) -> CGRect? {
        guard page.width > 0, page.height > 0,
              let topLeft = DisplayCoordinateMapper.map(normalizedX: 0, normalizedY: 0, signature: signature)?.appKitPoint,
              let bottomRight = DisplayCoordinateMapper.map(normalizedX: 1000, normalizedY: 1000, signature: signature)?.appKitPoint
        else { return nil }
        return CGRect(x: topLeft.x - page.minX, y: page.maxY - topLeft.y,
                      width: bottomRight.x - topLeft.x, height: topLeft.y - bottomRight.y)
    }

    func apply(_ raw: String, index: Int, beat: Int) async throws -> CanvasApplied {
        try await web.apply(raw, index: index, beat: beat)
    }

    func answerStarted() async throws {
        try await web.answerStarted()
    }

    func setBeat(_ beat: Int) async throws {
        try await web.setBeat(beat)
    }

    func setSpokenBeat(_ beat: Int?) async throws {
        try await web.setSpokenBeat(beat)
    }

    func setStyle(_ style: CanvasStyle) async throws {
        panel.setBackdropStyle(enabled: style.usesNativeBackdrop, cornerRadius: style.cornerRadius)
        try await web.setStyle(style)
    }

    func reset() async throws {
        try await web.reset()
    }

    func dismiss() async throws {
        try await web.dismiss()
    }

    func turnCompleted() {
        web.turnCompleted()
    }

    func interrupt() {
        web.interrupt()
    }

    func showPanel() {
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.followPointer()
    }

    func hidePanel() {
        panel.clearForHide()
        panel.orderOut(nil)
    }

    func focusCanvas(id: String) {
        web.bringToFront(id: id)
        showPanel()
    }

    func placePanel(width: Double, height: Double, canvases: [CGRect], workWindow: CGRect?) {
        syncViewportIfNeeded(workWindow: workWindow)
        if let layoutCanvases = web.latestLayout?.canvases {
            panel.setCanvasSlots(layoutCanvases.map { CanvasPanel.CanvasSlot(id: $0.id, rect: $0.rect) })
        } else {
            panel.setCanvases(canvases)
        }
    }

    func close() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        web.onLayout = nil
        web.onPolicyBlocked = nil
        web.onWebContentTerminated = nil
        web.onCanvasDismissed = nil
        web.onUserInteraction = nil
        web.onUserRequest = nil
        web.onUserRequestRefused = nil
        panel.onUserInteraction = nil
        panel.onCanvasMoved = nil
        panel.onCanvasMoveEnded = nil
        panel.onCanvasResized = nil
        panel.onCanvasResizeEnded = nil
        panel.onCanvasFocused = nil
        panel.onCanvasToggleCollapse = nil
        panel.onCanvasClose = nil
        panel.onCanvasHoverChanged = nil
        panel.onCanvasPointerMoved = nil
        panel.stopFollowingPointer()
        panel.clearForHide()
        panel.orderOut(nil)
        web.close()
        panel.contentView = nil
        panel.close()
    }
}

/// Coordinates native canvases inside Oko: lazy warm web view creation, statement queueing during
/// cold start, placement beside the active work window, post-turn auto-fade unless `keep: true` or
/// pinned, idle teardown, interruption handling, and metadata-only diagnostics.
@MainActor
final class CanvasCoordinator: CanvasPresenting {
    static let defaultFadeDelay: Double = 8.0
    static let defaultIdleTeardownDelay: Double = 60.0

    typealias SurfaceFactory = @MainActor () async throws -> any CanvasWebSurface
    typealias WorkWindowProvider = @MainActor () -> CGRect?

    private let clock: any StageClock
    private let diagnostics: DiagnosticStore?
    private let fadeDelay: Double
    private let idleTeardownDelay: Double
    private let surfaceFactory: SurfaceFactory
    private let workWindowProvider: WorkWindowProvider

    private var surface: (any CanvasWebSurface)?
    private var startupTask: Task<Void, Never>?
    /// What waits to reach the page, in the order it happened, so the page learns that a sentence
    /// started, then gets what it brought, then learns of the next one; a new answer starts after
    /// everything the last one brought, even what a silent answer's reading clock released late:
    ///
    ///     spokenBeat(0)  statement  statement  spokenBeat(1)  statement  spokenBeat(nil)
    ///     answerStarted  spokenBeat(0)  statement  …
    private enum PageUpdate {
        case statement(ReleasedCanvasStatement)
        case spokenBeat(Int?)
        case answerStarted

        var isStatement: Bool {
            if case .statement = self { return true }
            return false
        }
    }

    private var pendingUpdates: [PageUpdate] = []
    private var hasPendingStatements: Bool { pendingUpdates.contains(where: \.isStatement) }
    /// The sentence being spoken, and the last one queued for the page. They differ while no page
    /// exists to tell: a sentence that brings no canvas must not start one.
    private var spokenBeat: Int?
    private var queuedSpokenBeat: Int?
    private var pendingAllowedRemoteText: [String] = []
    private var screenSignature: DisplaySignature?
    private var isFlushing = false
    private var hasShownCanvas = false
    private var openCanvasIDs: Set<String> = []
    private var keepCanvasIDs: Set<String> = []
    private(set) var pinnedByUser = false
    private(set) var style: CanvasStyle
    var onSoundCue: ((ShortcutSoundPlayer.Cue) -> Void)?
    var onCanvasDismissed: ((String) -> Void)?
    var onCanvasUserRequest: ((CanvasUserRequest) -> Void)?

    var openCanvases: [OpenCanvasSummary] {
        guard hasShownCanvas, let layout = surface?.latestLayout, !layout.canvases.isEmpty else { return [] }
        let vw = max(1.0, layout.viewportWidth ?? layout.width)
        let vh = max(1.0, layout.viewportHeight ?? layout.height)
        return layout.canvases.map { c in
            let nx = min(1000, max(0, Int((c.x / vw * 1000.0).rounded())))
            let ny = min(1000, max(0, Int((c.y / vh * 1000.0).rounded())))
            return OpenCanvasSummary(
                id: c.id,
                title: (c.title?.isEmpty == false ? c.title! : c.id),
                x: nx,
                y: ny,
                w: max(0, Int(c.w.rounded())),
                h: max(0, Int(c.h.rounded())),
                collapsed: c.collapsed ?? false
            )
        }
    }

    private var fadeTimer: (any StageTimerToken)?
    private var idleTeardownTimer: (any StageTimerToken)?
    private var generation = 0

    init(
        clock: any StageClock = LiveStageClock(),
        diagnostics: DiagnosticStore? = .shared,
        initialStyle: CanvasStyle = .glass,
        fadeDelay: Double = CanvasCoordinator.defaultFadeDelay,
        idleTeardownDelay: Double = CanvasCoordinator.defaultIdleTeardownDelay,
        workWindowProvider: @escaping WorkWindowProvider = CanvasCoordinator.frontmostWorkWindowFrame,
        snapshotPathProvider: CanvasMediaStore.SnapshotPathProvider? = nil,
        surfaceFactory: SurfaceFactory? = nil
    ) {
        self.clock = clock
        self.diagnostics = diagnostics
        self.style = initialStyle
        self.fadeDelay = fadeDelay
        self.idleTeardownDelay = idleTeardownDelay
        self.workWindowProvider = workWindowProvider
        self.surfaceFactory = surfaceFactory ?? { try await Self.makeLiveSurface(style: initialStyle, snapshotPathProvider: snapshotPathProvider) }
    }

    func allowRemoteMediaURLs(from text: String) {
        if let surface {
            surface.allowRemoteMediaURLs(from: text)
        } else {
            pendingAllowedRemoteText.append(text)
        }
    }

    func setScreen(_ signature: DisplaySignature?) {
        screenSignature = signature
        surface?.setScreen(signature)
    }

    func setStyle(_ nextStyle: CanvasStyle) {
        style = nextStyle
        guard let surface else { return }
        Task { @MainActor in
            try? await surface.setStyle(nextStyle)
        }
    }

    func focusCanvas(id: String) {
        guard let surface else { return }
        cancelFadeTimer()
        cancelIdleTeardownTimer()
        surface.focusCanvas(id: id)
    }

    func applyCanvasStatement(_ statement: ReleasedCanvasStatement) {
        cancelFadeTimer()
        cancelIdleTeardownTimer()
        if statement.actionName == "canvas", let id = statement.canvasID, statement.keep == true {
            keepCanvasIDs.insert(id)
        }
        if statement.actionName == "canvas", let id = statement.canvasID, !openCanvasIDs.contains(id) {
            openCanvasIDs.insert(id)
            onSoundCue?(.canvasOpen)
        }
        queueSpokenBeatIfChanged()
        pendingUpdates.append(.statement(statement))
        ensureSurfaceAndFlush()
    }

    /// A new answer began. With no page up there is nothing to tell: a new page starts afresh.
    func answerStarted() {
        guard surface != nil || !pendingUpdates.isEmpty else { return }
        pendingUpdates.append(.answerStarted)
        flushPendingIfNeeded()
    }

    /// Lights what the sentence being spoken brought. With no page up the beat is only remembered;
    /// the first statement that needs a page takes it along.
    func spokenBeatChanged(_ beat: Int?) {
        spokenBeat = beat
        guard surface != nil || hasPendingStatements else { return }
        queueSpokenBeatIfChanged()
        flushPendingIfNeeded()
    }

    private func queueSpokenBeatIfChanged() {
        guard queuedSpokenBeat != spokenBeat else { return }
        queuedSpokenBeat = spokenBeat
        pendingUpdates.append(.spokenBeat(spokenBeat))
    }

    /// Tells shown canvases the voice has moved on. A beat that starts before any canvas is up needs no
    /// message: each statement carries its own beat, and the page never steps back.
    func beatStarted(_ beat: Int) {
        guard hasShownCanvas, let activeSurface = surface else { return }
        let currentGen = generation
        Task { [weak self] in
            guard self?.generation == currentGen else { return }
            try? await activeSurface.setBeat(beat)
        }
    }

    /// Called when the current turn's voice/answer finishes. Fades out non-kept canvases after `fadeDelay`.
    func turnCompleted() {
        guard hasShownCanvas || hasPendingStatements else { return }
        surface?.turnCompleted()
        guard keepCanvasIDs.isEmpty && !pinnedByUser else { return }
        scheduleAutoFade()
    }

    /// Called on PTT barge-in or Stop: drops statements not yet sent to the renderer while
    /// keeping already-shown canvases on screen until dismissed or replaced.
    func interrupt() {
        pendingUpdates.removeAll(where: \.isStatement)
        if hasShownCanvas { surface?.interrupt() }
    }

    func setPinned(_ pinned: Bool) {
        pinnedByUser = pinned
        if pinned {
            cancelFadeTimer()
            cancelIdleTeardownTimer()
        }
    }

    func dismissAll() {
        let hadOpen = hasShownCanvas || !openCanvasIDs.isEmpty
        generation += 1
        cancelFadeTimer()
        cancelIdleTeardownTimer()
        pendingUpdates.removeAll()
        queuedSpokenBeat = nil // a cleared page has nothing lit
        openCanvasIDs.removeAll()
        keepCanvasIDs.removeAll()
        pinnedByUser = false
        hasShownCanvas = false
        if hadOpen {
            onSoundCue?(.canvasClose)
        }
        guard let surface else { return }
        let currentGen = generation
        Task { @MainActor [weak self] in
            try? await surface.dismiss()
            guard let self, self.generation == currentGen else { return }
            surface.hidePanel()
            self.scheduleIdleTeardown()
        }
    }

    // MARK: - Surface lifecycle

    private func ensureSurfaceAndFlush() {
        if surface != nil {
            flushPendingIfNeeded()
            return
        }
        guard startupTask == nil else { return }
        let currentGen = generation
        let start = CACurrentMediaTime()
        startupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.startupTask = nil }
            do {
                let created = try await self.surfaceFactory()
                guard self.generation == currentGen else {
                    created.close()
                    return
                }
                self.attachSurface(created)
                if !self.pendingAllowedRemoteText.isEmpty {
                    for text in self.pendingAllowedRemoteText { created.allowRemoteMediaURLs(from: text) }
                    self.pendingAllowedRemoteText.removeAll()
                }
                try? await created.setStyle(self.style)
                let durationMS = Int(((CACurrentMediaTime() - start) * 1000).rounded())
                self.emitDiagnostic(
                    event: "canvasWebViewReady",
                    outcome: .completed,
                    action: nil,
                    beat: nil,
                    durationMS: durationMS,
                    issueCount: 0,
                    canvasCount: 0,
                    warm: false
                )
                self.flushPendingIfNeeded()
            } catch {
                self.pendingUpdates.removeAll()
                self.queuedSpokenBeat = nil
                self.emitDiagnostic(
                    event: "canvasWebViewReady",
                    outcome: .failed,
                    action: nil,
                    beat: nil,
                    durationMS: Int(((CACurrentMediaTime() - start) * 1000).rounded()),
                    issueCount: 1,
                    canvasCount: 0,
                    warm: false
                )
            }
        }
    }

    private func attachSurface(_ created: any CanvasWebSurface) {
        surface = created
        created.setScreen(screenSignature)
        created.onLayout = { [weak self] layout in
            guard let self, let surface = self.surface else { return }
            if layout.canvases.isEmpty {
                surface.hidePanel()
                self.hasShownCanvas = false
                self.pinnedByUser = false
                self.keepCanvasIDs.removeAll()
                self.scheduleIdleTeardown()
            } else {
                surface.placePanel(
                    width: layout.width,
                    height: layout.height,
                    canvases: layout.canvases.map(\.rect),
                    workWindow: self.workWindowProvider()
                )
                surface.showPanel()
                self.hasShownCanvas = true
            }
        }
        created.onCanvasDismissed = { [weak self] id in
            guard let self else { return }
            self.openCanvasIDs.remove(id)
            self.keepCanvasIDs.remove(id)
            self.onSoundCue?(.canvasClose)
            self.onCanvasDismissed?(id)
        }
        created.onUserInteraction = { [weak self] in
            self?.setPinned(true)
        }
        created.onUserRequest = { [weak self] request in
            self?.onCanvasUserRequest?(request)
        }
        created.onUserRequestRefused = { [weak self] _ in
            self?.emitDiagnostic(
                event: "canvasUserRequestRefused",
                outcome: .rejected,
                action: nil,
                beat: nil,
                durationMS: nil,
                issueCount: 1,
                canvasCount: self?.surface?.latestLayout?.canvases.count ?? 0,
                warm: true
            )
        }
        created.onPolicyBlocked = { [weak self] _, _ in
            self?.emitDiagnostic(
                event: "canvasPolicyBlocked",
                outcome: .rejected,
                action: nil,
                beat: nil,
                durationMS: nil,
                issueCount: 1,
                canvasCount: self?.surface?.latestLayout?.canvases.count ?? 0,
                warm: true
            )
        }
        created.onWebContentTerminated = { [weak self] in
            guard let self else { return }
            self.emitDiagnostic(
                event: "canvasWebViewTerminated",
                outcome: .failed,
                action: nil,
                beat: nil,
                durationMS: nil,
                issueCount: 1,
                canvasCount: 0,
                warm: true
            )
            self.teardownSurface()
        }
    }

    private func flushPendingIfNeeded() {
        guard !isFlushing, let surface, !pendingUpdates.isEmpty else { return }
        isFlushing = true
        let currentGen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isFlushing = false }
            while !self.pendingUpdates.isEmpty, self.generation == currentGen, let activeSurface = self.surface {
                let statement: ReleasedCanvasStatement
                switch self.pendingUpdates.removeFirst() {
                case .statement(let next):
                    statement = next
                case .spokenBeat(let beat):
                    try? await activeSurface.setSpokenBeat(beat)
                    continue
                case .answerStarted:
                    try? await activeSurface.answerStarted()
                    continue
                }
                do {
                    let applied = try await activeSurface.apply(statement.rawText, index: statement.index, beat: statement.beat)
                    let canvasCount = activeSurface.latestLayout?.canvases.count ?? (self.hasShownCanvas ? 1 : 0)
                    if statement.actionName == "canvas", canvasCount > 0 {
                        self.hasShownCanvas = true
                        activeSurface.showPanel()
                    }
                    self.emitDiagnostic(
                        event: "canvasStatementApplied",
                        outcome: applied.issues.isEmpty ? .completed : .incomplete,
                        action: CanvasDiagnostic.Action(rawValue: statement.actionName) ?? .other,
                        beat: statement.beat,
                        keep: statement.keep,
                        durationMS: Int(applied.ms.rounded()),
                        issueCount: applied.issues.count,
                        canvasCount: canvasCount,
                        warm: true
                    )
                } catch {
                    self.emitDiagnostic(
                        event: "canvasStatementApplied",
                        outcome: .failed,
                        action: CanvasDiagnostic.Action(rawValue: statement.actionName) ?? .other,
                        beat: statement.beat,
                        keep: statement.keep,
                        durationMS: nil,
                        issueCount: 1,
                        canvasCount: activeSurface.latestLayout?.canvases.count ?? 0,
                        warm: true
                    )
                }
            }
        }
    }

    private func scheduleAutoFade() {
        cancelFadeTimer()
        let currentGen = generation
        fadeTimer = clock.schedule(after: fadeDelay) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            guard self.keepCanvasIDs.isEmpty && !self.pinnedByUser else { return }
            self.dismissAll()
        }
    }

    private func scheduleIdleTeardown() {
        cancelIdleTeardownTimer()
        let currentGen = generation
        idleTeardownTimer = clock.schedule(after: idleTeardownDelay) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            guard !self.hasShownCanvas, self.pendingUpdates.isEmpty else { return }
            self.teardownSurface()
        }
    }

    private func teardownSurface() {
        cancelFadeTimer()
        cancelIdleTeardownTimer()
        startupTask?.cancel()
        startupTask = nil
        surface?.close()
        surface = nil
        queuedSpokenBeat = nil // a new page starts with nothing lit
        hasShownCanvas = false
        keepCanvasIDs.removeAll()
    }

    private func cancelFadeTimer() {
        fadeTimer?.cancel()
        fadeTimer = nil
    }

    private func cancelIdleTeardownTimer() {
        idleTeardownTimer?.cancel()
        idleTeardownTimer = nil
    }

    private func emitDiagnostic(
        event: String,
        outcome: DiagnosticOutcome,
        action: CanvasDiagnostic.Action?,
        beat: Int?,
        keep: Bool? = nil,
        durationMS: Int?,
        issueCount: Int,
        canvasCount: Int,
        warm: Bool
    ) {
        var details = DiagnosticDetails(outcome: outcome, durationMS: durationMS)
        details.canvas = CanvasDiagnostic(
            action: action,
            beat: beat,
            keep: keep,
            issueCount: issueCount,
            canvasCount: canvasCount,
            warm: warm
        )
        diagnostics?.emit(event, subsystem: .ui, details: details)
    }

    // MARK: - Live resource & work window helpers

    static func resolveBundleRoot() -> URL? {
        if let resource = Bundle.main.resourceURL?.appendingPathComponent("CanvasWeb", isDirectory: true),
           FileManager.default.fileExists(atPath: resource.appendingPathComponent("renderer.js").path) {
            return resource
        }
        return nil
    }

    private static func makeLiveSurface(
        style: CanvasStyle,
        snapshotPathProvider: CanvasMediaStore.SnapshotPathProvider? = nil
    ) async throws -> any CanvasWebSurface {
        guard let root = resolveBundleRoot() else {
            throw CanvasWebView.Failure.missing("CanvasWeb bundle resources")
        }
        let specURL = root.appendingPathComponent("spec.json")
        let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: specURL))
        let mediaStore = CanvasMediaStore(snapshotPathProvider: snapshotPathProvider)
        let web = try await CanvasWebView.make(bundle: root, lockdown: .full, mediaStore: mediaStore)
        let panel = CanvasPanel(webView: web.webView, passThrough: .outsideCanvases)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 803)
        panel.placeFullscreen(in: visible)
        let work = frontmostWorkWindowFrame()
        let defaultColX = CanvasPanel.columnTopLeft(size: CGSize(width: 422, height: 400), beside: work, in: visible, margin: 16).x - visible.minX
        try await web.load()
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let maxHeight = Double(max(240, visible.height - 32))
        try await web.start(
            spec: spec,
            format: "html",
            theme: isDark ? "dark" : "light",
            style: style,
            maxHeight: maxHeight,
            viewportWidth: Double(visible.width),
            viewportHeight: Double(visible.height),
            columnX: Double(defaultColX),
            settle: "measure"
        )
        return LiveCanvasWebSurface(web: web, panel: panel, style: style)
    }

    /// Returns the frontmost non-Oko application window frame in AppKit screen coordinates, if any.
    static func frontmostWorkWindowFrame() -> CGRect? {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != myPID,
                  let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  w >= 120, h >= 80 else { continue }
            // Convert CoreGraphics top-left origin to AppKit bottom-left origin.
            return CGRect(x: x, y: primaryHeight - y - h, width: w, height: h)
        }
        return nil
    }
}
