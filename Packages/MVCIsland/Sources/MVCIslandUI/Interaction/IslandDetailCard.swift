import AppKit
import SwiftUI
import MVCIslandCore

/// A pure reading projection. Runtime failures remain header cues; a previous
/// answer keeps its own request identity instead of answering the newest input.
struct IslandDetailContent: Equatable {
    let requestID: String
    let request: String
    let voiceDraft: Bool
    let promptID: String?
    let response: IslandResponse?
    let work: IslandWorkActivity?
    let greeting: String?

    init(_ snapshot: IslandActivitySnapshot) {
        requestID = snapshot.requestID
        request = snapshot.request
        voiceDraft = snapshot.isVoiceDraft
        promptID = voiceDraft ? nil : snapshot.requestPrompt?.id
        if voiceDraft || promptID != nil {
            response = nil; work = nil; greeting = nil
        } else {
            let running = [.connecting, .working, .stopping].contains(snapshot.phase)
            response = snapshot.response.flatMap { value in
                value.text.isEmpty || (running && value.requestID != snapshot.requestID) ? nil : value
            }
            work = snapshot.phase.isActive ? snapshot.work.first : nil
            greeting = response == nil && request.isEmpty && work == nil && !snapshot.phase.isActive ? snapshot.greeting : nil
        }
    }

    var showsNewRequest: Bool {
        !request.isEmpty && (response == nil || response?.requestID != requestID)
    }
    var responseIsPrevious: Bool { response != nil && response?.requestID != requestID }
}

struct IslandReaderContentKey: Equatable {
    let content: IslandDetailContent
    let expandedRequests: Set<String>
    var hasActions = false
}

/// One mounted native reader owns its scroll position, even while a cue replaces
/// both header shoulders. This view owns only which request excerpts are folded.
struct IslandDetailCard: View {
    @ObservedObject var controller: MVCIslandController
    var includesTopBand = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var expandedRequests: Set<String> = []
    @State private var metrics = IslandReaderMetrics()

    private var snapshot: IslandActivitySnapshot { controller.state.snapshot }
    private var content: IslandDetailContent { .init(snapshot) }
    private var hasActions: Bool { content.response != nil || snapshot.canStop }
    private var viewportHeight: CGFloat {
        let cap = controller.readingHeight
        if content.voiceDraft { return min(160, cap) }
        if content.promptID != nil { return min(260, cap, max(80, ceil(metrics.contentHeight))) }
        if content.response != nil { return controller.readingExpanded ? cap : min(210, cap) }
        return min(content.work == nil ? 80 : 104, cap)
    }

    var body: some View {
        VStack(spacing: 0) {
            if includesTopBand { IslandTopBand(controller: controller, cameraWidth: 0, height: 32) }
            IslandReader(identity: snapshot.id,
                         contentKey: IslandReaderContentKey(content: content, expandedRequests: expandedRequests, hasActions: hasActions),
                         width: 380, content: AnyView(readerContent
                            .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)),
                         allowExpansion: !content.voiceDraft && content.promptID == nil,
                         expanded: controller.readingExpanded,
                         onExpand: { controller.setReadingExpanded(true) }, onMetrics: { next in
                             let contentChanged = ceil(metrics.contentHeight) != ceil(next.contentHeight)
                             metrics = next
                             if contentChanged && content.promptID != nil { controller.readerContentHeightChanged() }
                         })
                .frame(width: 380, height: viewportHeight)
                .accessibilityAction(named: "Expand reading area") { controller.setReadingExpanded(true) }
                .overlay(alignment: .top) {
                    if metrics.offset > 2 {
                        LinearGradient(stops: [.init(color: .black, location: 0),
                                               .init(color: .black.opacity(0.75), location: 0.3),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 24).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottom) {
                    if metrics.hasMoreBelow && hasActions {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 52).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if hasActions { actionRow }
                }
                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 6)
        }
        .foregroundStyle(IslandNotchStyle.text)
        .frame(width: 400, alignment: .leading)
        .overlay(alignment: .bottom) {
            if snapshot.microphoneActive {
                LinearGradient(colors: [.clear, IslandNotchStyle.accent.opacity(reduceTransparency ? 0.32 : 0.14)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 14).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityIdentifier("island.details")
        .onChange(of: snapshot.requestID) { _, id in expandedRequests.remove(id) }
        .onChange(of: snapshot.isVoiceDraft) { wasDraft, isDraft in
            if wasDraft && !isDraft { expandedRequests.remove(snapshot.requestID) }
        }
    }

    private var readerContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if content.voiceDraft {
                IslandRequestText(text: content.request, isExpanded: true, isDraft: true, availableWidth: 380, onToggle: {})
            } else if let promptID = content.promptID {
                if !content.request.isEmpty { request(content.request, id: content.requestID) }
                controller.requestContent(promptID).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                if let response = content.response {
                    if !response.request.isEmpty { request(response.request, id: response.requestID) }
                    controller.responseContent(response.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("island.response." + response.id)
                }
                if content.showsNewRequest {
                    request(content.request, id: content.requestID)
                        .padding(.top, content.response == nil ? 0 : 12)
                }
                if let work = content.work {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: work.symbol).frame(width: 16, height: 18).accessibilityHidden(true)
                        Text(work.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13)).foregroundStyle(IslandNotchStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("island.current-action")
                }
                if let greeting = content.greeting { Text(greeting).font(.system(size: 14)) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, hasActions ? 48 : 4)
    }

    private func request(_ text: String, id: String) -> some View {
        IslandRequestText(text: text, isExpanded: expandedRequests.contains(id), isDraft: false, availableWidth: 380) {
            if !expandedRequests.insert(id).inserted { expandedRequests.remove(id) }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 0) {
            FloatingActionPill(highlight: .white.opacity(0.12)) {
                if let response = content.response {
                    IslandIconButton(symbol: "square.on.square", title: content.responseIsPrevious ? "Copy previous answer" : "Copy response") {
                        controller.dispatch(.interaction(.actionSelected(.copyResponse(messageID: response.id))))
                    }
                    if response.canSpeak && !snapshot.playbackActive {
                        IslandIconButton(symbol: "speaker.wave.2", title: content.responseIsPrevious ? "Speak previous answer" : "Speak response") {
                            controller.dispatch(.interaction(.actionSelected(.speakResponse(messageID: response.id))))
                        }
                    }
                }
                if snapshot.canStop {
                    IslandIconButton(symbol: snapshot.phase == .stopping ? "stop.circle.fill" : "stop.fill",
                                     title: snapshot.phase == .stopping ? "Force stop" : "Stop") {
                        controller.dispatch(.interaction(.actionSelected(.stop)))
                    }
                }
            }
            .environment(\.colorScheme, .dark)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityIdentifier("island.response-actions")
    }
}

/// The same 80-percent, right-aligned typography renders an actual live draft and
/// a submitted request. Only submission folds it to two lines; no role label.
struct IslandRequestText: View {
    let text: String
    let isExpanded: Bool
    let isDraft: Bool
    var availableWidth: CGFloat = 360
    let onToggle: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Group {
                if isDraft { label }
                else {
                    Button(action: onToggle) { label.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .help(isExpanded ? "Collapse request" : text)
                        .accessibilityLabel(text)
                        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                        .accessibilityHint(isExpanded ? "Collapse request" : "Expand request")
                }
            }
            .frame(width: availableWidth * 0.8, alignment: .trailing)
        }
        .frame(width: availableWidth, alignment: .trailing)
        .accessibilityIdentifier(isDraft ? "island.request.draft" : "island.request.submitted")
    }
    private var label: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(IslandNotchStyle.secondary)
            .lineLimit(isExpanded ? nil : 2).truncationMode(.tail)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}
