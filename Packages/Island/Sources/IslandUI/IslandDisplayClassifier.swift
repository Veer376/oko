import AppKit
import IslandCore

@MainActor
public enum IslandDisplayClassifier {
    private static var forceNotchless: Bool {
        ProcessInfo.processInfo.arguments.contains("--notchless") ||
            UserDefaults.standard.bool(forKey: "Island.forceNotchless")
    }
    public static func kind(on screen: NSScreen?) -> IslandDisplayKind {
        if forceNotchless { return .notchless }
        return screen?.auxiliaryTopLeftArea != nil && screen?.auxiliaryTopRightArea != nil ? .physicalNotch : .notchless
    }
    public static func preferredScreen() -> NSScreen? {
        if forceNotchless {
            return NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.screens.first
        }
        return NSScreen.screens.first { kind(on: $0) == .physicalNotch }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.screens.first
    }
}
