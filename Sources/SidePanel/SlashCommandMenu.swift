import AppKit
import SwiftUI
import IslandUI

/// Selection belongs to the editor surface; catalog, token edits and effects are
/// shared by the panel and notch. The draft and provider choices keep their owners.
@MainActor
final class SlashCommandMenu: ObservableObject {
    @Published var selection: NSRange?
    @Published var index = 0
    @Published var dismissed = false

    func query(in composer: ComposerModel) -> String? {
        guard composer.canEdit, !dismissed else { return nil }
        return SlashCommand.token(in: composer.text, selection: selection)?.query
    }
    func matches(composer: ComposerModel, presentation: SidePanelPresentation) -> [SlashCommand] {
        guard let query = query(in: composer) else { return [] }
        return SlashCommand.matching(query, skills: presentation.availableSkills,
            models: presentation.modelChoices, thinking: presentation.thinkingChoices, chats: presentation.timeline.chats)
    }
    func run(_ command: SlashCommand, composer: ComposerModel,
             presentation: SidePanelPresentation, actions: SidePanelActions) {
        if let caret = Self.perform(command, selection: selection, composer: composer, presentation: presentation, actions: actions) {
            selection = caret; index = 0; dismissed = false
        }
    }

    /// Return the new caret only after an accepted action. Failed model changes
    /// leave both the token and surrounding draft available for correction.
    static func perform(_ command: SlashCommand, selection: NSRange?, composer: ComposerModel,
                        presentation: SidePanelPresentation, actions: SidePanelActions) -> NSRange? {
        guard composer.canEdit, command.isEnabled(in: presentation),
              let token = SlashCommand.token(in: composer.text, selection: selection) else { return nil }
        if command == .model || command == .thinking || command == .history {
            let replacement = command.title + " "
            composer.text = (composer.text as NSString).replacingCharacters(in: token.range, with: replacement)
            presentation.focusRequest = UUID()
            return .init(location: token.range.location + (replacement as NSString).length, length: 0)
        }
        if case .modelChoice(let choice) = command, !actions.onSelectModel(choice.selection) { return nil }
        if case .thinkingChoice(let choice) = command, !actions.onSelectThinking(choice.selection) { return nil }
        let answer = presentation.timeline.items.last { $0.kind == .assistant && !$0.text.isEmpty }
        composer.text = (composer.text as NSString).replacingCharacters(in: token.range, with: "")
        switch command {
        case .new: actions.onNewConversation()
        case .conversation(let chat): actions.onSelectChat(chat.id)
        case .copy:
            if let answer { ClipboardCopy.write(answer.text) }
        case .speak: if let answer { actions.onSpeak(answer) }
        case .stop: actions.onStop()
        case .panel: actions.onOpenPanel()
        case .settings: actions.onOpenSettings()
        case .context: actions.onAddContext()
        case .screenshot: actions.onAddScreenshot()
        case .image: pickFiles(imagesOnly: true, composer: composer, presentation: presentation)
        case .file: pickFiles(imagesOnly: false, composer: composer, presentation: presentation)
        case .refreshSkills: actions.onLoadSkills()
        case .refreshModels: actions.onRefreshModels()
        case .skill(let skill): composer.selectSkill(skill)
        case .model, .thinking, .history, .modelChoice, .thinkingChoice, .notice: break
        }
        presentation.focusRequest = UUID()
        return .init(location: min(token.range.location, (composer.text as NSString).length), length: 0)
    }

    static func pickFiles(imagesOnly: Bool, composer: ComposerModel, presentation: SidePanelPresentation) {
        let draftID = composer.draftID
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false; picker.canChooseFiles = true; picker.allowsMultipleSelection = true
        if imagesOnly { picker.allowedContentTypes = [.image] }
        Task { @MainActor in
            await composer.stageResolvedFiles(draftID: draftID, emptyIsCancellation: true) {
                await withCheckedContinuation { continuation in
                    picker.begin { response in continuation.resume(returning: response == .OK ? picker.urls : []) }
                }
            }
            if composer.draftID == draftID { presentation.focusRequest = UUID() }
        }
    }
}

extension SlashCommand {
    @MainActor func isEnabled(in presentation: SidePanelPresentation) -> Bool {
        guard isEnabled(canSelectModel: presentation.canSelectModel) else { return false }
        let answer = presentation.timeline.items.last { $0.kind == .assistant && !$0.text.isEmpty }
        switch self {
        case .new, .history, .conversation: return presentation.timeline.canNavigate && presentation.activity.canNavigate
        case .copy: return answer != nil
        case .speak: return answer?.status == "completed" && presentation.playingMessageID == nil &&
            !presentation.voice.microphoneActive && ![.preparing, .listening].contains(presentation.voice.phase)
        case .stop: return presentation.canStop
        default: return true
        }
    }
    var signatureIcon: SignatureIcon.Name {
        switch self {
        case .new: .compose; case .copy: .copy; case .speak: .speak; case .stop: .stop
        case .history, .conversation: .history; case .panel: .hide; case .settings: .settings
        case .context, .screenshot: .window; case .image: .image; case .file: .file
        case .model, .modelChoice, .thinking, .thinkingChoice, .refreshModels: .tool
        case .refreshSkills, .skill: .skill
        case .notice: .search
        }
    }
    var notchTitle: String {
        switch self {
        case .new: "New conversation"; case .copy: "Copy last answer"; case .speak: "Speak last answer"
        case .stop: "Stop"; case .history: "History"; case .panel: "Open the panel"; case .settings: "Settings"
        case .context: "Add window context"; case .screenshot: "Add screenshot"; case .image: "Add image"; case .file: "Add file"
        case .model: "Model"; case .thinking: "Thinking"; case .refreshSkills: "Refresh skills"; case .refreshModels: "Refresh models"
        case .skill(let skill): skill.name
        default: title
        }
    }
    var notchDetail: String {
        switch self {
        case .conversation, .modelChoice: detail
        case .thinkingChoice, .notice: ""
        case .skill(let skill): skill.description
        default: "/" + rawValue
        }
    }
}

struct IslandSlashMenu: View {
    @ObservedObject var menu: SlashCommandMenu
    @ObservedObject var composer: ComposerModel
    @ObservedObject var presentation: SidePanelPresentation
    let actions: SidePanelActions
    let height: CGFloat
    @State private var hoverGate = IslandPointerHoverGate()
    private var matches: [SlashCommand] { menu.matches(composer: composer, presentation: presentation) }
    var body: some View {
        let rows = matches
        let selected = rows.indices.contains(menu.index) ? rows[menu.index].id : rows.first?.id
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if rows.isEmpty {
                        Text("No matching commands or skills").font(SignatureTypography.font(size: 13)).opacity(0.5).padding(12)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, command in
                        Button { menu.run(command, composer: composer, presentation: presentation, actions: actions) } label: {
                            HStack(spacing: 10) {
                                SignatureIcon(command.signatureIcon)
                                Text(command.notchTitle).lineLimit(1)
                                if command.isSelected { SignatureIcon(.check).scaleEffect(0.75) }
                                Spacer(minLength: 8)
                                Text(command.notchDetail).font(SignatureTypography.font(size: 11.5))
                                    .foregroundStyle(Color(nsColor: IslandDesignTokens.signatureInk).opacity(0.45))
                                    .lineLimit(1).truncationMode(.tail)
                            }.font(SignatureTypography.font(size: 13)).padding(.horizontal, 10).frame(height: 34)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(SignatureButtonStyle(selected: command.id == selected))
                            .disabled(!command.isEnabled(in: presentation))
                            .help(command.detail).accessibilityLabel(command.notchTitle + " " + command.notchDetail)
                            .onContinuousHover { phase in
                                if case .active = phase, hoverGate.shouldSelect(at: NSEvent.mouseLocation) {
                                    menu.index = index
                                }
                            }
                            .id(command.id)
                    }
                }.padding(.horizontal, 4).padding(.vertical, 8)
                    .frame(minHeight: height, alignment: .bottom)
            }.scrollIndicators(.hidden)
                .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
        }.frame(height: height).clipped().accessibilityIdentifier("island.commands")
            .onAppear {
                hoverGate.arm(at: NSEvent.mouseLocation)
                actions.onPrepareCommands()
            }
            .onChange(of: rows.map(\.id)) { _, _ in
                hoverGate.arm(at: NSEvent.mouseLocation)
            }
    }
}
