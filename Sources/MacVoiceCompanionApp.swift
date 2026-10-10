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
                    Text("M0 · Shortcut and overlay prototype")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                KeyboardShortcuts.Recorder("Hold to show pill", name: .pushToTalk)
                Text(coordinator.lastEvent)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Divider()
                HStack {
                    Button("Preview pill") { coordinator.preview() }
                    Button("Reset") { coordinator.reset() }
                }
                HStack {
                    Text("No audio, screenshots or AI are active.")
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
