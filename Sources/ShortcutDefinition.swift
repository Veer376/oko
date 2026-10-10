import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Avoid Option+letter combinations (macOS input-method interference).
    static let pushToTalk = Self(
        "pushToTalk",
        initial: .init(.space, modifiers: [.control, .shift])
    )
}
