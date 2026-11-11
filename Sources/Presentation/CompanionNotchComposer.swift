import SwiftUI
import MVCIslandCore
import MVCIslandUI

/// The notch edits the same draft and transfers the same leases as the panel.
/// It opts into keyboard focus only at an editor click, never on hover/arrival.
struct CompanionNotchComposer: View {
    @ObservedObject var composer: SidePanelComposerModel
    @ObservedObject var presentation: SidePanelPresentation
    @ObservedObject var controller: MVCIslandController
    @ObservedObject var menu: CompanionCommandMenu = .init()
    let actions: SidePanelActions
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var editorHeight = IslandLayout.composerMinimumHeight
    private var commanding: Bool { menu.query(in: composer) != nil }
    private var matches: [SidePanelCommand] { menu.matches(composer: composer, presentation: presentation) }
    private var primary: SidePanelPrimaryAction? {
        if presentation.agent.phase == .stopping { return .forceStop }
        let hasDraft = !commanding && composer.hasDraftInput
        guard hasDraft || presentation.canStop else { return nil }
        return .resolve(hasDraftInput: hasDraft, canStop: presentation.canStop, stopping: false,
                        working: presentation.agent.phase.isRunning)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let error = composer.error {
                Text(error).font(SignatureTypography.font(size: 11.5))
                    .foregroundStyle(Color(nsColor: IslandDesignTokens.signatureFailure))
                    .textSelection(.enabled).padding(.horizontal, 6)
            } else if !composer.attachments.isEmpty || !composer.skills.isEmpty || composer.context != nil || composer.isPreparing {
                Text(composer.isPreparing ? "Preparing context…" : "Context attached · /panel to review")
                    .font(SignatureTypography.font(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ZStack(alignment: .leading) {
                    if composer.displayText.isEmpty {
                        Text("Ask, or type / for commands")
                            .font(SignatureTypography.font(size: 13))
                            .foregroundStyle(Color(nsColor: IslandDesignTokens.signatureInk).opacity(0.3))
                            .allowsHitTesting(false)
                    }
                    SidePanelNativeComposer(text: Binding(get: { composer.displayText }, set: { composer.text = $0 }),
                        focusRequest: presentation.focusRequest, commandsVisible: commanding,
                        onSend: send, onMoveCommand: { menu.index = min(max(0, menu.index + $0), max(0, matches.count - 1)) },
                        onChooseCommand: chooseCommand,
                        onDismissCommands: { menu.dismissed = true },
                        onFiles: { files in
                            let draft = composer.draftID
                            Task { await composer.stageFiles(files, draftID: draft) }
                        }, onImage: { data in
                            let draft = composer.draftID
                            Task { await composer.stagePastedImage(data, draftID: draft) }
                        }, onHeight: { editorHeight = $0 }, isEditable: composer.canEdit && !controller.state.snapshot.isVoiceDraft,
                        acceptsFocus: controller.state.presentation == .details,
                        selection: menu.selection, onSelectionChanged: { selection in
                            if menu.selection != selection { menu.selection = selection; menu.index = 0; menu.dismissed = false }
                        },
                        inNotch: true, onBeginEditing: controller.focusComposerEditor)
                        .frame(height: editorHeight)
                        .accessibilityLabel("Message").accessibilityIdentifier("island.composer.editor")
                }.padding(.leading, 6)
                if let primary {
                    Button { if primary.stops { actions.onStop() } else { send() } } label: {
                        SignatureIcon(primary.stops ? .stop : .send).frame(width: 26, height: 26)
                    }
                    .buttonStyle(SignatureButtonStyle(primary == .forceStop ? .danger : primary.stops ? .secondary : .solid))
                    .disabled(!primary.stops && (!composer.canSend || controller.state.snapshot.isVoiceDraft))
                    .help(primary.title).accessibilityLabel(primary.title)
                    .transition(reduced ? .identity : .scale(scale: 0.7).combined(with: .opacity))
                    .padding(.leading, 2).padding(.bottom, 1)
                }
            }
            .padding(.leading, 8).padding(.trailing, 7).padding(.vertical, 6)
            .background(Color(nsColor: IslandDesignTokens.signatureInk).opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 13))
            .animation(reduced ? nil : SignatureMotion.spring(0.42), value: primary)
        }
        .onAppear { synchronizeMenu() }
        .onChange(of: composer.text) { _, _ in menu.index = 0; menu.dismissed = false; synchronizeMenu() }
        .onChange(of: menu.selection) { _, _ in synchronizeMenu() }
        .onChange(of: menu.dismissed) { _, _ in synchronizeMenu() }
        .onChange(of: composer.canEdit) { _, _ in synchronizeMenu() }
        .onChange(of: controller.state.snapshot.conversationID) { _, _ in
            menu.selection = nil; menu.index = 0; menu.dismissed = false; synchronizeMenu()
        }
    }
    private func synchronizeMenu() { controller.setCommandText(menu.query(in: composer) ?? "") }
    private func chooseCommand() {
        guard !matches.isEmpty else { return }
        menu.run(matches[min(menu.index, matches.count - 1)], composer: composer, presentation: presentation, actions: actions)
        synchronizeMenu()
    }
    private func send() {
        if commanding { chooseCommand(); return }
        guard composer.canSend, !controller.state.snapshot.isVoiceDraft, presentation.agent.phase != .stopping else { return }
        actions.onSend()
    }
}
