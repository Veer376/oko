import AppKit
import SwiftUI

@main
struct OkoApp: App {
    @StateObject private var coordinator = AppCoordinator()
    var body: some Scene {
        MenuBarExtra(AppBrand.displayName, systemImage: "waveform") {
            if coordinator.setupReady {
                Button("Open conversation", systemImage: "text.bubble") { coordinator.showConversation() }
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
            Divider()
            Text("Hold ⌘⌥ to talk · ⌃Space for conversation")
            Button("Quit \(AppBrand.displayName)", systemImage: "power") { coordinator.quit() }
        }.menuBarExtraStyle(.menu)
    }
}
