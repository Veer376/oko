import Foundation
import SwiftUI
import MarkdownUI
import MVCIslandCore

/// Project only selected-turn activity; stdout and full tool history stay in the panel.
struct CompanionNotchContent {
    let work: [IslandWorkActivity]
    let worked: String?
    init(items: [CodexTimelineItem], turns: [CodexTurnInfo]) {
        let tools = items.filter { $0.kind == .tool }
        work = tools.filter { !["completed", "failed", "interrupted", "cancelled"].contains($0.status) }.suffix(2).map { item in
            let command = item.tool?.family == "commandExecution" ? item.tool?.arguments["command"].string ?? item.title : ""
            return .init(id: item.id, title: command.isEmpty ? item.title : "Running command", command: Self.safeCommand(command))
        }
        if work.isEmpty, !tools.isEmpty {
            let info = turns.first { $0.id == tools.last?.turnID }
            let duration = info.flatMap { $0.status == "inProgress" ? nil : SidePanelActivity.duration($0, now: .now) }
            worked = duration.map { "Worked · \($0)" } ?? "Worked"
        } else { worked = nil }
    }
    static func safeCommand(_ command: String) -> String {
        let safe = DiagnosticRedactor().redact(command)
        let pattern = #"\b([A-Za-z_][A-Za-z0-9_]*=)(?:'[^']*'|"[^"]*"|[^\s]+)"#
        return String(safe.replacingOccurrences(of: pattern, with: "$1…", options: .regularExpression).prefix(240))
    }
}

/// Same Markdown parser and bounded media loaders as the conversation panel.
/// No code/media-specific speech cues or event bursts are generated here.
struct CompanionNotchResponse: View {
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
            .text { FontSize(13); ForegroundColor(.white.opacity(0.9)) }
            .link { ForegroundColor(Color(red: 0.65, green: 0.66, blue: 1)) }
            .code { FontFamilyVariant(.monospaced); FontSize(12); BackgroundColor(.white.opacity(0.08)) }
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
                        ScrollView(.horizontal) { label.content.markdownTextStyle { FontFamilyVariant(.monospaced); FontSize(12) }.fixedSize(horizontal: true, vertical: false) }
                    }.padding(8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
    }
}
