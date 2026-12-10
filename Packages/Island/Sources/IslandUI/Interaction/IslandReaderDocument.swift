import AppKit
import SwiftUI

/// One independently hosted slice of the reader's rows. Its key decides when it
/// renders again. Pages are fixed slices counted from the start of the thread,
/// so an appended or streamed row never invalidates the history above it.
struct IslandReaderPage {
    /// Small enough that creating a page while scrolling stays near one frame.
    static let rowCount = 5
    /// More pages than a stream adds at once arrived together, as when a
    /// thread's history loads: the document starts again from the newest page.
    static let appendLimit = 2
    let key: any Equatable
    let content: @MainActor () -> AnyView

    func renders(sameAs other: (any Equatable)?) -> Bool {
        guard let other else { return false }
        func matches<Key: Equatable>(_ key: Key) -> Bool { (other as? Key) == key }
        return matches(key)
    }
}

extension EnvironmentValues {
    /// Rows the reader restores while the user scrolls back are already part of
    /// the conversation, so they appear in place instead of animating in.
    @Entry var islandReaderRestoresHistory = false
}

/// The reader's document: pages stacked top to bottom, each in its own host,
/// then a footer for what follows the last row.
///
///     page:      0    1   …   k−1 │  k   …   n−1  │ footer
///     host:      not created yet  │ created, measured, kept
///     window:                       only hosts near the viewport
///
/// Opening creates the newest pages until a few viewports are filled; scrolling
/// back creates earlier pages one at a time. A created host keeps its rows'
/// state while it is out of the window; its measured height keeps its place.
@MainActor
final class IslandReaderDocumentView: NSView {
    override var isFlipped: Bool { true }

    @MainActor private final class Slot {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let restoresHistory: Bool
        var key: (any Equatable)?
        var top: CGFloat = 0
        var height: CGFloat = 0
        var generation: UInt64 = 0
        var sizing: Task<Void, Never>?
        init(restoresHistory: Bool) { self.restoresHistory = restoresHistory }
    }

    /// A created page changed height on its own (an image or equation settled,
    /// a block expanded). `top` is the page's position before the change.
    var onResize: (@MainActor (_ top: CGFloat, _ oldHeight: CGFloat, _ delta: CGFloat) -> Void)?
    private(set) var contentHeight: CGFloat = 0
    private var pages: [IslandReaderPage] = []
    /// Index in `pages` of `slots[0]`; pages before it are not created.
    private var firstCreated = 0
    private var slots: [Slot] = []
    private var footer = Slot(restoresHistory: false)
    private var width: CGFloat = 0
    /// Nothing has been shown yet: the owner fills from the end instead of
    /// treating every page as newly appended.
    private var fresh = true

    var hasEarlierPages: Bool { firstCreated > 0 }
    var pageHosts: [NSHostingView<AnyView>] { slots.map(\.host) }
    /// Where each created page sits, in the window or not; a detached host's own frame is stale.
    var pageFrames: [CGRect] { slots.map(frame(of:)) }
    var footerHost: NSHostingView<AnyView> { footer.host }

    /// Forget every page, as for a different conversation.
    func reset() {
        for slot in slots + [footer] { slot.sizing?.cancel(); slot.host.removeFromSuperview() }
        slots = []; footer = Slot(restoresHistory: false); pages = []; firstCreated = 0; contentHeight = 0
        fresh = true
    }

    /// Re-render created pages whose key changed and create pages appended at
    /// the end. Earlier pages wait for `createEarlierPage`. Returns true when a
    /// bulk arrival restarted the document from its newest page.
    @discardableResult
    func update(pages next: [IslandReaderPage], footer nextFooter: IslandReaderPage, width nextWidth: CGFloat) -> Bool {
        let resized = width != nextWidth
        width = nextWidth
        let restarted = !fresh && next.count - (firstCreated + slots.count) > IslandReaderPage.appendLimit
        if restarted {
            for slot in slots { slot.sizing?.cancel(); slot.host.removeFromSuperview() }
            slots = []
        }
        if fresh || restarted { firstCreated = next.count; fresh = false }
        pages = next
        let created = max(0, min(slots.count, next.count - firstCreated))
        for slot in slots[created...] { slot.sizing?.cancel(); slot.host.removeFromSuperview() }
        slots.removeLast(slots.count - created)
        firstCreated = min(firstCreated, next.count)
        for (offset, slot) in slots.enumerated() where resized || !next[firstCreated + offset].renders(sameAs: slot.key) {
            render(slot, next[firstCreated + offset])
        }
        for index in (firstCreated + slots.count)..<next.count {
            let slot = Slot(restoresHistory: false)
            render(slot, next[index])
            slots.append(slot)
        }
        if resized || !nextFooter.renders(sameAs: footer.key) { render(footer, nextFooter) }
        restack()
        return restarted
    }

    /// Creates the page just above the created range and returns its height.
    func createEarlierPage(restoresHistory: Bool) -> CGFloat? {
        guard firstCreated > 0 else { return nil }
        firstCreated -= 1
        let slot = Slot(restoresHistory: restoresHistory)
        render(slot, pages[firstCreated])
        slots.insert(slot, at: 0)
        restack()
        return slot.height
    }

    /// Only hosts within `margin` of the visible rect stay in the window, so
    /// scrolling, hover and hit testing cost the same at any thread length.
    func attach(around visible: CGRect, margin: CGFloat) {
        let low = visible.minY - margin, high = visible.maxY + margin
        for slot in slots + [footer] {
            let near = slot.top <= high && slot.top + slot.height >= low
            if near, slot.host.superview !== self {
                slot.host.frame = frame(of: slot)
                addSubview(slot.host)
            } else if !near, slot.host.superview === self {
                slot.host.removeFromSuperview()
            }
        }
    }

    func retire() {
        onResize = nil
        for slot in slots + [footer] { slot.sizing?.cancel(); slot.sizing = nil }
    }

    private func render(_ slot: Slot, _ page: IslandReaderPage) {
        slot.sizing?.cancel(); slot.sizing = nil
        slot.key = page.key
        slot.generation &+= 1
        let generation = slot.generation
        slot.host.rootView = AnyView(page.content()
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.islandReaderRestoresHistory, slot.restoresHistory)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self, weak slot] height in
                guard let self, let slot else { return }
                self.heightObserved(height, of: slot, generation: generation)
            })
        slot.host.frame.size.width = width
        slot.host.layoutSubtreeIfNeeded()
        slot.height = max(0, slot.host.fittingSize.height)
    }

    /// The current render of created page `index` measured `height`.
    func observeHeight(_ height: CGFloat, ofPage index: Int) {
        guard slots.indices.contains(index) else { return }
        heightObserved(height, of: slots[index], generation: slots[index].generation)
    }

    /// Async images and equations change a page's height without a new key.
    /// Coalesce those measurements and ignore ones from a replaced render.
    private func heightObserved(_ height: CGFloat, of slot: Slot, generation: UInt64) {
        guard height.isFinite, height > 0, generation == slot.generation else { return }
        slot.sizing?.cancel(); slot.sizing = nil
        // A new equal-height observation is still authoritative: it invalidates
        // a queued different height from the same render.
        guard abs(height - slot.height) > 0.5 else { return }
        slot.sizing = Task { [weak self, weak slot] in
            await Task.yield()
            guard let self, let slot, !Task.isCancelled, generation == slot.generation else { return }
            slot.sizing = nil
            let top = slot.top, old = slot.height
            slot.height = height
            self.restack()
            self.onResize?(top, old, height - old)
        }
    }

    private func restack() {
        var top: CGFloat = 0
        for slot in slots + [footer] {
            slot.top = top
            top += slot.height
            if slot.host.superview === self {
                let next = frame(of: slot)
                if slot.host.frame != next { slot.host.frame = next }
            }
        }
        contentHeight = top
    }

    private func frame(of slot: Slot) -> CGRect { .init(x: 0, y: slot.top, width: width, height: slot.height) }
}
