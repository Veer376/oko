import AppKit
import SwiftUI

/// Content growth is not user scrolling. Observe native live-scroll events so
/// a longer streamed paragraph cannot itself disable following at the bottom.
struct SidePanelScrollObserver: NSViewRepresentable {
    let onUserScroll: (CGFloat) -> Void
    func makeNSView(context: Context) -> SidePanelScrollProbe { SidePanelScrollProbe(onUserScroll: onUserScroll) }
    func updateNSView(_ view: SidePanelScrollProbe, context: Context) { view.onUserScroll = onUserScroll }
}

@MainActor
final class SidePanelScrollProbe: NSView {
    var onUserScroll: (CGFloat) -> Void
    private weak var observed: NSScrollView?
    init(onUserScroll: @escaping (CGFloat) -> Void) { self.onUserScroll = onUserScroll; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); bind() }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        DispatchQueue.main.async { [weak self] in self?.bind() }
    }
    func bind() {
        let scroll = enclosingScrollView
        guard scroll !== observed else { return }
        NotificationCenter.default.removeObserver(self, name: NSScrollView.didLiveScrollNotification, object: observed)
        observed = scroll
        if let scroll {
            NotificationCenter.default.addObserver(self, selector: #selector(userScrolled),
                name: NSScrollView.didLiveScrollNotification, object: scroll)
        }
    }
    @objc private func userScrolled(_ notification: Notification) {
        guard let scroll = observed, let document = scroll.documentView else { return }
        let visible = scroll.documentVisibleRect
        let distance = document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
        onUserScroll(max(0, distance))
    }
    deinit { NotificationCenter.default.removeObserver(self) }
}
