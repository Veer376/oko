import AppKit
import SwiftUI

@main
struct MacVoiceCompanionApp: App {
    @StateObject private var coordinator = AppCoordinator()
    var body: some Scene {
        MenuBarExtra(coordinator.diagnosticCapture?.state == .capturing ? "Companion · Diagnostic capture active" : "Companion",
                     systemImage: coordinator.diagnosticCapture?.state == .capturing ? "record.circle" : "waveform") {
            Button("Open conversation", systemImage: "text.bubble") { coordinator.showConversation() }
            Button("Settings…", systemImage: "gearshape") { coordinator.showSettings() }.keyboardShortcut(",")
            Divider()
            Button(coordinator.isRecordingHeld ? "Finish recording" : "Start recording", systemImage: coordinator.isRecordingHeld ? "stop.circle" : "mic") { coordinator.toggleManualRecording() }
            if coordinator.canStopCurrentInteraction {
                Button(coordinator.agentDisplay.phase == .stopping ? "Force stop" : "Stop", systemImage: "stop.fill") { coordinator.stopAnswer() }
            }
            if coordinator.diagnosticCapture?.state == .capturing {
                Divider()
                Text("Diagnostic capture active")
                Button("Stop diagnostic capture") { coordinator.stopDiagnosticCapture() }
            }
            Divider()
            Toggle("Lower other audio", isOn: $coordinator.audioDuckingEnabled)
                .disabled(!coordinator.audioDuckingSupported)
                .help("Lower music and videos while recording or speaking. Requires system-audio permission; audio is processed only in memory.")
            if let warning = coordinator.audioDuckingWarning { Text(warning) }
            Divider()
            Text("Hold ⌘⌥ to talk · ⌃Space for conversation")
            Button("Quit Companion", systemImage: "power") { coordinator.quit() }
        }.menuBarExtraStyle(.menu)
    }
}
