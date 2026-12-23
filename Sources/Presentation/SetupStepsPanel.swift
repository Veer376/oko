import AppKit
import IslandUI
import SwiftUI

/// The steps that stay on screen while the person adds Oko to a list in System Settings by hand.
/// The setup card cannot hold them there: open, it covers the top of the window they work in, so
/// it folds into the notch as in every other wait.
///
///   steps ── look every 0.5 s ──┬─ System Settings runs ── beside its window
///                               └─ it does not ────────── out of sight
///   nil ──── gone
///
/// It finds System Settings by its process and the window's frame. Both are readable without a
/// permission; the window's title is not.
@MainActor
final class SetupStepsPanel {
    private var panel: NSPanel?
    private var steps: PrivacySettings.Steps?
    private var watch: Task<Void, Never>?
    private var place: CGPoint?
    private let hide: @MainActor () -> Void

    /// `hide` runs when the person presses the panel's cross.
    init(hide: @escaping @MainActor () -> Void) { self.hide = hide }

    func show(_ steps: PrivacySettings.Steps?) {
        guard steps != self.steps else { return }
        close()
        self.steps = steps
        guard let steps else { return }
        let panel = Self.panel(steps, hide: hide)
        self.panel = panel
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.follow(panel)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func close() {
        watch?.cancel(); watch = nil
        panel?.orderOut(nil); panel = nil; place = nil
    }

    private func follow(_ panel: NSPanel) {
        guard let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first else {
            panel.orderOut(nil); return
        }
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let top = NSScreen.screens.first?.frame.maxY ?? 0 // window lists count from the top of the first screen
        let window = Self.window(of: settings.processIdentifier, in: rows)
            .map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
        let screen = window.flatMap { window in NSScreen.screens.first { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) } } ?? NSScreen.main
        // A window that cannot be found leaves the steps where they are. So does a person who dragged them.
        if let screen, window != nil || place == nil {
            let next = Self.origin(for: panel.frame.size, beside: window, on: screen.visibleFrame)
            if next != place { place = next; panel.setFrameOrigin(next) }
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// The main window is the widest one: its sheets and warnings are narrower, and Stage Manager's
    /// picture of it is far narrower.
    static func window(of process: pid_t, in rows: [[String: Any]]) -> CGRect? {
        rows.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == process && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
            .filter { $0.width >= 600 && $0.height >= 300 }
            .max { $0.width < $1.width }
    }

    /// Clear of the window and of the file picker, which macOS centres on the screen, about 880
    /// points wide. With no room at either side it takes the left: those windows have a sidebar
    /// there, and their buttons on the right.
    ///
    ///   │ steps │  ┌ Settings ┬─────────┐        │      x of the steps = left of whichever of the
    ///   │       │  │ sidebar  │ list  + │        │      two begins first, at least 8 from the edge
    static func origin(for size: CGSize, beside window: CGRect?, on screen: CGRect) -> CGPoint {
        let gap: CGFloat = 8, picker: CGFloat = 880
        let window = window ?? CGRect(x: screen.midX - 370, y: screen.midY - 334, width: 740, height: 668)
        let left = max(screen.minX + gap, min(window.minX, screen.midX - picker / 2) - gap - size.width)
        let right = min(screen.maxX - gap, max(window.maxX, screen.midX + picker / 2) + gap + size.width) - size.width
        let covers = left + size.width > window.minX, fitsRight = right >= window.maxX
        let y = min(window.maxY, screen.maxY - gap) - size.height
        return CGPoint(x: (covers && fitsRight ? right : left).rounded(), y: max(screen.minY + gap, y).rounded())
    }

    private static func panel(_ steps: PrivacySettings.Steps, hide: @escaping @MainActor () -> Void) -> NSPanel {
        let content = NSHostingView(rootView: SetupStepsView(steps: steps, hide: hide))
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.title = steps.title // read by VoiceOver; the panel draws no title bar
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
        panel.level = .floating; panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}

struct SetupStepsView: View {
    let steps: PrivacySettings.Steps
    let hide: @MainActor () -> Void
    @State private var overCross = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(steps.title).font(SignatureTypography.font(size: 13.5, weight: .medium))
                .padding(.trailing, 20).padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(steps.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1)").font(SignatureTypography.font(size: 10.5, weight: .medium))
                        .frame(width: 17, height: 17).background(.white.opacity(0.16), in: Circle())
                    Text(step).font(SignatureTypography.font(size: 12.5))
                }.accessibilityElement(children: .combine)
            }
            Text(steps.note).font(SignatureTypography.font(size: 11.5)).foregroundStyle(.white.opacity(0.66)).padding(.top, 2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(width: 200, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button(action: hide) {
                Image(systemName: "xmark").font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(overCross ? 0.92 : 0.6)).frame(width: 24, height: 24)
                    .background(.white.opacity(overCross ? 0.14 : 0), in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).onHover { overCross = $0 }.padding(8)
            .help("Finish setup later. Point at the notch to come back.").accessibilityLabel("Finish setup later")
        }
        .foregroundStyle(.white)
        .background(.black, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
    }
}
