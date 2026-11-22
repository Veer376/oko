import AppKit
import SwiftUI

/// Standalone settings window replacing the legacy right-side panel's embedded settings view.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let content: @MainActor () -> AnyView
    private var window: NSWindow?
    private var appearance: NSAppearance?

    var isVisible: Bool { window?.isVisible == true }

    init(content: @escaping @MainActor () -> AnyView) {
        self.content = content
        super.init()
    }

    func setAppearance(_ value: NSAppearance?) {
        appearance = value
        window?.appearance = value
    }

    func show() {
        let win = ensureWindow()
        win.contentView = NSHostingView(rootView: content())
        win.appearance = appearance
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func hide() {
        window?.orderOut(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(AppBrand.displayName) Settings"
        win.minSize = NSSize(width: 440, height: 480)
        win.maxSize = NSSize(width: 720, height: 860)
        win.isReleasedWhenClosed = false
        win.appearance = appearance
        win.delegate = self
        win.center()
        window = win
        return win
    }
}
