import AppKit

/// User-requested copies preserve their source exactly. Insertion's save/paste/restore has its own owner.
@MainActor
enum ClipboardCopy {
    @discardableResult
    static func write(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
