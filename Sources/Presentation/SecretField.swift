import AppKit
import SwiftUI

/// A one-line field for a secret. Oko has no Edit menu to route ⌘V, and the setup card's panel
/// never activates the app, so the field answers ⌘V and ⌘A itself.
struct SecretField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    var color: NSColor = .labelColor
    var promptColor: NSColor = .placeholderTextColor
    var fontSize: CGFloat = 12
    var takesFocus = false
    let onSubmit: () -> Void

    func makeNSView(context: Context) -> SecretTextField {
        let field = SecretTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.takesFocus = takesFocus
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: SecretTextField, context: Context) {
        context.coordinator.owner = self
        if field.stringValue != text { field.stringValue = text }
        let font = NSFont.systemFont(ofSize: fontSize)
        field.font = font
        field.textColor = color
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: font, .foregroundColor: promptColor])
        field.setAccessibilityLabel(prompt)
    }

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: SecretField
        init(owner: SecretField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            owner.text = field.stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            owner.onSubmit()
            return true
        }
    }
}

final class SecretTextField: NSSecureTextField {
    var takesFocus = false
    var paste: (NSText) -> Void = { $0.paste(nil) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard takesFocus, window != nil else { return }
        // The panel becomes key in the same pass; take the caret after it.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = currentEditor(), window?.firstResponder === editor,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": paste(editor)
        case "a": editor.selectAll(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
