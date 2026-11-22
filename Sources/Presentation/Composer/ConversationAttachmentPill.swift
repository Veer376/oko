import SwiftUI
import IslandUI

/// One identity/preview target and one visible remove target, shared by both surfaces.
struct ConversationAttachmentPill: View {
    let title: String
    let icon: SignatureIcon.Name
    var onPreview: (() -> Void)?
    var onRemove: (() -> Void)?
    var detail: String? = nil
    var ink = Color(nsColor: SidePanelTokens.ink)
    @State private var hovering = false
    @FocusState private var previewFocused: Bool

    var body: some View {
        HStack(spacing: 1) {
            Button { onPreview?() } label: {
                HStack(spacing: 5) {
                    SignatureIcon(icon, engaged: hovering || previewFocused)
                    Text(title).font(SignatureTypography.font(size: 11.5))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 180, alignment: .leading)
                }
                .padding(.horizontal, 4).frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(SignatureButtonStyle(ink: ink.opacity(hovering || previewFocused ? 1 : 0.56)))
            .focused($previewFocused).onHover { hovering = $0 }
            .disabled(onPreview == nil)
            .help(detail ?? "Preview \(title)").accessibilityLabel("Preview \(title)")
            if let onRemove {
                Button(action: onRemove) {
                    SignatureIcon(.close).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(SignatureButtonStyle(ink: ink.opacity(0.56)))
                .help("Remove \(title)").accessibilityLabel("Remove \(title)")
                .layoutPriority(1)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A projection of the existing draft, not another draft or capture owner.
struct ConversationDraftAttachments: View {
    @ObservedObject var composer: ComposerModel
    let onPreview: @MainActor (SidePanelPreview) -> Void
    var onRetakeScreenshot: (() -> Void)? = nil
    var onAllowScreenRecording: (() -> Void)? = nil
    var ink = Color(nsColor: SidePanelTokens.ink)

    var body: some View {
        SidePanelPillLayout(spacing: 6) {
            if let screenshot = composer.context {
                SidePanelSceneCard(scene: screenshot, onPreview: onPreview,
                    onRefresh: composer.canEdit ? onRetakeScreenshot : nil,
                    onRemove: composer.canEdit ? { composer.removeScene() } : nil,
                    onAllow: onAllowScreenRecording, ink: ink)
            }
            ForEach(composer.additionalContext) { screenshot in
                SidePanelSceneCard(scene: screenshot, onPreview: onPreview,
                    onRemove: composer.canEdit ? { composer.removeRecoveryScene(screenshot.id) } : nil,
                    onAllow: onAllowScreenRecording, ink: ink)
            }
            ForEach(composer.explicitAttachments) { attachment in
                SidePanelAttachmentCard(attachment: attachment, onPreview: onPreview,
                    onRemove: composer.canEdit ? { composer.removeAttachment(attachment.id) } : nil, ink: ink)
            }
            ForEach(composer.skills) { skill in
                ConversationAttachmentPill(title: skill.name, icon: .skill,
                    onPreview: { onPreview(.init(path: skill.path, title: skill.name, isImage: false)) },
                    onRemove: composer.canEdit ? { composer.removeSkill(skill.path) } : nil,
                    detail: skill.path, ink: ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ComposerModel {
    var explicitAttachments: [AgentAttachment] { attachments.filter { $0.context == nil } }
    var hasVisibleAttachments: Bool {
        context != nil || !additionalContext.isEmpty || !explicitAttachments.isEmpty || !skills.isEmpty
    }
}

/// Flow layout wrapping attachment pills horizontally across rows.
struct SidePanelPillLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            maxX = max(maxX, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
