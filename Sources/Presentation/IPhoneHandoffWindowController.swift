import AppKit
import SwiftUI

/// Compact standalone window for setting up and exporting the pre-configured iPhone Back Tap shortcut.
@MainActor
final class IPhoneHandoffWindowController: NSObject, NSWindowDelegate {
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
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 590),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(AppBrand.displayName) · iPhone Shortcut"
        win.isReleasedWhenClosed = false
        win.appearance = appearance
        win.delegate = self
        win.center()
        window = win
        return win
    }
}
