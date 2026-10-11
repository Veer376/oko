import AppKit
import SwiftUI

/// One payload at a time. Character state remains independent from content kind.
enum CompanionContentKind: String, Equatable, Sendable {
    case transcription, response, error
}

struct CompanionContentSnapshot: Equatable, Sendable {
    var kind: CompanionContentKind
    var text: String
    var subtitle: String

    var title: String {
        switch kind {
        case .transcription: "Transcription"
        case .response: "Response"
        case .error: "Needs attention"
        }
    }
}

enum CompanionContentMetrics {
    static let width: CGFloat = 360
    static let maximumHeight: CGFloat = 280
    static let minimumHeight: CGFloat = 116
    static let horizontalInset: CGFloat = 16
    // Header, two gaps, footer, and vertical insets.
    static let verticalChrome: CGFloat = 87
    static let characterInsetX: CGFloat = 13
    // Content's top is 8 pt above the bottom of the 58 pt character viewport:
    // the visible capsule's bottom still has a small separation.
    static let contentTopFromCharacterBottom: CGFloat = 8

    static func preferredHeight(for content: CompanionContentSnapshot) -> CGFloat {
        let text = content.text.isEmpty ? " " : content.text
        let font = NSFont.systemFont(ofSize: 13, weight: .regular)
        let constrainedWidth = width - horizontalInset * 2
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: constrainedWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        let ideal = ceil(bounds.height) + verticalChrome
        return min(maximumHeight, max(minimumHeight, ideal))
    }
}

/// Presentation only. The NSPanel owns its own geometry and mouse handling.
/// This view never reads Codex or the microphone and cannot show two modes.
struct CompanionContentView: View {
    let content: CompanionContentSnapshot
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isError: Bool { content.kind == .error }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                if isError {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Color(red: 1, green: 0.34, blue: 0.38))
                } else {
                    Image(systemName: content.kind == .transcription ? "waveform" : "text.bubble")
                        .foregroundStyle(.white.opacity(0.67))
                }
                Text(content.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .frame(height: 19)

            ScrollView(.vertical) {
                Text(content.text.isEmpty ? "Waiting for content…" : content.text)
                    .font(.system(size: 13))
                    .foregroundStyle(isError ? Color(red: 1, green: 0.80, blue: 0.81) : .white.opacity(0.91))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.trailing, 5)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.visible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(content.text)

            Text(content.subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.51))
                .lineLimit(1)
                .frame(height: 15, alignment: .leading)
        }
        .padding(.horizontal, CompanionContentMetrics.horizontalInset)
        .padding(.vertical, 16)
        .frame(width: CompanionContentMetrics.width, height: height, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.11, green: 0.13, blue: 0.16).opacity(0.98))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.19), lineWidth: 0.8)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(content.title). \(content.subtitle)")
    }
}
