import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// A validated macOS keyboard shortcut ready for `CGEvent` injection.
struct ParsedKeyCombo: Equatable, Sendable {
    let keyCode: CGKeyCode
    let flags: CGEventFlags
    let displayLabel: String

    /// Individual ordered keycap glyphs (modifiers first, then compact key glyph) for on-screen keycaps.
    var keycapGlyphs: [String] {
        var glyphs: [String] = []
        var modPrefixCount = 0
        if flags.contains(.maskControl) { glyphs.append("⌃"); modPrefixCount += 1 }
        if flags.contains(.maskAlternate) { glyphs.append("⌥"); modPrefixCount += 1 }
        if flags.contains(.maskShift) { glyphs.append("⇧"); modPrefixCount += 1 }
        if flags.contains(.maskCommand) { glyphs.append("⌘"); modPrefixCount += 1 }
        let rawKey = String(displayLabel.dropFirst(min(modPrefixCount, displayLabel.count)))
        let compactKey: String = switch rawKey {
        case "Return": "⏎"
        case "Tab": "⇥"
        case "Delete": "⌫"
        case "Esc": "⎋"
        case "Space": "␣"
        default: rawKey.isEmpty ? displayLabel : rawKey
        }
        glyphs.append(compactKey)
        return glyphs
    }
}

/// Deterministic parser for human-readable key combinations such as `"cmd+k"`,
/// `"cmd+shift+p"`, `"return"`, `"escape"`, or `"opt+tab"`.
enum KeyComboParser {
    static func parse(_ raw: String) -> ParsedKeyCombo? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }

        let parts = trimmed
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty }) else { return nil }

        var flags: CGEventFlags = []
        var keyCode: CGKeyCode?
        var modifierSymbols: [String] = []
        var keyDisplay: String?

        for token in parts {
            if let modifier = modifierMap[token] {
                if !flags.contains(modifier.flag) {
                    flags.insert(modifier.flag)
                    modifierSymbols.append(modifier.symbol)
                }
                continue
            }
            // Only one non-modifier key is allowed per combo.
            guard keyCode == nil, let mapped = keyMap[token] else { return nil }
            keyCode = mapped.code
            keyDisplay = mapped.label
        }

        guard let resolvedCode = keyCode, let resolvedLabel = keyDisplay else { return nil }
        let orderedMods = Self.canonicalModifierSymbols(flags)
        let display = orderedMods.isEmpty ? resolvedLabel : orderedMods + resolvedLabel
        return ParsedKeyCombo(keyCode: resolvedCode, flags: flags, displayLabel: display)
    }

    private static func canonicalModifierSymbols(_ flags: CGEventFlags) -> String {
        var out = ""
        if flags.contains(.maskControl) { out += "⌃" }
        if flags.contains(.maskAlternate) { out += "⌥" }
        if flags.contains(.maskShift) { out += "⇧" }
        if flags.contains(.maskCommand) { out += "⌘" }
        return out
    }

    private static let modifierMap: [String: (flag: CGEventFlags, symbol: String)] = [
        "cmd": (.maskCommand, "⌘"),
        "command": (.maskCommand, "⌘"),
        "meta": (.maskCommand, "⌘"),
        "super": (.maskCommand, "⌘"),
        "⌘": (.maskCommand, "⌘"),
        "shift": (.maskShift, "⇧"),
        "⇧": (.maskShift, "⇧"),
        "opt": (.maskAlternate, "⌥"),
        "option": (.maskAlternate, "⌥"),
        "alt": (.maskAlternate, "⌥"),
        "⌥": (.maskAlternate, "⌥"),
        "ctrl": (.maskControl, "⌃"),
        "control": (.maskControl, "⌃"),
        "⌃": (.maskControl, "⌃"),
    ]

    private static let keyMap: [String: (code: CGKeyCode, label: String)] = [
        // Letters (US ANSI layout)
        "a": (CGKeyCode(kVK_ANSI_A), "A"),
        "b": (CGKeyCode(kVK_ANSI_B), "B"),
        "c": (CGKeyCode(kVK_ANSI_C), "C"),
        "d": (CGKeyCode(kVK_ANSI_D), "D"),
        "e": (CGKeyCode(kVK_ANSI_E), "E"),
        "f": (CGKeyCode(kVK_ANSI_F), "F"),
        "g": (CGKeyCode(kVK_ANSI_G), "G"),
        "h": (CGKeyCode(kVK_ANSI_H), "H"),
        "i": (CGKeyCode(kVK_ANSI_I), "I"),
        "j": (CGKeyCode(kVK_ANSI_J), "J"),
        "k": (CGKeyCode(kVK_ANSI_K), "K"),
        "l": (CGKeyCode(kVK_ANSI_L), "L"),
        "m": (CGKeyCode(kVK_ANSI_M), "M"),
        "n": (CGKeyCode(kVK_ANSI_N), "N"),
        "o": (CGKeyCode(kVK_ANSI_O), "O"),
        "p": (CGKeyCode(kVK_ANSI_P), "P"),
        "q": (CGKeyCode(kVK_ANSI_Q), "Q"),
        "r": (CGKeyCode(kVK_ANSI_R), "R"),
        "s": (CGKeyCode(kVK_ANSI_S), "S"),
        "t": (CGKeyCode(kVK_ANSI_T), "T"),
        "u": (CGKeyCode(kVK_ANSI_U), "U"),
        "v": (CGKeyCode(kVK_ANSI_V), "V"),
        "w": (CGKeyCode(kVK_ANSI_W), "W"),
        "x": (CGKeyCode(kVK_ANSI_X), "X"),
        "y": (CGKeyCode(kVK_ANSI_Y), "Y"),
        "z": (CGKeyCode(kVK_ANSI_Z), "Z"),
        // Digits
        "0": (CGKeyCode(kVK_ANSI_0), "0"),
        "1": (CGKeyCode(kVK_ANSI_1), "1"),
        "2": (CGKeyCode(kVK_ANSI_2), "2"),
        "3": (CGKeyCode(kVK_ANSI_3), "3"),
        "4": (CGKeyCode(kVK_ANSI_4), "4"),
        "5": (CGKeyCode(kVK_ANSI_5), "5"),
        "6": (CGKeyCode(kVK_ANSI_6), "6"),
        "7": (CGKeyCode(kVK_ANSI_7), "7"),
        "8": (CGKeyCode(kVK_ANSI_8), "8"),
        "9": (CGKeyCode(kVK_ANSI_9), "9"),
        // Punctuation
        "-": (CGKeyCode(kVK_ANSI_Minus), "-"),
        "minus": (CGKeyCode(kVK_ANSI_Minus), "-"),
        "=": (CGKeyCode(kVK_ANSI_Equal), "="),
        "equal": (CGKeyCode(kVK_ANSI_Equal), "="),
        "[": (CGKeyCode(kVK_ANSI_LeftBracket), "["),
        "]": (CGKeyCode(kVK_ANSI_RightBracket), "]"),
        "\\": (CGKeyCode(kVK_ANSI_Backslash), "\\"),
        ";": (CGKeyCode(kVK_ANSI_Semicolon), ";"),
        "'": (CGKeyCode(kVK_ANSI_Quote), "'"),
        ",": (CGKeyCode(kVK_ANSI_Comma), ","),
        ".": (CGKeyCode(kVK_ANSI_Period), "."),
        "/": (CGKeyCode(kVK_ANSI_Slash), "/"),
        "`": (CGKeyCode(kVK_ANSI_Grave), "`"),
        // Named navigation & control keys
        "return": (CGKeyCode(kVK_Return), "Return"),
        "enter": (CGKeyCode(kVK_Return), "Return"),
        "↩": (CGKeyCode(kVK_Return), "Return"),
        "tab": (CGKeyCode(kVK_Tab), "Tab"),
        "⇥": (CGKeyCode(kVK_Tab), "Tab"),
        "space": (CGKeyCode(kVK_Space), "Space"),
        "escape": (CGKeyCode(kVK_Escape), "Esc"),
        "esc": (CGKeyCode(kVK_Escape), "Esc"),
        "⎋": (CGKeyCode(kVK_Escape), "Esc"),
        "delete": (CGKeyCode(kVK_Delete), "Delete"),
        "backspace": (CGKeyCode(kVK_Delete), "Delete"),
        "⌫": (CGKeyCode(kVK_Delete), "Delete"),
        "forwarddelete": (CGKeyCode(kVK_ForwardDelete), "Fwd Del"),
        "up": (CGKeyCode(kVK_UpArrow), "↑"),
        "down": (CGKeyCode(kVK_DownArrow), "↓"),
        "left": (CGKeyCode(kVK_LeftArrow), "←"),
        "right": (CGKeyCode(kVK_RightArrow), "→"),
        "home": (CGKeyCode(kVK_Home), "Home"),
        "end": (CGKeyCode(kVK_End), "End"),
        "pageup": (CGKeyCode(kVK_PageUp), "Page Up"),
        "pagedown": (CGKeyCode(kVK_PageDown), "Page Down"),
        // Function keys
        "f1": (CGKeyCode(kVK_F1), "F1"),
        "f2": (CGKeyCode(kVK_F2), "F2"),
        "f3": (CGKeyCode(kVK_F3), "F3"),
        "f4": (CGKeyCode(kVK_F4), "F4"),
        "f5": (CGKeyCode(kVK_F5), "F5"),
        "f6": (CGKeyCode(kVK_F6), "F6"),
        "f7": (CGKeyCode(kVK_F7), "F7"),
        "f8": (CGKeyCode(kVK_F8), "F8"),
        "f9": (CGKeyCode(kVK_F9), "F9"),
        "f10": (CGKeyCode(kVK_F10), "F10"),
        "f11": (CGKeyCode(kVK_F11), "F11"),
        "f12": (CGKeyCode(kVK_F12), "F12"),
    ]
}
