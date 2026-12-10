import AppKit
import SwiftUI

/// Bounded layout evidence; never includes message text or conversation IDs.
public struct IslandReaderLayoutObservation: Sendable {
    public let generation: UInt64
    public let width: Double
    public let height: Double
    public let durationMS: Int?
}

struct IslandReaderMetrics: Equatable {
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var offset: CGFloat = 0
    var userScrolling = false
    var hasMoreBelow: Bool { contentHeight - viewportHeight - offset > 2 }
    var overflows: Bool { contentHeight - viewportHeight > 2 }
    var chrome: IslandReaderChrome { .init(topFaded: offset > 2, hasMoreBelow: hasMoreBelow, userScrolling: userScrolling) }
}

/// What the card draws from the reader's metrics: edge fades and the
/// return-to-latest control. Scrolling within one state changes none of it.
struct IslandReaderChrome: Equatable {
    var topFaded = false
    var hasMoreBelow = false
    var userScrolling = false
}

/// A single native scroll/document pair survives header replacement, stream
/// updates and height growth. Only conversation identity resets its offset.
/// Rows arrive as pages; the document creates and attaches only those near
/// what is being read, so a long thread costs what a viewport costs.
struct IslandReader: NSViewRepresentable {
    let identity: String
    let contentKey: IslandReaderContentKey
    let width: CGFloat
    let pages: [IslandReaderPage]
    let footer: IslandReaderPage
    var scrollRequest: UUID?
    var reduceMotion = false
    var viewportRange: ClosedRange<CGFloat>?
    var onLayout: @MainActor (IslandReaderLayoutObservation) -> Void = { _ in }
    var onBeginSelection: @MainActor () -> Void = {}
    let onMetrics: @MainActor (IslandReaderMetrics) -> Void

    func makeNSView(context: Context) -> IslandReaderScrollView {
        let scroll = IslandReaderScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .automatic
        scroll.horizontalScrollElasticity = .none
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView = scroll.document
        scroll.setAccessibilityIdentifier("island.reader")
        updateNSView(scroll, context: context)
        return scroll
    }

    func updateNSView(_ scroll: IslandReaderScrollView, context: Context) {
        scroll.onMetrics = onMetrics
        scroll.onBeginSelection = onBeginSelection
        scroll.onLayout = onLayout
        scroll.reduceMotion = reduceMotion
        scroll.viewportRange = viewportRange
        scroll.update(identity: identity, key: contentKey, width: width, pages: pages, footer: footer)
        scroll.requestBottom(scrollRequest, animated: !reduceMotion)
    }

    /// The reader fills the frame it is given. Answering here keeps SwiftUI from
    /// asking AppKit for a fitting size, which walks every view in the document.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IslandReaderScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? width, height: proposal.height ?? viewportRange?.lowerBound ?? 0)
    }

    static func dismantleNSView(_ scroll: IslandReaderScrollView, coordinator: ()) {
        scroll.retire()
    }
}

@MainActor
final class IslandReaderScrollView: NSScrollView {
    let document = IslandReaderDocumentView()
    var onMetrics: (@MainActor (IslandReaderMetrics) -> Void)?
    var onBeginSelection: (@MainActor () -> Void)?
    var onLayout: (@MainActor (IslandReaderLayoutObservation) -> Void)?
    var reduceMotion = false
    /// The host's retained height and cap. Scroll against the destination size,
    /// not the smaller intermediate frame of an expanding reader.
    var viewportRange: ClosedRange<CGFloat>?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit != nil, NSApp.currentEvent?.type == .leftMouseDown { onBeginSelection?() }
        return hit
    }
    private var identity: String?
    private var key: IslandReaderContentKey?
    private var contentWidth: CGFloat = 360
    private var measuredHeight: CGFloat = 1
    private var updating = false
    private var delivery: Task<Void, Never>?
    private var windowing: Task<Void, Never>?
    private var retired = false
    private var generation: UInt64 = 0
    private(set) var contentGeneration: UInt64 = 0
    private var lastMetrics: IslandReaderMetrics?
    private var following = true
    private var lastOffset: CGFloat = 0
    private var viewportSize = CGSize.zero
    private var scrollRequest: UUID?
    private var scrolling: Task<Void, Never>?
    private var wheelMonitor: Any?
    private var verticalGesture = false
    private var scrollStillness: Task<Void, Never>?
    private var userScrolling = false
    private var lastAnimationTick: TimeInterval = 0
    private let responseTime: TimeInterval = 0.07

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor); self.wheelMonitor = nil }
        guard window != nil else { return }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, event.window === self.window, let root = self.window?.contentView else { return false }
                let point = root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
                return self.routeScrollWheel(event, hit: root.hitTest(point))
            }
            return handled ? nil : event
        }
    }

    /// This reader owns the vertical axis even over horizontal Markdown blocks.
    /// A sibling command overlay is deliberately outside this event boundary.
    func routeScrollWheel(_ event: NSEvent, hit: NSView?) -> Bool {
        guard let hit, hit === self || hit.isDescendant(of: self) else { verticalGesture = false; return false }
        let x = abs(event.scrollingDeltaX), y = abs(event.scrollingDeltaY)
        if x > 0 || y > 0 { verticalGesture = y > x }
        guard verticalGesture else { return false }
        scrollWheel(with: event)
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended) {
            verticalGesture = false
        }
        return true
    }

    override func scrollWheel(with event: NSEvent) {
        // Phase-end and horizontal events contain no new vertical intent. A
        // return-to-bottom also supersedes momentum from the previous gesture.
        guard event.scrollingDeltaY != 0 else { super.scrollWheel(with: event); return }
        if following && !event.momentumPhase.isEmpty { return }
        scrolling?.cancel(); scrolling = nil
        if event.scrollingDeltaY > 0 { following = false }
        if event.scrollingDeltaY != 0 { noteScrollActivity() }
        super.scrollWheel(with: event)
    }

    private func noteScrollActivity() {
        userScrolling = true
        scrollStillness?.cancel()
        scrollStillness = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.userScrolling = false; self.scrollStillness = nil; self.publishMetrics()
        }
        publishMetrics()
    }

    func update(identity nextID: String, key nextKey: IslandReaderContentKey, width: CGFloat,
                pages: [IslandReaderPage], footer: IslandReaderPage) {
        let reset = identity != nextID
        let changed = key != nextKey || contentWidth != width
        let previousUser = key?.content.messages.last(where: { $0.kind == .user })?.id
        let nextUser = nextKey.content.messages.last(where: { $0.kind == .user })?.id
        let submitted = !reset && nextUser != nil && nextUser != previousUser
        identity = nextID
        guard changed || reset else { publishMetrics(); return }
        key = nextKey; contentWidth = width
        if reset {
            scrolling?.cancel(); scrolling = nil
            scrollStillness?.cancel(); scrollStillness = nil; userScrolling = false
            windowing?.cancel(); windowing = nil
            document.reset()
        }
        document.onResize = { [weak self] top, old, delta in self?.pageResized(top: top, oldHeight: old, delta: delta) }
        contentGeneration &+= 1
        let currentContent = contentGeneration
        let began = ProcessInfo.processInfo.systemUptime
        onLayout?(.init(generation: currentContent, width: width, height: measuredHeight, durationMS: nil))
        defer {
            onLayout?(.init(generation: currentContent, width: width, height: measuredHeight,
                durationMS: Int((ProcessInfo.processInfo.systemUptime - began) * 1000)))
        }
        let oldOffset = contentView.bounds.origin
        updating = true
        // A bulk arrival replaces what was being read, like a new conversation.
        let restarted = document.update(pages: pages, footer: footer, width: width)
        let follow = reset || restarted || submitted || following
        // Fill a few viewports from the newest row. On open the rows that will be
        // on screen arrive like the rest of the card; everything else is history
        // and appears in place when it is first scrolled to.
        var inserted: CGFloat = 0
        while document.contentHeight < reach + viewportEstimate {
            let shownOnOpen = reset && document.contentHeight < viewportEstimate + attachMargin
            guard let height = document.createEarlierPage(restoresHistory: !shownOnOpen) else { break }
            inserted += height
        }
        measuredHeight = max(1, document.contentHeight)
        placeDocument()
        following = follow
        maintainPosition(.init(x: 0, y: restarted ? 0 : oldOffset.y + inserted), immediate: reset || restarted || reduceMotion)
        attachWindow()
        reflectScrolledClipView(contentView)
        lastOffset = contentView.bounds.minY
        updating = false
        needsLayout = true
        publishMetrics()
    }

    override func layout() {
        super.layout()
        guard !updating else { return }
        // Scrolling itself can invalidate layout. Never rewrite the clip origin
        // unless its geometry changed; doing so defeats native wheel/elasticity.
        guard viewportSize != contentView.bounds.size else { return }
        updating = true
        let offset = contentView.bounds.origin
        placeDocument()
        maintainPosition(offset, immediate: reduceMotion)
        lastOffset = contentView.bounds.minY
        updating = false
        scheduleWindowing()
        publishMetrics()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        attachWindow()
        scheduleWindowing()
        guard !updating else { return }
        // AppKit constrains the clip origin before layout() sees a resize.
        // That movement is geometry, not a user's request to stop following.
        guard viewportSize == contentView.bounds.size else { return }
        let offset = contentView.bounds.minY
        if offset >= bottomOrigin.y - 1 { following = true }
        else if offset < lastOffset - 0.1 { following = false; scrolling?.cancel(); scrolling = nil }
        lastOffset = offset
        publishMetrics()
    }

    var metrics: IslandReaderMetrics {
        .init(contentHeight: measuredHeight, viewportHeight: contentView.bounds.height,
              offset: max(0, contentView.bounds.minY), userScrolling: userScrolling)
    }

    private func clamped(_ origin: CGPoint) -> CGPoint {
        CGPoint(x: 0, y: min(max(0, origin.y), max(0, measuredHeight - contentView.bounds.height)))
    }

    private func publishMetrics() {
        guard onMetrics != nil else { return }
        let next = metrics
        guard next != lastMetrics else { return }
        lastMetrics = next
        generation &+= 1
        let current = generation
        delivery?.cancel()
        delivery = Task { [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled, self.generation == current else { return }
            self.onMetrics?(next)
        }
    }

    /// A page changed height without a new key. A page wholly above the
    /// viewport moves the offset with it, so what is being read stays put.
    private func pageResized(top: CGFloat, oldHeight: CGFloat, delta: CGFloat) {
        var offset = contentView.bounds.origin
        if !following && top + oldHeight <= offset.y { offset.y += delta }
        measuredHeight = max(1, document.contentHeight)
        updating = true
        placeDocument()
        maintainPosition(offset, immediate: reduceMotion)
        lastOffset = contentView.bounds.minY
        updating = false
        reflectScrolledClipView(contentView)
        needsLayout = true
        publishMetrics()
    }

    private var viewportEstimate: CGFloat {
        max(contentView.bounds.height, viewportRange?.upperBound ?? 0, IslandLayout.minimumReaderHeight)
    }
    /// Pages are created two viewports ahead of the reader but join the window
    /// only within one, so creating and first drawing a page land in different
    /// frames. Joining happens in the pass that moves the viewport, so no frame
    /// commits with rows missing; creation waits for the next pass.
    private var reach: CGFloat { viewportEstimate * 2 }
    private var attachMargin: CGFloat { viewportEstimate }

    /// Creates pages after the scroll event that moved the viewport, never inside it.
    private func scheduleWindowing() {
        guard windowing == nil, !retired else { return }
        windowing = Task { [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.windowing = nil
            self.updateWindow()
        }
    }

    /// Creates at most one earlier page per pass, shifting the offset by its
    /// height so the rows on screen do not move, then re-attaches hosts.
    private func updateWindow() {
        if document.hasEarlierPages, contentView.bounds.minY < reach {
            contentGeneration &+= 1
            let observed = contentGeneration, began = ProcessInfo.processInfo.systemUptime
            onLayout?(.init(generation: observed, width: contentWidth, height: measuredHeight, durationMS: nil))
            let inserted = document.createEarlierPage(restoresHistory: true) ?? 0
            let wasUpdating = updating
            updating = true
            let offset = contentView.bounds.minY + inserted
            measuredHeight = max(1, document.contentHeight)
            placeDocument()
            contentView.scroll(to: .init(x: 0, y: offset)); lastOffset = contentView.bounds.minY
            reflectScrolledClipView(contentView)
            updating = wasUpdating
            publishMetrics()
            onLayout?(.init(generation: observed, width: contentWidth, height: measuredHeight,
                durationMS: Int((ProcessInfo.processInfo.systemUptime - began) * 1000)))
        }
        attachWindow()
    }

    /// A long return to the newest row lands on new rows every frame, so only
    /// the rows on screen join the window until it is near the end.
    private func attachWindow() {
        let crossing = scrolling != nil && abs(bottomOrigin.y - contentView.bounds.minY) > reach
        document.attach(around: contentView.bounds, margin: crossing ? 0 : attachMargin)
    }

    func retire() {
        generation &+= 1; contentGeneration &+= 1
        retired = true
        delivery?.cancel(); delivery = nil; windowing?.cancel(); windowing = nil
        document.retire()
        onMetrics = nil
        onBeginSelection = nil
        onLayout = nil
        scrolling?.cancel(); scrolling = nil
        scrollStillness?.cancel(); scrollStillness = nil
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor); self.wheelMonitor = nil }
    }

    func requestBottom(_ request: UUID?, animated: Bool) {
        guard let request, request != scrollRequest else { return }
        scrollRequest = request
        scrolling?.cancel()
        scrolling = nil; following = true
        if !animated { setOffset(bottomOrigin); return }
        followBottom()
    }

    private func maintainPosition(_ old: CGPoint, immediate: Bool) {
        contentView.scroll(to: immediate && following ? bottomOrigin : clamped(old))
        if following && !immediate { followBottom() }
    }

    /// One animation follows a moving target. Stream deltas update geometry,
    /// not the animation's starting point, so a busy stream cannot reset easing.
    private func followBottom() {
        guard scrolling == nil, abs(contentView.bounds.minY - bottomOrigin.y) > 0.5 else { return }
        lastAnimationTick = ProcessInfo.processInfo.systemUptime
        scrolling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let dt = min(0.05, max(0, now - self.lastAnimationTick))
                self.lastAnimationTick = now
                let offset = self.contentView.bounds.minY, target = self.bottomOrigin.y
                if self.reduceMotion || abs(target - offset) < 0.5 {
                    self.setOffset(self.bottomOrigin); self.scrolling = nil; return
                }
                self.setOffset(.init(x: 0, y: offset + (target - offset) * (1 - exp(-dt / self.responseTime))))
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    private func setOffset(_ point: CGPoint) {
        let wasUpdating = updating
        updating = true
        contentView.scroll(to: point); lastOffset = contentView.bounds.minY
        reflectScrolledClipView(contentView)
        updating = wasUpdating
        publishMetrics()
    }

    private var bottomOrigin: CGPoint {
        let destinationHeight = viewportRange.map { max($0.lowerBound, min($0.upperBound, ceil(measuredHeight))) } ?? 0
        return .init(x: 0, y: max(0, measuredHeight - max(contentView.bounds.height, destinationHeight)))
    }
    private func placeDocument() {
        viewportSize = contentView.bounds.size
        let size = CGSize(width: contentWidth, height: max(measuredHeight, viewportSize.height))
        if document.frame.size != size { document.setFrameSize(size) }
    }
}
