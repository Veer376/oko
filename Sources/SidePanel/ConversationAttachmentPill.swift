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
