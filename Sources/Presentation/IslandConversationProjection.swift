import Foundation
import SwiftUI
import MarkdownUI
import IslandCore
import IslandUI

/// Project only selected-turn activity; stdout and full tool history stay in the panel.
struct IslandConversationProjection {
    let work: [IslandWorkActivity]
    let request: String
    let requestID: String?
    let response: IslandResponse?
    let previousResponse: IslandResponse?

    static func conversation(_ items: [CodexTimelineItem], statuses: [String: IslandMessageStatus] = [:]) -> [IslandMessage] {
        items.compactMap { item in
            switch item.kind {
            case .user:
                let id: String
                if case .voice(let invocation) = item.origin { id = invocation.uuidString } else { id = item.id }
                let attachments = item.attachments.filter { $0.context == nil }.map(\.name)
                let detail = attachments.joined(separator: " · ")
                return .init(id: id, kind: .user, text: item.text,
                             detail: detail.isEmpty ? nil : detail, status: statuses[item.id])
            case .assistant:
                let draft = item.draft.map { IslandDraft(text: $0, status: item.insertOutcome?.message, outcome: item.insertOutcome?.state.draftOutcome) }
                // What the host did for this answer, one line each. An insert shows on its draft.
                let receipts = item.actions.filter { $0.kind != .insertHere }.map(\.message)
                guard !item.text.isEmpty || draft != nil || !receipts.isEmpty else { return nil }
                return .init(id: item.id, kind: .assistant, text: item.displayText ?? item.text,
                             detail: receipts.isEmpty ? nil : receipts.joined(separator: "\n"), canSpeak: item.status == "completed", draft: draft)
            case .notice:
                guard !item.text.isEmpty else { return nil }
                return .init(id: item.id, kind: item.status == "failed" ? .failure : .notice, text: item.text)
            case .commentary, .tool: return nil
            }
        }
    }

    /// IDs and timeline order belong to the agent. This is a read-only slice,
    /// never a retained second conversation or a string-matched turn binding.
    init(items: [CodexTimelineItem], turns: [CodexTurnInfo], history: [CodexTimelineItem] = [], currentRequestID: String? = nil) {
        let source = history.isEmpty ? items : history
        let user = currentRequestID.flatMap { id in source.first { $0.kind == .user && $0.id == id } }
            ?? items.first { $0.kind == .user }
        request = user?.text ?? ""
        requestID = user?.id
        let requestIndex = user.flatMap { user in source.firstIndex { $0.id == user.id } }
        let selectedIDs = Set(items.map(\.id))
        let candidates = source.enumerated().filter { index, item in
            item.kind == .assistant && !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            selectedIDs.contains(item.id) && user?.turnID == item.turnID &&
            requestIndex.map { index > $0 } == true
        }
        response = candidates.last.flatMap { Self.response(for: $0.element, in: source) }
        let preceding = requestIndex.map { Array(source.prefix($0)) } ?? source
        previousResponse = preceding.last { $0.kind == .assistant && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .flatMap { Self.response(for: $0, in: source) }

        // One current action, not a log. A finished turn cannot retain stale
        // in-progress rows, even if its final tool update arrives late.
        let endedTurns = Set(turns.filter { $0.status != "inProgress" }.map(\.id))
        let currentTools = items.filter {
            $0.kind == .tool && $0.status == "inProgress" &&
            !($0.turnID.map { endedTurns.contains($0) } ?? false)
        }
        work = currentTools.suffix(1).map { item in
            let presentation = item.toolPresentation
            let title = item.toolActivityTitle
            let symbol: String = switch presentation.kind {
            case .command: "terminal"
            case .webSearch: "magnifyingglass"
            case .file: "doc.text"
            case .image: "photo"
            case .computer: "cursorarrow"
            case .other: "gearshape"
            }
            return .init(id: item.id, title: title, symbol: symbol)
        }
    }
    static func response(for answer: CodexTimelineItem, in source: [CodexTimelineItem]) -> IslandResponse? {
        guard let index = source.firstIndex(where: { $0.id == answer.id }),
              let user = source.prefix(index).last(where: { $0.kind == .user && $0.turnID == answer.turnID }) else { return nil }
        return .init(id: answer.id, requestID: user.id, request: user.text, text: answer.displayText ?? answer.text,
                     canSpeak: answer.status == "completed")
    }
}

extension HostActionOutcome.State {
    var draftOutcome: IslandDraft.Outcome {
        switch self {
        case .done: .inserted
        case .unconfirmed: .unconfirmed
        case .failed: .failed
        }
    }
}

/// Same Markdown parser and bounded media loaders as the conversation panel.
/// No code/media-specific speech cues or event bursts are generated here.
struct IslandResponseView: View {
    let text: String
    var baseURL = URL(fileURLWithPath: "/", isDirectory: true)
    var body: some View {
        Markdown(MathRendering.content(text), baseURL: baseURL).markdownTheme(.notch)
            .markdownImageProvider(NotchImageProvider())
            .markdownInlineImageProvider(SidePanelInlineImageProvider())
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                ["https", "http"].contains(url.scheme ?? "") ? .systemAction : .discarded
            })
    }
}
private struct NotchImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        SidePanelMarkdownBlock {
            if let url, let formula = MarkdownFormula(url: url) { MarkdownEquationView(formula: formula) }
            else if let url { SidePanelImageView(url: url).frame(maxWidth: .infinity).frame(maxHeight: 160).clipped() }
            else { Text("Image unavailable").font(.system(size: 12)) }
        }
    }
}
private extension Theme {
    static var notch: Theme {
        Theme.basic
            .text { FontFamily(.custom(SignatureTypography.native(size: 13.5).familyName ?? "Geist")); FontSize(13.5); ForegroundColor(Color(nsColor: IslandDesignTokens.signatureInk)) }
            .link { ForegroundColor(Color(nsColor: IslandDesignTokens.signatureInk)); UnderlineStyle(.single) }
            .code { FontFamily(.custom(SignatureTypography.native(size: 12, mono: true).familyName ?? "Geist Mono")); FontSize(12); BackgroundColor(.white.opacity(0.08)) }
            .heading1 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle { FontSize(16); FontWeight(.medium) }.markdownMargin(top: 8, bottom: 8) } }
            .heading2 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle { FontSize(14); FontWeight(.medium) }.markdownMargin(top: 8, bottom: 8) } }
            .heading3 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle { FontSize(13); FontWeight(.medium) } } }
            .table { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { ScrollView(.horizontal) { label.content.markdownTableBorderStyle(.init(color: .white.opacity(0.2))).markdownTableBackgroundStyle(.alternatingRows(.clear, .white.opacity(0.04))) } } }
            .codeBlock { configuration in
                let label = sidePanelStyleLabel(configuration.label)
                let language = configuration.language ?? "Code"
                return SidePanelMarkdownBlock {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        ScrollView(.horizontal) { label.content.markdownTextStyle { FontFamily(.custom(SignatureTypography.native(size: 12, mono: true).familyName ?? "Geist Mono")); FontSize(12) }.fixedSize(horizontal: true, vertical: false) }
                    }.padding(8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
    }
}
