import SwiftUI

/// The same message renderer as the expanded transcript, limited to one exact
/// interaction. The native pill owner pins this surface while it is visible.
struct CompactConversationView: View {
    @ObservedObject var presentation: SidePanelPresentation
    let actions: SidePanelActions
    @State private var preview: SidePanelPreview?
    @State private var following = true
    private var items: [CodexTimelineItem] {
        CompactConversationSelection.items(in: presentation.timeline, focus: presentation.contentFocus)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
            ScrollViewReader { proxy in ScrollView {
                VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
                    if case .voice = presentation.contentFocus {
                        HStack {
                            if [.preparing, .listening, .finalizing].contains(presentation.voice.phase) { ProgressView().controlSize(.small) }
                            Text(presentation.voice.title).font(SidePanelTokens.caption)
                        }
                        if !presentation.voice.transcript.isEmpty {
                            message(.init(id: "voice", itemID: "voice", kind: .user, text: presentation.voice.transcript, scene: presentation.voiceScene))
                        }
                        if let warning = presentation.voice.warning { SidePanelErrorText(text: warning) }
                    } else if items.isEmpty {
                        Text("Hold the shortcut to speak.").foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    } else {
                        ForEach(items.filter { $0.kind == .user || ($0.kind == .commentary && !$0.text.isEmpty) || ($0.kind == .notice && !$0.text.isEmpty) }) { item in
                            message(item)
                        }
                        if let user = items.first, let turn = user.turnID,
                           let info = presentation.timeline.turns.first(where: { $0.id == turn }),
                           info.status == "inProgress" || SidePanelActivity.hasActivity(items) || ["failed", "interrupted"].contains(info.status) {
                            if info.status == "inProgress" {
                                TimelineView(.periodic(from: .now, by: 1)) { context in turnStatus(info, now: context.date) }
                            } else { turnStatus(info, now: .now) }
                        }
                        ForEach(items.filter { $0.kind == .assistant }) { item in message(item) }
                    }
                    Color.clear.frame(height: 1).id("compact-latest")
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .background(SidePanelScrollObserver { distance in following = distance <= SidePanelTokens.bottomSlop })
            }
                .onAppear { if following { proxy.scrollTo("compact-latest", anchor: .bottom) } }
                .onChange(of: presentation.compactVisible) { _, visible in
                    if visible && following { proxy.scrollTo("compact-latest", anchor: .bottom) }
                }
                .onChange(of: items) { _, _ in if following { proxy.scrollTo("compact-latest", anchor: .bottom) } }
                .onChange(of: presentation.voice.transcript) { _, _ in if following { proxy.scrollTo("compact-latest", anchor: .bottom) } }
                .onChange(of: presentation.contentFocus) { _, _ in following = true; proxy.scrollTo("compact-latest", anchor: .bottom) }
            }
            if let warning = presentation.speechWarning { SidePanelErrorText(text: warning) }
        }
        .padding(.top, SidePanelTokens.glassContentClearance)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: SidePanelTokens.glassGap) {
                CompactGlassButton(icon: "arrow.up.left.and.arrow.down.right", title: "Expand conversation", action: actions.onExpand)
                CompactGlassButton(icon: "xmark", title: "Hide conversation", action: actions.onClose)
            }.padding(SidePanelTokens.glassInset)
        }
        .font(SidePanelTokens.body)
        .foregroundStyle(Color(nsColor: SidePanelTokens.ink))
        .padding(SidePanelTokens.compactInset)
        .background(Color(nsColor: SidePanelTokens.paper), in: RoundedRectangle(cornerRadius: SidePanelTokens.radius))
        .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.radius).stroke(Color(nsColor: SidePanelTokens.line)))
        .onChange(of: presentation.compactVisible) { _, visible in if !visible { preview = nil } }
        .onChange(of: preview?.id) { _, id in presentation.compactPreviewOpen = id != nil }
        .onDisappear { presentation.compactPreviewOpen = false }
        .sheet(item: $preview) { item in SidePanelPreviewView(preview: item) { preview = nil } }
    }
    private func turnStatus(_ info: CodexTurnInfo, now: Date) -> some View {
        HStack {
            if info.status == "inProgress" { ProgressView().controlSize(.small).accessibilityLabel("Responding") }
            if SidePanelActivity.hasActivity(items) {
                Text(info.status == "inProgress" ? "Working" : info.status == "failed" ? "Failed" : info.status == "interrupted" ? "Interrupted" : "Worked")
                if let duration = SidePanelActivity.duration(info, now: now) { Text("· " + duration) }
            } else if info.status == "failed" || info.status == "interrupted" {
                Text(info.status == "failed" ? "Failed" : "Interrupted")
            }
        }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
    }
    private func message(_ item: CodexTimelineItem) -> some View {
        SidePanelMessageRow(item: item, markdown: presentation.markdown(for: item), presentation: presentation,
            actions: actions, onPreview: { preview = $0 })
    }
}
