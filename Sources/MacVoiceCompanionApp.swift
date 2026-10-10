import AppKit
import KeyboardShortcuts
import SwiftUI

@main
struct MacVoiceCompanionApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        MenuBarExtra("Companion", systemImage: "waveform") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Companion")
                        .font(.system(size: 16, weight: .semibold))
                    Text("M1 · Live microphone transcription")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                KeyboardShortcuts.Recorder("Hold to speak", name: .pushToTalk)
                Text(coordinator.voiceDisplay.warning ?? coordinator.voiceDisplay.title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if !coordinator.voiceDisplay.transcript.isEmpty {
                    Text(coordinator.voiceDisplay.transcript)
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                        .lineLimit(8)
                }
                Divider()
                HStack {
                    Button("Preview pill") { coordinator.preview() }
                    Button("Reset") { coordinator.reset() }
                }
                HStack {
                    Text("Audio sent to Groq only while transcribing.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                }
            }
            .padding(16)
            .frame(width: 310)
        }
        .menuBarExtraStyle(.window)
    }
}
