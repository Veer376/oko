import AppKit

/// User-requested copies preserve their source exactly. Insertion's save/paste/restore has its own owner.
@MainActor
enum ClipboardCopy {
    @discardableResult
    static func write(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    /// Files and folders as Finder copies them, so pasting attaches or copies the items.
    @discardableResult
    static func write(files: [URL], to pasteboard: NSPasteboard = .general) -> Bool {
        guard !files.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(files.map { $0 as NSURL })
    }
}
