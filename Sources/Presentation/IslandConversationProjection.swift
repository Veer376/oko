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

    static func conversation(
        _ items: [AgentTimelineItem],
        turns: [AgentTurnInfo] = [],
        statuses: [String: IslandMessageStatus] = [:],
        okoBlocks: [String: IslandActivityBlock] = [:],
        keptCanvases: [String: [IslandCanvasRef]] = [:]
    ) -> [IslandMessage] {
        let turnByID = Dictionary(uniqueKeysWithValues: turns.map { ($0.id, $0) })
        var result: [IslandMessage] = []
        var pendingTools: [AgentTimelineItem] = []
        var lastUserID: String?
        var lastUserTurnID: String?
        var activitySegmentsForLastUser = 0
        var sawAssistantSinceLastUser = false
        var emittedOkoTurnKeys: Set<String> = []

        func resolveTurnKey(turnID: String?, fallbackUserID: String?) -> String? {
            if let turnID, okoBlocks[turnID] != nil || keptCanvases[turnID] != nil { return turnID }
            if let fallbackUserID, okoBlocks[fallbackUserID] != nil || keptCanvases[fallbackUserID] != nil { return fallbackUserID }
            return turnID ?? fallbackUserID
        }

        /// One group of steps becomes one activity block. In a running turn only the
        /// newest group is live: a group cut off by a follow-up (`endedByFollowUp`) has
        /// been left behind, and stays live only while one of its own steps still runs.
        ///
        ///   user ─ step ─ step ─ follow-up ─ step …      (one turn, still in progress)
        ///          └─ "Worked" ──┘           └─ "Thinking"
        func flushTools(endedByAssistant: Bool, endedByFollowUp: Bool = false) {
            guard !pendingTools.isEmpty else { return }
            let batch = pendingTools
            pendingTools.removeAll(keepingCapacity: true)
            let turnID = batch.first?.turnID
            let owner = turnID.flatMap { turnByID[$0] } ?? batch.first?.turn
            let baseID = lastUserID ?? turnID ?? batch.first!.id
            let blockID = activitySegmentsForLastUser == 0 ? "activity:\(baseID)" : "activity:\(baseID):\(activitySegmentsForLastUser)"
            activitySegmentsForLastUser += 1
            let status: IslandActivityBlock.Status
            if endedByAssistant {
                status = .completed
            } else if endedByFollowUp, owner?.status == "inProgress" {
                status = batch.contains { $0.status == "inProgress" } ? .working : .completed
            } else if owner?.status == "inProgress" || (owner == nil && batch.contains(where: { $0.status == "inProgress" })) {
                status = .working
            } else if owner?.status == "failed" {
                status = .failed
            } else if owner?.status == "interrupted" {
                status = .interrupted
            } else {
                status = .completed
            }
            let mapped = batch.map(Self.workActivity(for:))
            result.append(.init(id: blockID, kind: .activity, text: "",
                                activity: .init(id: blockID, status: status, items: mapped)))
        }

        func flushOkoBlockIfNeeded(for turnKey: String?) {
            guard let turnKey, !emittedOkoTurnKeys.contains(turnKey), let block = okoBlocks[turnKey] else { return }
            emittedOkoTurnKeys.insert(turnKey)
            result.append(.init(id: block.id, kind: .activity, text: "", activity: block))
        }

        for item in items {
            switch item.kind {
            case .user:
                flushTools(endedByAssistant: false, endedByFollowUp: item.turnID != nil && item.turnID == pendingTools.first?.turnID)
                flushOkoBlockIfNeeded(for: resolveTurnKey(turnID: lastUserTurnID, fallbackUserID: lastUserID))
                let id: String
                switch item.origin {
                case .voice(let invocation): id = invocation.uuidString
                case .hostEvent(let event): id = event.id.uuidString
                case .composer: id = item.id
                }
                if case .hostEvent(let event) = item.origin {
                    let echo = OkoActionPresentation.userAction(from: event, rawText: item.text)
                    result.append(.init(id: id, kind: .userAction, text: event.summary, userAction: echo))
                } else if let hostSummary = HostEventEnvelope.displaySummary(for: item.text) {
                    let echo = OkoActionPresentation.userAction(fromRawHostEvent: item.text, fallbackSummary: hostSummary)
                    result.append(.init(id: id, kind: .userAction, text: hostSummary, userAction: echo))
                } else {
                    let attachments = item.attachments.filter { $0.context == nil }.map(\.name)
                    let detail = attachments.joined(separator: " · ")
                    result.append(.init(id: id, kind: .user, text: item.text,
                                        detail: detail.isEmpty ? nil : detail, status: statuses[item.id]))
                }
                lastUserID = id
                lastUserTurnID = item.turnID
                activitySegmentsForLastUser = 0
                sawAssistantSinceLastUser = false
            case .assistant:
                let draft = item.draft.map { IslandDraft(text: $0, status: item.insertOutcome?.message, outcome: item.insertOutcome?.state.draftOutcome) }
                let turnKey = resolveTurnKey(turnID: item.turnID ?? lastUserTurnID, fallbackUserID: lastUserID)
                let hasOkoBlock = turnKey.flatMap { okoBlocks[$0] } != nil
                let canvases = turnKey.flatMap { keptCanvases[$0] } ?? []
                // What the host did for this answer, one line each. An insert shows on its draft.
                // When Working Block 2 owns the oko actions, suppress redundant raw action receipts unless failed.
                let receipts = item.actions.filter {
                    $0.kind != .insertHere && (!hasOkoBlock || $0.state == .failed)
                }.map(\.message)
                guard !item.text.isEmpty || draft != nil || !receipts.isEmpty || hasOkoBlock || !canvases.isEmpty else { continue }
                flushTools(endedByAssistant: true)
                sawAssistantSinceLastUser = true
                if !item.text.isEmpty || draft != nil || !receipts.isEmpty || !canvases.isEmpty {
                    result.append(.init(id: item.id, kind: .assistant, text: item.displayText ?? item.text,
                                        detail: receipts.isEmpty ? nil : receipts.joined(separator: "\n"),
                                        canSpeak: item.status == "completed", draft: draft, keptCanvases: canvases))
                }
                flushOkoBlockIfNeeded(for: turnKey)
            case .notice:
                guard !item.text.isEmpty else { continue }
                flushTools(endedByAssistant: false)
                result.append(.init(id: item.id, kind: item.status == "failed" ? .failure : .notice, text: item.text))
            case .tool:
                if let existingTurn = pendingTools.first?.turnID, existingTurn != item.turnID {
                    flushTools(endedByAssistant: false)
                }
                pendingTools.append(item)
            case .commentary:
                continue
            }
        }
        flushTools(endedByAssistant: false)
        flushOkoBlockIfNeeded(for: resolveTurnKey(turnID: lastUserTurnID, fallbackUserID: lastUserID))
        if let userID = lastUserID, let turnID = lastUserTurnID,
           turnByID[turnID]?.status == "inProgress",
           activitySegmentsForLastUser == 0, !sawAssistantSinceLastUser,
           !emittedOkoTurnKeys.contains(turnID), !emittedOkoTurnKeys.contains(userID) {
            let blockID = "activity:\(userID)"
            result.append(.init(id: blockID, kind: .activity, text: "",
                                activity: .init(id: blockID, status: .working, items: [])))
        }
        return result
    }

    private static func workActivity(for item: AgentTimelineItem) -> IslandWorkActivity {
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
        return .init(id: item.id, title: title, symbol: symbol, status: item.status)
    }

    /// IDs and timeline order belong to the agent. This is a read-only slice,
    /// never a retained second conversation or a string-matched turn binding.
    init(items: [AgentTimelineItem], turns: [AgentTurnInfo], history: [AgentTimelineItem] = [], currentRequestID: String? = nil) {
        let source = history.isEmpty ? items : history
        let user = currentRequestID.flatMap { id in source.first { $0.kind == .user && $0.id == id } }
            ?? items.first { $0.kind == .user }
        request = user.map(Self.displayRequestText) ?? ""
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
            Self.workActivity(for: item)
        }
    }
    static func response(for answer: AgentTimelineItem, in source: [AgentTimelineItem]) -> IslandResponse? {
        guard let index = source.firstIndex(where: { $0.id == answer.id }),
              let user = source.prefix(index).last(where: { $0.kind == .user && $0.turnID == answer.turnID }) else { return nil }
        return .init(id: answer.id, requestID: user.id, request: Self.displayRequestText(user), text: answer.displayText ?? answer.text,
                     canSpeak: answer.status == "completed")
    }

    private static func displayRequestText(_ user: AgentTimelineItem) -> String {
        if case .hostEvent(let event) = user.origin { return event.summary }
        return HostEventEnvelope.displaySummary(for: user.text) ?? user.text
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
