import AppKit
import MVCIslandCore

@MainActor
public enum IslandDisplayClassifier {
    public static func kind(on screen: NSScreen?) -> IslandDisplayKind {
        screen?.auxiliaryTopLeftArea != nil && screen?.auxiliaryTopRightArea != nil ? .physicalNotch : .notchless
    }
    public static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { kind(on: $0) == .physicalNotch }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.screens.first
    }
}
