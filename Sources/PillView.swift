import SwiftUI

/// Deliberately a display-only surface: no buttons or hit targets.
struct PillView: View {
    let phase: InteractionState.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let accent = Color(red: 0.40, green: 0.84, blue: 0.82)

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(accent.opacity(phase == .held ? 0.15 : 0.08))
                    .frame(width: 30, height: 30)
                Circle()
                    .fill(phase == .held ? accent : Color.white.opacity(0.60))
                    .frame(width: 9, height: 9)
                    .shadow(color: accent.opacity(phase == .held ? 0.5 : 0), radius: 5)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(phase == .held ? "Shortcut active" : "Shortcut received")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(-0.1)
                    .foregroundStyle(.white)
                Text(phase == .held ? "Release to finish" : "Ready for next press")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.59))
            }
            Spacer(minLength: 0)
            Image(systemName: phase == .held ? "waveform" : "checkmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.76))
                .frame(width: 15)
        }
        .padding(.horizontal, 12)
        .frame(width: 198, height: 52)
        .background {
            Capsule()
                .fill(Color(red: 0.11, green: 0.13, blue: 0.16).opacity(0.97))
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.17), lineWidth: 0.75)
                }
        }
        .shadow(color: .black.opacity(0.21), radius: 15, x: 0, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phase == .held ? "Shortcut active. Release to finish." : "Shortcut received.")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: phase)
    }
}
