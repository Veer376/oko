import SwiftUI

/// Two connected, passive surfaces. The host NSPanel remains mouse-transparent.
struct PillView: View {
    let display: VoiceDisplay
    let agent: CodexAgentDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let teal = Color(red: 0.40, green: 0.84, blue: 0.82)
    private let charcoal = Color(red: 0.11, green: 0.13, blue: 0.16)

    init(display: VoiceDisplay, agent: CodexAgentDisplay = CodexAgentDisplay()) {
        self.display = display
        self.agent = agent
    }

    static func panelSize(voice: VoiceDisplay, agent: CodexAgentDisplay) -> NSSize {
        if agent.isVisible {
            return NSSize(width: 430, height: voice.isVisible ? 440 : 324)
        }
        return NSSize(width: 378, height: 208)
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 11) {
                ZStack {
                    Circle().fill(teal.opacity(display.microphoneActive ? 0.19 : 0.08))
                        .frame(width: 30, height: 30)
                    Image(systemName: display.isVisible ? statusIcon : "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(display.microphoneActive ? teal : Color.white.opacity(0.77))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(display.isVisible ? display.title : agent.heading)
                        .font(.system(size: 13, weight: .semibold))
                        .tracking(-0.1)
                        .foregroundStyle(.white)
                    Text(display.isVisible ? display.subtitle : "Read-only · hold shortcut to interrupt")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.59))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if display.microphoneActive {
                    Text(display.elapsed.formatted(.number.precision(.fractionLength(0))) + "s")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75))
                } else {
                    Image(systemName: display.phase == .ready || agent.phase == .completed ? "checkmark" : "waveform")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.76))
                }
            }
            .padding(.horizontal, 12)
            .frame(width: 220, height: 52)
            .background {
                Capsule()
                    .fill(charcoal.opacity(0.97))
                    .overlay { Capsule().strokeBorder(.white.opacity(0.17), lineWidth: 0.75) }
            }

            if display.isVisible {
            VStack(alignment: .leading, spacing: 9) {
                Text(display.transcript.isEmpty ? placeholder : display.transcript)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(display.transcript.isEmpty ? Color.white.opacity(0.52) : .white)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .lineLimit(3)
                    .frame(height: 51, alignment: .topLeading)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Image(systemName: display.warning == nil ? "text.bubble" : "exclamationmark.circle")
                        .font(.system(size: 10))
                    Text(display.warning ?? (display.provisional ? "Live preview · may change" : footer))
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(display.warning == nil ? Color.white.opacity(0.52) : Color.orange.opacity(0.96))
                .frame(minHeight: 22, alignment: .top)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .frame(width: 338, height: 110, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(charcoal.opacity(0.97))
                    .overlay {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(.white.opacity(0.15), lineWidth: 0.75)
                    }
            }
            }

            if agent.isVisible {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(teal)
                        Text(agent.heading)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                        Text("M2")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Text(agent.question)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.63))
                        .lineLimit(2)
                        .frame(height: 30, alignment: .topLeading)
                    Rectangle()
                        .fill(.white.opacity(0.12))
                        .frame(height: 0.75)
                    Text(agent.error ?? (agent.answer.isEmpty ? "Waiting for Codex…" : agent.answer))
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(agent.error == nil ? .white : Color.orange)
                        .lineLimit(8)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .frame(height: 112, alignment: .topLeading)
                        .multilineTextAlignment(.leading)
                    HStack {
                        Image(systemName: agent.phase == .working ? "ellipsis.bubble" : "lock.shield")
                            .font(.system(size: 10))
                        Text(agent.phase == .working || agent.phase == .connecting
                             ? "Streaming · no computer actions"
                             : "Full answer available in the menu")
                            .font(.system(size: 10))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white.opacity(0.5))
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .frame(width: 392, height: 236, alignment: .topLeading)
                .background {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(charcoal.opacity(0.97))
                        .overlay {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .strokeBorder(.white.opacity(0.15), lineWidth: 0.75)
                        }
                }
            }
        }
        .shadow(color: .black.opacity(0.24), radius: 15, x: 0, y: 6)
        .frame(
            width: Self.panelSize(voice: display, agent: agent).width,
            height: Self.panelSize(voice: display, agent: agent).height
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(display.title). \(display.transcript). \(display.warning ?? ""). \(agent.heading). \(agent.answer). \(agent.error ?? "")")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: display.phase)
    }

    private var statusIcon: String {
        switch display.phase {
        case .idle, .demo: "waveform"
        case .preparing: "mic"
        case .listening: "mic.fill"
        case .finalizing: "ellipsis"
        case .ready: "checkmark"
        case .failed: "exclamationmark"
        }
    }

    private var placeholder: String {
        switch display.phase {
        case .preparing: "Checking audio input…"
        case .listening: "Your speech will appear here while you speak…"
        case .finalizing: "Finishing your transcription…"
        case .ready: "No transcript was returned."
        case .failed: "No transcript available."
        case .idle, .demo: "Live transcription preview."
        }
    }

    private var footer: String {
        switch display.phase {
        case .preparing: "Waiting for real microphone samples"
        case .listening: display.streaming
            ? "Streaming speech to Gemini Live"
            : "Processing short audio excerpts with Groq"
        case .finalizing: "Microphone released · waiting for final text"
        case .ready: "Final transcription"
        case .failed: "Check Companion menu for details"
        case .idle, .demo: "No audio sent"
        }
    }
}
