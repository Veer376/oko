import AppKit
import SwiftUI

@main
struct MacVoiceCompanionApp: App {
    @StateObject private var coordinator = AppCoordinator()
    var body: some Scene {
        MenuBarExtra("Companion", systemImage: "waveform") {
            Button("Open conversation", systemImage: "text.bubble") { coordinator.showConversation() }
            Button("Oko setup…", systemImage: "eye") { coordinator.showOnboarding() }
            Button("Settings…", systemImage: "gearshape") { coordinator.showSettings() }.keyboardShortcut(",")
            Divider()
            Button(coordinator.isRecordingHeld ? "Finish recording" : "Start recording", systemImage: coordinator.isRecordingHeld ? "stop.circle" : "mic") { coordinator.toggleManualRecording() }
            if coordinator.canStopCurrentInteraction {
                Button(coordinator.agentDisplay.phase == .stopping ? "Force stop" : "Stop", systemImage: "stop.fill") { coordinator.stopAnswer() }
            }
            Divider()
            if let warning = coordinator.audioDuckingWarning { Text(warning) }
            Divider()
            Text("Hold ⌘⌥ to talk · ⌃Space for conversation")
            Button("Quit Companion", systemImage: "power") { coordinator.quit() }
        }.menuBarExtraStyle(.menu)
    }
}
