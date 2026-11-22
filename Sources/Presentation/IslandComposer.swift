import SwiftUI
import IslandCore
import IslandUI

/// The notch edits the same draft and transfers the same leases as the panel.
/// It opts into keyboard focus only at an editor click, never on hover/arrival.
struct IslandComposer: View {
    @ObservedObject var composer: ComposerModel
    @ObservedObject var presentation: SidePanelPresentation
    @ObservedObject var controller: IslandController
    @ObservedObject var menu: SlashCommandMenu = .init()
    let actions: SidePanelActions
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var editorHeight = IslandLayout.composerMinimumHeight
    @State private var editorFocused = false
    @State private var sendLaunchCount = 0
    private var voiceBusy: Bool { presentation.hasVoiceInput(in: composer) }
    private var commanding: Bool { !voiceBusy && menu.query(in: composer) != nil }
    private var matches: [SlashCommand] { menu.matches(composer: composer, presentation: presentation) }
    private var primary: SidePanelPrimaryAction? {
        if presentation.agent.phase == .stopping { return .forceStop }
        let hasDraft = !commanding && composer.hasDraftInput
        guard hasDraft || presentation.canStop else { return nil }
        return .resolve(hasDraftInput: hasDraft, canStop: presentation.canStop, stopping: false,
                        working: presentation.agent.phase.isRunning)
    }
    private var showFocusBloom: Bool {
        editorFocused && primary == nil && !voiceBusy && controller.state.presentation == .details
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let error = composer.error {
                SignatureIssueRow { Text(error).textSelection(.enabled) }
                    .font(SignatureTypography.font(size: 11.5)).padding(.horizontal, 6)
            } else if composer.isPreparing {
                Text("Preparing…")
                    .font(SignatureTypography.font(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            VStack(alignment: .leading, spacing: 0) {
                if composer.hasVisibleAttachments {
                    ConversationDraftAttachments(composer: composer, onPreview: actions.onPreview,
                        onRetakeScreenshot: actions.onAddScreenshot, onAllowScreenRecording: actions.onAllowScreenRecording,
                        ink: Color(nsColor: IslandDesignTokens.signatureInk))
                        .padding(.horizontal, 8).padding(.top, 6)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    ZStack(alignment: .leading) {
                        if presentation.composerText(for: composer).isEmpty {
                            Text("Ask, or type / for commands")
                                .font(SignatureTypography.font(size: SidePanelTokens.composerSize))
                                .foregroundStyle(Color(nsColor: IslandDesignTokens.signatureInk).opacity(0.3))
                                .allowsHitTesting(false)
                        }
                        SidePanelNativeComposer(text: Binding(get: { presentation.composerText(for: composer) }, set: { composer.text = $0 }),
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
                            }, onHeight: { editorHeight = $0 }, isEditable: composer.canEdit && !voiceBusy,
                            acceptsFocus: controller.state.presentation == .details,
                            onFocusChanged: { editorFocused = $0 },
                            selection: menu.selection, onSelectionChanged: { selection in
                                if menu.selection != selection { menu.selection = selection; menu.index = 0; menu.dismissed = false }
                            },
                            inNotch: true, onBeginEditing: controller.focusComposerEditor)
                            .frame(height: editorHeight)
                            .accessibilityLabel("Message").accessibilityIdentifier("island.composer.editor")
                    }.padding(.leading, 6)
                    ZStack {
                        if showFocusBloom {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        gradient: IslandSignal.listeningGradient,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 24, height: 24)
                                .blur(radius: 7.5)
                                .opacity(0.46)
                                .overlay {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                gradient: IslandSignal.listeningGradient,
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: 8, height: 8)
                                        .blur(radius: 2.2)
                                        .opacity(0.55)
                                }
                                .allowsHitTesting(false)
                                .transition(reduced ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
                        }
                        if let primary {
                            Button { if primary.stops { actions.onStop() } else { send() } } label: {
                                Group {
                                    if primary.stops { SignatureIcon(.stop) }
                                    else { SignatureSendIcon(launchTrigger: sendLaunchCount) }
                                }.frame(width: 26, height: 26)
                            }
                            .buttonStyle(SignatureButtonStyle(primary == .forceStop ? .danger : primary.stops ? .secondary : .solid))
                            .disabled(!primary.stops && (!composer.canSend || voiceBusy))
                            .help(primary.title).accessibilityLabel(primary.title)
                            .transition(reduced ? .identity : .scale(scale: 0.7).combined(with: .opacity))
                        }
                    }
                    .frame(width: 26, height: 26)
                    .padding(.leading, 2).padding(.bottom, 1)
                }
                .padding(.leading, 8).padding(.trailing, 7).padding(.vertical, 6)
            }
            .background(Color(nsColor: IslandDesignTokens.signatureInk).opacity(0.08),
                        in: RoundedRectangle(cornerRadius: IslandLayout.composerCornerRadius))
            .clipShape(RoundedRectangle(cornerRadius: IslandLayout.composerCornerRadius))
            .animation(reduced ? nil : SignatureMotion.spring(0.42), value: primary)
            .animation(reduced ? nil : SignatureMotion.arrive(0.24), value: showFocusBloom)
        }
        .onAppear { synchronizeMenu() }
        .onChange(of: controller.state.presentation) { _, next in
            if next != .details { editorFocused = false }
        }
        .onChange(of: composer.text) { _, _ in menu.index = 0; menu.dismissed = false; synchronizeMenu() }
        .onChange(of: menu.selection) { _, _ in synchronizeMenu() }
        .onChange(of: menu.dismissed) { _, _ in synchronizeMenu() }
        .onChange(of: voiceBusy) { _, _ in synchronizeMenu() }
        .onChange(of: controller.state.snapshot.conversationID) { _, _ in
            menu.selection = nil; menu.index = 0; menu.dismissed = false; synchronizeMenu()
        }
    }
    private func synchronizeMenu() { controller.setCommandText(commanding ? menu.query(in: composer) ?? "" : "") }
    private func chooseCommand() {
        guard commanding, !matches.isEmpty else { return }
        menu.run(matches[min(menu.index, matches.count - 1)], composer: composer, presentation: presentation, actions: actions)
        synchronizeMenu()
    }
    private func send() {
        if commanding { chooseCommand(); return }
        guard composer.canSend, !voiceBusy, presentation.agent.phase != .stopping else { return }
        sendLaunchCount &+= 1
        actions.onSend()
    }
}
