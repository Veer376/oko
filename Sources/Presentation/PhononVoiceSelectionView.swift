import SwiftUI

/// Searchable browser for a small assistant-focused shortlist of installed voices.
struct PhononVoiceSelectionView: View {
    let selected: PhononVoice
    let onSelect: (PhononVoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview = PhononVoicePreviewController()
    @State private var search = ""

    private var installed: [PhononVoice] { PhononVoice.available }

    private var filtered: [PhononVoice] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return installed }
        return installed.filter {
            $0.title.localizedStandardContains(term) ||
            $0.group.localizedStandardContains(term) ||
            $0.rawValue.localizedStandardContains(term) ||
            ($0.details?.localizedStandardContains(term) ?? false)
        }
    }

    private var groups: [String] {
        ["Default"] + PhononVoice.groups.map(\.label) + ["Other"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Phonon voices").font(.title3.weight(.semibold))
                    Text("\(installed.count) assistant voices · curated for distinct delivery")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") {
                    preview.stop()
                    dismiss()
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search voices, languages, or descriptions", text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search Phonon voices")
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear voice search")
                }
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))

            Text("Each preview uses a sentence chosen to highlight that voice's character.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error = preview.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(groups, id: \.self) { group in
                        let matches = filtered.filter { $0.group == group }
                        if !matches.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(group) · \(matches.count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                ForEach(matches) { voice in
                                    HStack(alignment: .center, spacing: 10) {
                                        Button {
                                            preview.stop()
                                            onSelect(voice)
                                            dismiss()
                                        } label: {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(voice.title).font(.system(size: 13, weight: .medium))
                                                if let details = voice.details {
                                                    Text(details)
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(2)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Select \(voice.title), \(group)")
                                        .accessibilityAddTraits(voice == selected ? .isSelected : [])

                                        Button { preview.toggle(voice) } label: {
                                            if preview.activeVoice == voice && !preview.isPlaying {
                                                ProgressView().controlSize(.small)
                                                    .frame(width: 24, height: 24)
                                            } else {
                                                Image(systemName: preview.activeVoice == voice ? "stop.fill" : "play.fill")
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .frame(width: 24, height: 24)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(preview.activeVoice == voice
                                                            ? "Stop preview of \(voice.title)"
                                                            : "Preview \(voice.title)")
                                        .help(preview.activeVoice == voice ? "Stop preview" : "Play voice sample")
                                        .disabled(!PhononSpeechSession.modelIsPresent)
                                        if voice == selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.tint)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(voice == selected ? Color.accentColor.opacity(0.10) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 9))
                                }
                            }
                        }
                    }
                    if filtered.isEmpty {
                        Text("No matching installed voices.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(5)
            }
        }
        .padding(20)
        .frame(width: 510, height: 580)
        .onDisappear { preview.stop() }
    }
}

/// Previews use their own Phonon session and native PCM player. The agent's
/// speech turn and selected voice are never changed by an audition.
@MainActor
final class PhononVoicePreviewController: ObservableObject {
    @Published private(set) var activeVoice: PhononVoice?
    @Published private(set) var isPlaying = false
    @Published private(set) var errorMessage: String?

    private var speech: SpeechCoordinator?
    private var revision = UUID()
    /// Voice-specific copy encourages the delivery described in the installed
    /// Phonon catalog. These are auditions, not synthesized voice recordings:
    /// the native worker produces speech only when a user presses Play.
    static let sampleTexts: [String: String] = [
        "default": "Here's your update. Your meeting starts at nine, and I've put the notes in order for you.",
        "en_us_Zoey": "No way, you actually did it! That's amazing. Okay, you've got to tell me everything!",
        "en_us_Juniper": "I'm glad you're here. We can take this one step at a time, and find what feels right for you.",
        "en_us_Hadley": "Everything is in place. Take your time; I'll keep the important details ready when you need them.",
        "en_us_Delia": "I missed that detail, and I should have caught it sooner. I've corrected it. Here's what changed.",
        "en_us_Miles": "This is the turning point. We started with a question, and now we have an answer worth acting on.",
        "en_us_Micah": "We've got a plan, we've got momentum, and the best part? We're just getting started!",
        "en_gb_Maeve": "Right, I've checked your schedule. Two quick updates, one easy decision, and you're all set.",
        "en_gb_Hugh": "That sounds like a long day. Let me take care of the details, so you can have a quiet moment.",
        "en_gb_Bryony": "It's a peaceful evening. I've sorted your reminders, and there's nothing urgent left to worry about."
    ]

    static func sampleText(for voice: PhononVoice) -> String {
        sampleTexts[voice.rawValue] ?? sampleTexts["default"]!
    }

    func toggle(_ voice: PhononVoice) {
        if activeVoice == voice {
            stop()
            return
        }

        stop()
        errorMessage = nil
        activeVoice = voice
        let current = revision
        let coordinator = SpeechCoordinator(
            makeProvider: { PhononSpeechProvider(voice: voice) },
            onPlaying: { [weak self] playing in
                guard let self, self.revision == current else { return }
                self.isPlaying = playing
            },
            onWarning: { [weak self] warning in
                guard let self, self.revision == current else { return }
                if let warning { self.errorMessage = warning }
            },
            onFinished: { [weak self] in
                guard let self, self.revision == current else { return }
                self.activeVoice = nil
                self.isPlaying = false
                self.speech = nil
            }
        )
        speech = coordinator
        coordinator.begin(preload: true)
        coordinator.complete(finalText: Self.sampleText(for: voice))
    }

    func stop() {
        // Invalidate callbacks before stopping the old worker and audio node.
        revision = UUID()
        let previous = speech
        speech = nil
        activeVoice = nil
        isPlaying = false
        previous?.cancel()
    }
}
