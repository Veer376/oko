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
}

/// A single native scroll/document pair survives header replacement, stream
/// updates and height growth. Only conversation identity resets its offset.
struct IslandReader: NSViewRepresentable {
    let identity: String
    let contentKey: IslandReaderContentKey
    let width: CGFloat
    let content: AnyView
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
        scroll.update(identity: identity, key: contentKey, width: width, content: content)
        scroll.requestBottom(scrollRequest, animated: !reduceMotion)
    }

    static func dismantleNSView(_ scroll: IslandReaderScrollView, coordinator: ()) {
        scroll.retire()
    }
}

@MainActor
final class IslandReaderScrollView: NSScrollView {
    let host = NSHostingView(rootView: AnyView(EmptyView()))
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
    private var sizing: Task<Void, Never>?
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

    func update(identity nextID: String, key nextKey: IslandReaderContentKey, width: CGFloat, content: AnyView) {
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
        }
        if host.superview !== document { document.addSubview(host) }
        contentGeneration &+= 1
        let currentContent = contentGeneration
        let began = ProcessInfo.processInfo.systemUptime
        onLayout?(.init(generation: currentContent, width: width, height: measuredHeight, durationMS: nil))
        defer {
            onLayout?(.init(generation: currentContent, width: width, height: measuredHeight,
                durationMS: Int((ProcessInfo.processInfo.systemUptime - began) * 1000)))
        }
        let oldOffset = contentView.bounds.origin
        let follow = reset || submitted || following
        updating = true
        host.rootView = AnyView(content.frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] height in
                self?.contentHeightChanged(height, generation: currentContent)
            })
        host.frame.size.width = width
        host.layoutSubtreeIfNeeded()
        measuredHeight = max(1, host.fittingSize.height)
        placeDocument()
        following = follow
        maintainPosition(oldOffset, immediate: reset || reduceMotion)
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
        publishMetrics()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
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

    /// Async images and equations can change height without a stream delta.
    /// Coalesce those measurements and reject retired content before resizing.
    func contentHeightChanged(_ height: CGFloat, generation: UInt64) {
        guard height.isFinite, height > 0, generation == contentGeneration else { return }
        sizing?.cancel()
        sizing = nil
        // A new equal-height observation is still authoritative: it invalidates
        // a queued different height from this same mounted content generation.
        guard abs(height - measuredHeight) > 0.5 else { return }
        sizing = Task { [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled, generation == self.contentGeneration else { return }
            let offset = self.contentView.bounds.origin
            self.measuredHeight = height
            self.updating = true
            self.placeDocument()
            self.maintainPosition(offset, immediate: self.reduceMotion)
            self.lastOffset = self.contentView.bounds.minY
            self.updating = false
            self.reflectScrolledClipView(self.contentView)
            self.needsLayout = true
            self.publishMetrics()
        }
    }

    func retire() {
        generation &+= 1; contentGeneration &+= 1
        delivery?.cancel(); delivery = nil; sizing?.cancel(); sizing = nil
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
        let frame = CGRect(x: 0, y: 0, width: contentWidth, height: measuredHeight)
        if host.frame != frame { host.frame = frame }
        let size = CGSize(width: contentWidth, height: max(measuredHeight, viewportSize.height))
        if document.frame.size != size { document.setFrameSize(size) }
    }
}

/// Keeping the native hosting child at its intrinsic height avoids SwiftUI
/// centering a short greeting or draft inside a tall reading viewport.
@MainActor
final class IslandReaderDocumentView: NSView {
    override var isFlipped: Bool { true }
}
