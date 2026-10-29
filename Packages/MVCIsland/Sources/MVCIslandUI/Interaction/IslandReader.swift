import AppKit
import SwiftUI

struct IslandReaderMetrics: Equatable {
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var offset: CGFloat = 0
    var hasMoreBelow: Bool { contentHeight - viewportHeight - offset > 2 }
    var overflows: Bool { contentHeight - viewportHeight > 2 }
}

/// A single native scroll/document pair survives header replacement, stream
/// updates and height growth. Only interaction identity resets its offset.
struct IslandReader: NSViewRepresentable {
    let identity: String
    let contentKey: IslandReaderContentKey
    let width: CGFloat
    let content: AnyView
    let allowExpansion: Bool
    let expanded: Bool
    let onExpand: @MainActor () -> Void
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
        scroll.onExpand = onExpand
        scroll.onMetrics = onMetrics
        scroll.allowExpansion = allowExpansion && !expanded
        scroll.update(identity: identity, key: contentKey, width: width, content: content)
    }

    static func dismantleNSView(_ scroll: IslandReaderScrollView, coordinator: ()) {
        scroll.retire()
    }
}

@MainActor
final class IslandReaderScrollView: NSScrollView {
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    let document = IslandReaderDocumentView()
    var onExpand: (@MainActor () -> Void)?
    var onMetrics: (@MainActor (IslandReaderMetrics) -> Void)?
    var allowExpansion = false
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

    func update(identity nextID: String, key nextKey: IslandReaderContentKey, width: CGFloat, content: AnyView) {
        let reset = identity != nextID
        let changed = key != nextKey || contentWidth != width
        identity = nextID
        guard changed || reset else { publishMetrics(); return }
        key = nextKey; contentWidth = width
        if host.superview !== document { document.addSubview(host) }
        contentGeneration &+= 1
        let currentContent = contentGeneration
        let oldOffset = contentView.bounds.origin
        updating = true
        host.rootView = AnyView(content.frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] height in
                self?.contentHeightChanged(height, generation: currentContent)
            })
        host.frame.size.width = width
        host.layoutSubtreeIfNeeded()
        measuredHeight = max(1, host.fittingSize.height)
        host.setFrameSize(CGSize(width: width, height: measuredHeight))
        document.setFrameSize(CGSize(width: width, height: max(measuredHeight, contentView.bounds.height)))
        contentView.scroll(to: reset ? .zero : clamped(oldOffset))
        reflectScrolledClipView(contentView)
        updating = false
        needsLayout = true
        publishMetrics()
    }

    override func layout() {
        super.layout()
        guard !updating else { return }
        updating = true
        let offset = contentView.bounds.origin
        host.setFrameSize(CGSize(width: contentWidth, height: measuredHeight))
        document.setFrameSize(CGSize(width: contentWidth, height: max(measuredHeight, contentView.bounds.height)))
        contentView.scroll(to: clamped(offset))
        updating = false
        publishMetrics()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        if !updating { publishMetrics() }
    }

    override func scrollWheel(with event: NSEvent) {
        if allowExpansion && event.scrollingDeltaY < 0 && metrics.overflows {
            allowExpansion = false
            onExpand?()
        }
        // The same wheel event still scrolls; expansion never swallows input.
        super.scrollWheel(with: event)
    }

    var metrics: IslandReaderMetrics {
        .init(contentHeight: measuredHeight, viewportHeight: contentView.bounds.height,
              offset: max(0, contentView.bounds.minY))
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
            self.host.setFrameSize(CGSize(width: self.contentWidth, height: height))
            self.document.setFrameSize(CGSize(width: self.contentWidth, height: max(height, self.contentView.bounds.height)))
            self.contentView.scroll(to: self.clamped(offset))
            self.updating = false
            self.reflectScrolledClipView(self.contentView)
            self.needsLayout = true
            self.publishMetrics()
        }
    }

    func retire() {
        generation &+= 1; contentGeneration &+= 1
        delivery?.cancel(); delivery = nil; sizing?.cancel(); sizing = nil
        onExpand = nil; onMetrics = nil
    }
}

/// Keeping the native hosting child at its intrinsic height avoids SwiftUI
/// centering a short greeting or draft inside a tall reading viewport.
@MainActor
final class IslandReaderDocumentView: NSView {
    override var isFlipped: Bool { true }
}
