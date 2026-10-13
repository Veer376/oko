import AppKit
import SwiftUI

@main
struct MacVoiceCompanionApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @State private var typedQuestion = ""

    var body: some Scene {
        MenuBarExtra(coordinator.diagnosticCapture?.state == .capturing ? "Companion · Diagnostic capture active" : "Companion",
                     systemImage: coordinator.diagnosticCapture?.state == .capturing ? "record.circle" : "waveform") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Companion")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Voice and chat · Codex")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Hold ⌘ Command + ⌥ Option to speak")
                        .font(.system(size: 12, weight: .medium))
                    Text(coordinator.shortcutStatus.title)
                        .font(.system(size: 10))
                        .foregroundStyle(coordinator.shortcutStatus == .ready ? Color.secondary : Color.orange)
                    Text(coordinator.shortcutDiagnostics.summary)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(coordinator.shortcutDiagnostics.lastTransition)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if coordinator.shortcutStatus != .ready {
                        Button("Restart shortcut monitor") { coordinator.retryShortcut() }
                        Text("Modifier-state polling does not ask for Accessibility or Input Monitoring access.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Text("Hold Command + Option for a moment; modifier state should change above.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Button(coordinator.isRecordingHeld ? "Stop recording" : "Start recording manually") {
                        coordinator.toggleManualRecording()
                    }
                }
                Picker("Transcription engine", selection: $coordinator.selectedProvider) {
                    ForEach(VoiceProviderChoice.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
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
                Text(coordinator.agentDisplay.heading)
                    .font(.system(size: 12, weight: .semibold))
                if let error = coordinator.agentDisplay.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange)
                }
                if let activity = coordinator.agentDisplay.activity {
                    Text(activity).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let scene = coordinator.agentDisplay.sceneSummary {
                    Text(scene).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if !coordinator.agentDisplay.queuedQuestions.isEmpty {
                    Text("Queued: \(coordinator.agentDisplay.queuedQuestions.count)")
                        .font(.system(size: 11))
                    ForEach(Array(coordinator.agentDisplay.queuedQuestions.enumerated()), id: \.offset) { _, question in
                        Text(question).font(.system(size: 11)).lineLimit(2)
                    }
                    HStack {
                        Button("Resume queued requests") { coordinator.resumeCodexQueue() }
                            .disabled([CodexAgentPhase.connecting, .working, .stopping].contains(coordinator.agentDisplay.phase))
                        Button("Clear queue") { coordinator.clearCodexQueue() }
                    }
                }
                if !coordinator.agentDisplay.answer.isEmpty {
                    ScrollView {
                        Text(coordinator.agentDisplay.answer)
                            .font(.system(size: 12))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                    Button("Copy complete answer") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(coordinator.agentDisplay.answer, forType: .string)
                    }
                }
                HStack {
                    TextField("Message Codex", text: $typedQuestion)
                        .textFieldStyle(.roundedBorder)
                    Button("Ask") {
                        coordinator.submitTypedToCodex(typedQuestion)
                        typedQuestion = ""
                    }
                    .disabled(typedQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Divider()
                Toggle("Attach window screenshot to Codex", isOn: $coordinator.attachWindowContext)
                Text(coordinator.sceneContextMessage).font(.system(size: 11)).foregroundStyle(.secondary)
                Button("Allow Screen Recording…") { coordinator.requestScreenRecording() }
                Toggle("Keep companion by cursor", isOn: $coordinator.keepCompanionVisible)
                Toggle("Speak Codex responses (ElevenLabs)", isOn: $coordinator.speakResponses)
                if let warning = coordinator.speechWarning {
                    Text(warning).font(.system(size: 11)).foregroundStyle(.orange)
                }
                Text("Off: appears during interactions, then hides after 8 seconds.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Expand / collapse") { coordinator.toggleExpandedResponse() }
                    Button("Reset") { coordinator.reset() }
                    Button(coordinator.agentDisplay.phase == .stopping ? "Force stop" : "Stop Codex") { coordinator.stopAnswer() }
                }
                Text("Control + Shift + P: expand or collapse the companion content.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                if !coordinator.responseShortcutRegistered {
                    Text("Expand shortcut unavailable. Check conflicting macOS shortcuts.")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("New conversation") { coordinator.newConversation() }
                    Spacer()
                    Text("Codex · full access")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Button("Sign in to Companion's Codex") { coordinator.signInToCodex() }
                if let message = coordinator.codexAccountMessage {
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Copy latest interaction trace") {
                        coordinator.copyInteractionTrace()
                    }
                    Button("Reveal diagnostic logs") {
                        coordinator.revealInteractionTrace()
                    }
                }
                if coordinator.diagnosticCapture?.state == .capturing {
                    Text("● Diagnostic capture active · text and microphone audio")
                        .font(.system(size: 10)).foregroundStyle(.orange)
                    Button("Stop diagnostic capture") { coordinator.stopDiagnosticCapture() }
                } else {
                    Button("Start diagnostic capture (15 min)") { coordinator.startDiagnosticCapture() }
                }
                HStack {
                    Button("Export metadata") { coordinator.exportDiagnostics(includeContent: false) }
                    Button("Export captured content") { coordinator.exportDiagnostics(includeContent: true) }
                }
                Button("Delete captured content") { coordinator.deleteDiagnosticContent() }
                if let message = coordinator.diagnosticMessage { Text(message).font(.system(size: 10)) }
                HStack {
                    Text(coordinator.selectedProvider == .gemini
                        ? "Audio streams to Gemini while you speak."
                        : "Audio excerpts are sent to Groq while you speak.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit") {
                        coordinator.quit()
                    }
                }
            }
            .padding(16)
            .frame(width: 340)
            .onAppear { coordinator.checkShortcutAccess() }
        }
        .menuBarExtraStyle(.window)
    }
}
