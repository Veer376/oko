import AppKit
import SwiftUI

@main
struct OkoApp: App {
    @StateObject private var coordinator = AppCoordinator()
    var body: some Scene {
        MenuBarExtra(AppBrand.displayName, image: "MenuBarEyes") {
            if coordinator.setupReady {
                Button("Open conversation", systemImage: "text.bubble") { coordinator.showConversation() }
                Button("iPhone Shortcut…", systemImage: "iphone.and.arrow.forward") { coordinator.showIPhoneHandoff() }
                Button("Settings…", systemImage: "gearshape") { coordinator.showSettings() }.keyboardShortcut(",")
                Divider()
                Button(coordinator.isRecordingHeld ? "Finish recording" : "Start recording", systemImage: coordinator.isRecordingHeld ? "stop.circle" : "mic") { coordinator.toggleManualRecording() }
            } else {
                Button("Continue setup…", systemImage: "eye") { coordinator.showOnboarding() }
            }
            if coordinator.canStopCurrentInteraction {
                Button(coordinator.agentDisplay.phase == .stopping ? "Force stop" : "Stop", systemImage: "stop.fill") { coordinator.stopAnswer() }
            }
            Divider()
            if let warning = coordinator.audioDuckingWarning { Text(warning) }
            Text("Press ⌘⌥ for live mode, hold to ask once · ⌃Space for conversation")
            Button("Quit \(AppBrand.displayName)", systemImage: "power") { coordinator.quit() }
        }.menuBarExtraStyle(.menu)
    }
}
