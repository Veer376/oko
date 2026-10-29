import AppKit
import SwiftUI
import MarkdownUI
import UniformTypeIdentifiers
import MVCIslandUI

struct SidePanelView: View {
    @ObservedObject var composer: SidePanelComposerModel
    @ObservedObject var presentation: SidePanelPresentation
    let actions: SidePanelActions
    let onClose: () -> Void
    var settingsContent: @MainActor () -> AnyView = { AnyView(EmptyView()) }
    @State private var preview: SidePanelPreview?
    @State private var visibleHistory = SidePanelTokens.historyBatch
    @State private var following = true
    @State private var detailsHeight: CGFloat = 80
    @State private var composerHeight = SidePanelTokens.composerMinimumHeight
    @State private var commandIndex = 0
    @State private var commandsDismissed = false
    @State private var dropTargeted = false
    @State private var editorFocused = false
    @State private var voiceHovered = false
    @State private var sendHovered = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var commands: [SidePanelCommand] { commandsDismissed || !composer.canEdit ? [] : SidePanelCommand.matching(composer.text, skills: presentation.availableSkills) }
    private var transientVoice: Bool {
        if composer.voiceAppend != nil { return true }
        guard case .voice = presentation.contentFocus else { return false }
        return [.preparing, .listening, .finalizing].contains(presentation.voice.phase)
    }
    private var plainTurn: CodexTurnInfo? {
        guard let turn = presentation.timeline.turns.last,
              !SidePanelActivity.hasActivity(presentation.timeline.items.filter { $0.turnID == turn.id }) else { return nil }
        return turn
    }
    private var active: Bool { [.connecting, .working, .awaitingInput, .stopping].contains(presentation.agent.phase) }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header(width: geometry.size.width)
                ZStack {
                    // Keep the native editor and scroll view mounted while Settings
                    // occupies the same content plane. Hiding never transfers a draft.
                    VStack(spacing: 0) {
                        transcript
                        if let store = presentation.interactions {
                            SidePanelRequestCard(store: store, actions: actions)
                                .padding(.horizontal, SidePanelTokens.inset)
                                .padding(.top, 8)
                        }
                        composerArea(availableHeight: geometry.size.height, availableWidth: geometry.size.width)
                    }
                    .opacity(presentation.settingsPresented ? 0 : 1)
                    .allowsHitTesting(!presentation.settingsPresented)
                    .disabled(presentation.settingsPresented)
                    .accessibilityHidden(presentation.settingsPresented)
                    settingsContent()
                        .opacity(presentation.settingsPresented ? 1 : 0)
                        .allowsHitTesting(presentation.settingsPresented)
                        .disabled(!presentation.settingsPresented)
                        .accessibilityHidden(!presentation.settingsPresented)
                }
            }
        }
        .font(SidePanelTokens.body)
        .foregroundStyle(Color(nsColor: SidePanelTokens.ink))
        .background {
            Color(nsColor: SidePanelTokens.canvas)
            if !reduceTransparency {
                VStack { LinearGradient(colors: [Color(nsColor: SidePanelTokens.accent).opacity(0.045), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 110); Spacer(minLength: 0) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SidePanelTokens.radius))
        .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.radius)
            .strokeBorder(Color(nsColor: dropTargeted ? SidePanelTokens.accent : SidePanelTokens.border).opacity(dropTargeted ? 1 : 0.55), lineWidth: 1))
        .ignoresSafeArea(.container, edges: .top)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted, perform: receiveDrop)
        .sheet(item: $preview) { item in SidePanelPreviewView(preview: item) { preview = nil } }
        .onChange(of: presentation.settingsPresented) { _, open in
            preview = nil
            if !open { presentation.focusRequest = UUID() }
        }
        .onChange(of: presentation.visible) { _, visible in if !visible { preview = nil } }
        .onChange(of: presentation.timeline.conversationID) { _, _ in
            visibleHistory = SidePanelTokens.historyBatch; following = true; preview = nil
        }
        .onChange(of: composer.text) { _, _ in commandIndex = 0; commandsDismissed = false }
    }
    private func header(width: CGFloat) -> some View {
        HStack(spacing: 9) {
            if presentation.settingsPresented {
                SidePanelGlassGroup {
                    Button { presentation.settingsPresented = false } label: { Image(systemName: "arrow.left") }
                        .buttonStyle(SidePanelToolbarButtonStyle()).help("Back to conversation")
                        .accessibilityLabel("Back to conversation")
                    Text("Settings").font(SidePanelTokens.label).padding(.trailing, 10)
                }
            } else {
                SidePanelGlassGroup {
                    Menu { Button("Workspace selection · Coming soon") {}.disabled(true) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "sidebar.left").font(.system(size: 13))
                            Text(workspaceName).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.down").font(.system(size: 9))
                        }.font(.system(size: 12)).padding(.horizontal, 8).frame(height: 30)
                    }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                        .font(.system(size: 12)).controlSize(.small)
                        .frame(width: min(146, max(88, workspaceName.size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 76)), height: 30)
                        .help(presentation.timeline.workspace).accessibilityLabel("Workspace: " + workspaceName)
                }
            }
            Spacer(minLength: 0)
            if !presentation.settingsPresented {
                SidePanelGlassGroup {
                    Menu {
                        ForEach(presentation.timeline.chats) { chat in
                            Button { actions.onSelectChat(chat.id) } label: {
                                Text("\(chat.preview.isEmpty ? "New conversation" : String(chat.preview.prefix(60))) · \(URL(fileURLWithPath: chat.workspace).lastPathComponent) · \(chat.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                            }
                        }
                    } label: { Image(systemName: "clock.arrow.circlepath").frame(width: 30, height: 30) }
                        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                        .frame(width: 30, height: 30)
                        .disabled(!presentation.timeline.canNavigate || presentation.timeline.chats.isEmpty)
                        .help("Conversation history").accessibilityLabel("Conversation history")
                    Button { preview = nil; actions.onNewConversation() } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(SidePanelToolbarButtonStyle())
                        .help("New conversation").accessibilityLabel("New conversation").disabled(!presentation.timeline.canNavigate)
                }
            }
            SidePanelGlassGroup {
                Button {
                    if presentation.settingsPresented { presentation.settingsPresented = false }
                    else { actions.onOpenSettings() }
                } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(SidePanelToolbarButtonStyle(selected: presentation.settingsPresented))
                    .help("Settings").accessibilityLabel("Settings")
                    .accessibilityAddTraits(presentation.settingsPresented ? .isSelected : [])
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(SidePanelToolbarButtonStyle())
                    .help("Hide panel · Control Space").accessibilityLabel("Hide conversation panel")
            }
        }
        .padding(.horizontal, width <= 420 ? 9 : width <= 580 ? 11 : 18)
        .frame(width: width, height: SidePanelTokens.toolbarHeight)
        .background(PanelDragHandle())
        .background(alignment: .top) {
            LinearGradient(colors: [Color(nsColor: SidePanelTokens.accent).opacity(reduceTransparency ? 0 : 0.035), .clear], startPoint: .top, endPoint: .bottom)
        }
        .zIndex(3)
    }
    private var transcript: some View {
        GeometryReader { viewport in
            // Native creation begins at zero size. Snapshot geometry before
            // escaping lazy builders; geometry sizes the content, while data
            // alone decides whether the empty-state content is mounted.
            let viewportSize = viewport.size
            let entries = SidePanelActivity.entries(Array(presentation.timeline.items.suffix(visibleHistory)), turns: presentation.timeline.turns)
            let layout = PanelLayoutDiagnostic(rawCount: presentation.timeline.items.count,
                renderedCount: entries.count,
                loading: presentation.timeline.isLoading, viewportWidth: Double(viewportSize.width),
                viewportHeight: Double(viewportSize.height), settingsPresented: presentation.settingsPresented,
                greetingVisible: presentation.timeline.items.isEmpty && !presentation.timeline.isLoading && viewportSize.height > 0)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: SidePanelTokens.rowGap) {
                        if presentation.timeline.items.count > visibleHistory {
                            Button("Show earlier messages") { visibleHistory += SidePanelTokens.historyBatch }
                                .font(SidePanelTokens.caption).frame(maxWidth: .infinity)
                        }
                        if presentation.timeline.isLoading {
                            HStack { ProgressView().controlSize(.small); Text("Loading conversation…") }
                                .font(SidePanelTokens.caption)
                        }
                        if presentation.timeline.items.isEmpty && !presentation.timeline.isLoading {
                            VStack(alignment: .leading, spacing: 22) {
                                SidePanelSignalMark(large: true)
                                Text(presentation.activity.greeting).font(.system(size: 26, weight: .medium))
                                    .tracking(-0.8).fixedSize(horizontal: false, vertical: true)
                                if let recent = presentation.timeline.chats.first(where: { $0.id != presentation.timeline.conversationID && !$0.preview.isEmpty }) {
                                    Button { actions.onSelectChat(recent.id) } label: {
                                        HStack(spacing: 7) {
                                            Text("Continue " + String(recent.preview.prefix(44))).lineLimit(1)
                                            Image(systemName: "arrow.up.right").font(.system(size: 10))
                                        }.font(.system(size: 12))
                                    }.buttonStyle(.plain).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                                }
                            }.frame(maxWidth: .infinity, minHeight: max(0, viewportSize.height - 60), alignment: .leading)
                                .padding(.horizontal, 12)
                        }
                        ForEach(entries) { entry in
                            if entry.isActivity {
                                SidePanelWorkingRow(entry: entry, presentation: presentation, onPreview: { preview = $0 })
                            } else if let item = entry.items.first {
                                SidePanelMessageRow(item: item, markdown: presentation.markdown(for: item),
                                    presentation: presentation, actions: actions, onPreview: { preview = $0 },
                                    availableWidth: max(0, viewportSize.width - readingInset(viewportSize.width) * 2))
                            }
                        }
                        if let turn = plainTurn {
                            if active { ProgressView().controlSize(.small).accessibilityLabel("Responding") }
                            else if turn.status == "failed" || turn.status == "interrupted" {
                                Text(turn.status == "failed" ? "Failed" : "Interrupted")
                                    .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                            }
                        }
                        if let error = presentation.timeline.error {
                            SidePanelErrorText(text: error)
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .padding(.horizontal, readingInset(viewportSize.width))
                    .padding(.top, viewportSize.width <= 420 ? 23 : 29).padding(.bottom, 12)
                    .background(SidePanelScrollObserver { distance in
                        following = distance <= SidePanelTokens.bottomSlop
                    })
                }
                .onChange(of: presentation.timeline.items) { _, _ in
                    if following { scrollToLatest(proxy) }
                }
                .onAppear { if !presentation.timeline.items.isEmpty { scrollToLatest(proxy) } }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button { following = true; scrollToLatest(proxy) } label: {
                            Image(systemName: "arrow.down")
                        }
                        .font(SidePanelTokens.caption)
                        .buttonStyle(.bordered).help("Jump to latest").accessibilityLabel("Jump to latest")
                        .padding(SidePanelTokens.compactInset)
                    }
                }
            }
            .onAppear { recordLayout(layout) }
            .onChange(of: layout) { _, value in recordLayout(value) }
        }
    }
    private func recordLayout(_ value: PanelLayoutDiagnostic) {
        // Hosted fixtures must not publish into the installed app's live status.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil, NSClassFromString("XCTest.XCTestCase") == nil else { return }
        DiagnosticStore.shared.emit("conversationLayout", subsystem: .ui, details: .init(panelLayout: value))
    }
    private func readingInset(_ width: CGFloat) -> CGFloat { width <= 420 ? 17 : width <= 580 ? 22 : 30 }
    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        proxy.scrollTo("latest", anchor: .bottom)
    }
    private var hasComposerDetails: Bool {
        presentation.agent.error != nil || presentation.speechWarning != nil || composer.error != nil ||
        composer.isPreparing || composer.context != nil || !composer.additionalContext.isEmpty ||
        !composer.attachments.isEmpty || !composer.skills.isEmpty || presentation.skillsError != nil ||
        (transientVoice && (presentation.voiceScene != nil || presentation.voiceContext != nil))
    }
    private var composerDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = presentation.agent.error { SidePanelErrorText(text: error) }
            if let warning = presentation.speechWarning { SidePanelErrorText(text: warning, isWarning: true) }
            if composer.isPreparing {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Preparing context…") }.font(SidePanelTokens.caption)
            }
            SidePanelPillLayout(spacing: 6) {
                if let context = composer.context {
                    SidePanelSceneCard(scene: context, onPreview: { preview = $0 },
                        onRefresh: composer.canEdit ? actions.onAddScreenshot : nil,
                        onRemove: composer.canEdit ? { composer.removeScene() } : nil, onAllow: actions.onAllowScreenRecording)
                }
                if transientVoice, let scene = presentation.voiceScene {
                    SidePanelSceneCard(scene: scene, onPreview: { preview = $0 })
                }
                if transientVoice, let attachment = presentation.voiceContext {
                    SidePanelAttachmentCard(attachment: attachment, onPreview: { preview = $0 })
                }
                ForEach(composer.additionalContext) { evidence in
                    SidePanelSceneCard(scene: evidence, onPreview: { preview = $0 },
                        onRemove: composer.canEdit ? { composer.removeRecoveryScene(evidence.id) } : nil)
                }
                ForEach(composer.attachments) { attachment in
                    SidePanelAttachmentCard(attachment: attachment, onPreview: { preview = $0 },
                        onRemove: composer.canEdit ? { composer.removeAttachment(attachment.id) } : nil, onAccessibility: actions.onContextAccessibility)
                }
                ForEach(composer.skills) { skill in
                    SidePanelCapsule(title: skill.name, metadata: "Skill", icon: "viewfinder",
                        onRemove: composer.canEdit ? { composer.removeSkill(skill.path) } : nil,
                        detail: skill.path, iconColor: SidePanelTokens.accent)
                }
            }
            if let error = composer.error { SidePanelErrorText(text: error) }
            if let error = presentation.skillsError { SidePanelErrorText(text: error) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var primaryAction: SidePanelPrimaryAction {
        if presentation.agent.phase == .stopping { return .forceStop }
        if composer.voiceAppend != nil || transientVoice { return .send }
        return .resolve(hasDraftInput: composer.hasDraftInput, canStop: presentation.canStop,
                        stopping: false, working: active)
    }
    private func composerArea(availableHeight: CGFloat, availableWidth: CGFloat) -> some View {
        let editorHeight = min(composerHeight, max(SidePanelTokens.composerMinimumHeight, availableHeight / 4))
        let commandHeight = min(SidePanelTokens.commandMenuMaximumHeight, max(40, availableHeight - editorHeight - 200))
        let detailLimit = min(160, max(0, availableHeight - editorHeight - 220))
        let outerHeight = editorHeight + 18 + (hasComposerDetails ? min(detailLimit, max(1, detailsHeight)) + 8 : 0)
        let voiceBusy = composer.voiceAppend != nil || transientVoice
        let capturing = presentation.voice.microphoneActive
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if hasComposerDetails {
                    ScrollView {
                        composerDetails.onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                            let value = ceil(height)
                            if detailsHeight != value { detailsHeight = value }
                        }
                    }
                    .frame(height: min(detailLimit, max(1, detailsHeight)))
                    .scrollBounceBehavior(.basedOnSize)
                }
                HStack(alignment: .bottom, spacing: 7) {
                    Menu {
                        Button("Capture window context", action: actions.onAddContext)
                        Button("Attach screenshot", action: actions.onAddScreenshot)
                        Button("Attach image…") { pickFiles(imagesOnly: true) }
                        Button("Attach file…") { pickFiles(imagesOnly: false) }
                        Button("Refresh skills", action: actions.onLoadSkills)
                    } label: { Image(systemName: "plus").frame(width: 32, height: 34) }
                        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                        .frame(width: 32, height: 34)
                        .disabled(!composer.canEdit).help("Attach context, files, or skills")
                        .accessibilityLabel("Attach context, files, or skills")
                    ZStack(alignment: .topLeading) {
                        if composer.displayText.isEmpty {
                            Text(voiceBusy ? presentation.voice.title + "…" : active ? "Add a direction…" : presentation.timeline.items.isEmpty ? "Message…" : "Ask a follow-up…")
                                .font(SidePanelTokens.body).foregroundStyle(Color(nsColor: SidePanelTokens.faint))
                                .padding(.top, 7).allowsHitTesting(false)
                        }
                        SidePanelNativeComposer(text: Binding(get: { composer.displayText }, set: { composer.text = $0 }),
                            focusRequest: presentation.focusRequest, commandsVisible: !commands.isEmpty, onSend: send,
                            onMoveCommand: { delta in commandIndex = (commandIndex + delta + commands.count) % max(1, commands.count) },
                            onChooseCommand: chooseCommand, onDismissCommands: { commandsDismissed = true },
                            onFiles: stageFiles, onImage: { data in
                                let draftID = composer.draftID
                                Task { await composer.stagePastedImage(data, draftID: draftID) }
                            }, onHeight: { composerHeight = $0 }, isEditable: composer.canEdit,
                            acceptsFocus: !presentation.settingsPresented, onFocusChanged: { editorFocused = $0 })
                            .frame(height: editorHeight).accessibilityLabel("Message Companion")
                    }
                    .frame(minWidth: 24, maxWidth: .infinity)
                    Button(action: actions.onToggleComposerVoice) {
                        Group {
                            if capturing { SidePanelInputWaveform(level: Double(presentation.voice.signalLevel), capturing: presentation.visible && !presentation.settingsPresented) }
                            else if voiceBusy { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "mic").font(.system(size: 14)) }
                        }.frame(width: 64, height: 34)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(nsColor: capturing ? SidePanelTokens.accent : voiceHovered ? SidePanelTokens.ink : SidePanelTokens.secondary))
                    .background(Color(nsColor: capturing ? SidePanelTokens.accent : SidePanelTokens.control).opacity(capturing ? 0.11 : voiceHovered ? 0.65 : 0), in: Capsule())
                    .onHover { voiceHovered = $0 }
                    .help("Voice input").accessibilityLabel(voiceBusy ? "Finish voice input" : "Start voice input")
                    .disabled(voiceBusy && !capturing && presentation.voice.phase == .finalizing)
                    Button {
                        if primaryAction.stops { actions.onStop() } else { send() }
                    } label: {
                        Image(systemName: primaryAction.symbol).font(.system(size: primaryAction.stops ? 12 : 14, weight: .medium))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .background(Color(nsColor: primaryAction.stops ? SidePanelTokens.control : sendHovered ? SidePanelTokens.accent : SidePanelTokens.ink), in: RoundedRectangle(cornerRadius: 11))
                    .foregroundStyle(Color(nsColor: primaryAction.stops ? SidePanelTokens.ink : SidePanelTokens.canvas))
                    .disabled(!primaryAction.stops && !composer.canSend)
                    .opacity(primaryAction.stops || composer.canSend ? 1 : 0.2)
                    .help(primaryAction.title).accessibilityLabel(primaryAction.title)
                    .onHover { sendHovered = $0 }
                }
            }
            .padding(8)
            .background {
                RoundedRectangle(cornerRadius: SidePanelTokens.composerRadius)
                    .fill(LinearGradient(colors: [Color(nsColor: SidePanelTokens.composerTop), Color(nsColor: SidePanelTokens.composerBottom)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if !reduceTransparency {
                    RoundedRectangle(cornerRadius: SidePanelTokens.composerRadius)
                        .fill(RadialGradient(colors: [Color(nsColor: SidePanelTokens.accent).opacity(0.045), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 260))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.composerRadius).strokeBorder(
                Color(nsColor: editorFocused || capturing ? SidePanelTokens.accent : SidePanelTokens.border).opacity(editorFocused || capturing ? 0.7 : 1), lineWidth: 1))
            .shadow(color: Color(nsColor: SidePanelTokens.accent).opacity(editorFocused && !reduceTransparency ? 0.07 : 0), radius: 3)
            .overlay(alignment: .bottom) {
                if !commands.isEmpty { commandPicker(maximumHeight: commandHeight).offset(y: -outerHeight - 8) }
            }
            if presentation.diagnosticCaptureActive {
                Label("Diagnostic capture active", systemImage: "record.circle").font(SidePanelTokens.caption)
                    .foregroundStyle(Color(nsColor: SidePanelTokens.warning))
            }
        }
        .padding(.horizontal, availableWidth <= 420 ? 11 : availableWidth <= 580 ? 15 : 20)
        .padding(.top, 12).padding(.bottom, availableWidth <= 420 ? 13 : availableWidth <= 580 ? 16 : 20)
        .zIndex(2)
    }
    private func commandPicker(maximumHeight: CGFloat) -> some View {
        let matches = commands
        let selection = matches.indices.contains(commandIndex) ? matches[commandIndex].id : nil
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(matches) { command in
                        commandRow(command, selected: command.id == selection).id(command.id)
                    }
                }
            }
            .frame(height: min(maximumHeight,
                               CGFloat(matches.count) * SidePanelTokens.commandRowHeight))
            .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
        }.padding(6)
            .background(Color(nsColor: SidePanelTokens.surface), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: SidePanelTokens.border)))
            .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
    }
    private func commandRow(_ command: SidePanelCommand, selected: Bool) -> some View {
        Button { run(command) } label: {
            HStack(spacing: SidePanelTokens.gap) {
                Image(systemName: command.icon)
                Text(command.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(command.detail).font(.system(size: 11)).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: SidePanelTokens.commandRowHeight)
            .background(selected ? Color(nsColor: SidePanelTokens.tint) : Color.clear)
        }.buttonStyle(.plain)
    }
    private var workspaceName: String {
        presentation.timeline.workspace == CodexRuntimeSettings.standard.scratch.path ? "Scratch" : URL(fileURLWithPath: presentation.timeline.workspace).lastPathComponent
    }
    private func chooseCommand() { if !commands.isEmpty { run(commands[min(commandIndex, commands.count - 1)]) } }
    private func run(_ command: SidePanelCommand) {
        guard composer.canEdit else { return }
        composer.text = ""
        switch command {
        case .context: actions.onAddContext()
        case .screenshot: actions.onAddScreenshot()
        case .image: pickFiles(imagesOnly: true)
        case .file: pickFiles(imagesOnly: false)
        case .skill(let skill): composer.selectSkill(skill)
        }
        presentation.focusRequest = UUID()
    }
    private func send() {
        guard composer.canSend else { return }
        actions.onSend()
        presentation.focusRequest = UUID()
    }
    private func pickFiles(imagesOnly: Bool) {
        let draftID = composer.draftID
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        if imagesOnly { picker.allowedContentTypes = [.image] }
        Task { @MainActor in
            await composer.stageResolvedFiles(draftID: draftID, emptyIsCancellation: true) {
                await withCheckedContinuation { continuation in
                    picker.begin { response in
                        continuation.resume(returning: response == .OK ? picker.urls : [])
                    }
                }
            }
            if composer.draftID == draftID && presentation.visible { presentation.focusRequest = UUID() }
        }
    }

    private func stageFiles(_ urls: [URL]) {
        let draftID = composer.draftID
        Task { await composer.stageFiles(urls, draftID: draftID) }
    }
    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        guard composer.canEdit, !presentation.settingsPresented else { return false }
        let accepted = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !accepted.isEmpty else { return false }
        let draftID = composer.draftID
        Task { @MainActor in
            await composer.stageResolvedFiles(draftID: draftID) {
                var urls: [URL] = []
                for provider in accepted {
                    let url: URL? = await withCheckedContinuation { continuation in
                        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                            guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                                continuation.resume(returning: nil); return
                            }
                            continuation.resume(returning: url)
                        }
                    }
                    if let url { urls.append(url) }
                }
                return urls
            }
        }
        return true
    }
}

struct SidePanelErrorText: View {
    let text: String
    var isWarning = false
    var body: some View {
        HStack(alignment: .top, spacing: SidePanelTokens.smallGap) {
            Image(systemName: "exclamationmark.circle")
            Markdown(text).markdownTheme(.companion).textSelection(.enabled)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.openURL, OpenURLAction { url in
                    ["http", "https"].contains(url.scheme ?? "") ? .systemAction : .discarded
                })
        }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: isWarning ? SidePanelTokens.warning : SidePanelTokens.error))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SidePanelWorkingRow: View {
    let entry: SidePanelActivity.Entry
    @ObservedObject var presentation: SidePanelPresentation
    let onPreview: @MainActor (SidePanelPreview) -> Void
    @State private var disclosure: SidePanelDisclosureState
    init(entry: SidePanelActivity.Entry, presentation: SidePanelPresentation,
         onPreview: @escaping @MainActor (SidePanelPreview) -> Void) {
        self.entry = entry; self.presentation = presentation; self.onPreview = onPreview
        _disclosure = State(initialValue: .init(status: entry.turn?.status ?? "completed", working: false))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if entry.turn?.status == "inProgress" { liveSummary }
            DisclosureGroup(isExpanded: $disclosure.expanded) {
                VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
                    ForEach(SidePanelActivity.steps(entry.items)) { step in
                        if step.items[0].kind == .tool {
                            SidePanelToolGroup(step: step, onPreview: onPreview)
                        } else {
                            Markdown(presentation.markdown(for: step.items[0]), baseURL: URL(fileURLWithPath: step.items[0].workspace ?? presentation.timeline.workspace, isDirectory: true))
                                .markdownTheme(.companion)
                                .markdownImageProvider(SidePanelMarkdownImageProvider(onPreview: onPreview))
                                .markdownInlineImageProvider(SidePanelInlineImageProvider())
                                .textSelection(.enabled)
                                .environment(\.openURL, OpenURLAction { url in
                                    if url.isFileURL { onPreview(.init(path: url.path, title: url.lastPathComponent, isImage: false)); return .handled }
                                    return ["https", "http", "mailto"].contains(url.scheme ?? "") ? .systemAction : .discarded
                                })
                        }
                    }
                }.padding(.top, SidePanelTokens.smallGap)
            } label: {
                if entry.turn?.status == "inProgress" {
                    TimelineView(.periodic(from: .now, by: 1)) { context in heading(now: context.date) }
                } else { heading(now: .now) }
            }
            .onChange(of: entry.turn?.status) { _, status in
                disclosure.update(count: 1, status: status ?? "completed", working: true)
            }
            if !disclosure.expanded && (entry.turn?.status == "failed" || entry.turn?.status == "interrupted") {
                ForEach(entry.items.filter { $0.kind == .notice || $0.status == "failed" }) { item in
                    if !item.text.isEmpty { SidePanelErrorText(text: item.text) }
                }
            }
        }
    }
    private var liveSummary: some View {
        VStack(alignment: .leading, spacing: 10) {
            SidePanelSignalMark().padding(.bottom, 2)
            if let current = entry.items.last(where: { $0.kind == .tool || $0.kind == .commentary }) {
                Text(current.title.isEmpty ? "Working" : current.title)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                if let tool = current.tool {
                    let command = tool.arguments["command"].string ?? tool.arguments["cmd"].string ?? tool.arguments["path"].string ?? tool.arguments["url"].string ?? tool.files.first?.path
                    if let command, !command.isEmpty {
                        Text(command).font(SidePanelTokens.mono).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !current.text.isEmpty {
                    Text(current.text).font(.system(size: 12)).lineLimit(3)
                        .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func heading(now: Date) -> some View {
        HStack(spacing: SidePanelTokens.smallGap) {
            Text(title)
            if let info = entry.turn, let duration = SidePanelActivity.duration(info, now: now) { Text("· \(duration)") }
        }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
    }
    private var title: String {
        switch entry.turn?.status {
        case "inProgress": "Working"
        case "failed": "Failed"
        case "interrupted": "Interrupted"
        default: "Worked"
        }
    }
}

private struct SidePanelToolGroup: View {
    let step: SidePanelActivity.Step
    let onPreview: @MainActor (SidePanelPreview) -> Void
    @State private var disclosure: SidePanelDisclosureState
    init(step: SidePanelActivity.Step, onPreview: @escaping @MainActor (SidePanelPreview) -> Void) {
        self.step = step; self.onPreview = onPreview
        _disclosure = State(initialValue: .init(count: step.items.count))
    }
    var body: some View {
        Group {
            if step.items.count > 1 {
                DisclosureGroup(step.title, isExpanded: $disclosure.expanded) {
                    ForEach(step.items) { item in SidePanelToolRow(item: item, onPreview: onPreview) }
                }.font(SidePanelTokens.caption)
            } else { SidePanelToolRow(item: step.items[0], onPreview: onPreview) }
        }.onChange(of: step.items.count) { _, count in disclosure.update(count: count, status: "completed") }
    }
}

private struct SidePanelToolRow: View {
    let item: CodexTimelineItem
    let onPreview: @MainActor (SidePanelPreview) -> Void
    @State private var expanded = false
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                if let tool = item.tool {
                    if let cwd = tool.cwd { Text(cwd).font(SidePanelTokens.caption).textSelection(.enabled) }
                    if tool.arguments != .null && tool.files.isEmpty { detail(tool.arguments.panelFormatted) }
                    ForEach(tool.files) { file in
                        DisclosureGroup {
                            detail(file.diff.isEmpty ? "Diff unavailable" : file.diff)
                        } label: {
                            HStack {
                                Text("\(file.kind) · \(file.path)").lineLimit(2)
                                Spacer()
                                Button { onPreview(.init(path: file.path.hasPrefix("/") ? file.path : URL(fileURLWithPath: item.workspace ?? tool.cwd ?? CodexRuntimeSettings.standard.scratch.path).appendingPathComponent(file.path).path, title: URL(fileURLWithPath: file.path).lastPathComponent, isImage: false)) }
                                    label: { Image(systemName: "arrow.up.right.square") }
                                    .buttonStyle(CompanionIconButtonStyle()).help("Open file").accessibilityLabel("Open \(file.path)")
                            }
                        }.font(SidePanelTokens.caption)
                    }
                    if !item.text.isEmpty && tool.files.isEmpty { detail(item.text) }
                    else if tool.result != .null { detail(tool.result.panelFormatted) }
                    else if tool.files.isEmpty { Text(item.status == "completed" ? "No output" : "No output yet").font(SidePanelTokens.caption) }
                    if tool.result != .null, tool.family != "commandExecution" {
                        DisclosureGroup("Raw response") { detail(tool.result.panelFormatted) }.font(SidePanelTokens.caption)
                    }
                    ForEach(item.attachments) { attachment in SidePanelAttachmentCard(attachment: attachment, onPreview: onPreview) }
                    HStack {
                        if let exitCode = tool.exitCode { Text("Exit \(exitCode)") }
                        if let duration = tool.durationMS { Text("\(duration) ms") }
                    }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                } else { detail(item.text.isEmpty ? "No output yet" : item.text) }
            }.padding(SidePanelTokens.compactInset)
                .background(Color(nsColor: SidePanelTokens.surface), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
        } label: {
            Label(item.title.isEmpty ? "Tool activity" : item.title, systemImage: icon)
                .font(SidePanelTokens.caption).lineLimit(2)
        }
    }
    private var icon: String {
        item.status == "completed" ? "checkmark.circle" : item.status == "failed" ? "exclamationmark.circle" : "gearshape"
    }
    private func detail(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
            ScrollView([.horizontal, .vertical]) {
                Text(text).font(SidePanelTokens.mono).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: SidePanelTokens.composerMaximumHeight)
            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
                label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(CompanionIconButtonStyle()).help("Copy").accessibilityLabel("Copy tool details")
        }
    }
}

struct SidePanelMessageRow: View {
    let item: CodexTimelineItem
    let markdown: MarkdownContent
    @ObservedObject var presentation: SidePanelPresentation
    let actions: SidePanelActions
    let onPreview: @MainActor (SidePanelPreview) -> Void
    var availableWidth: CGFloat? = nil
    @State private var hovered = false
    @FocusState private var actionFocused: Bool
    private var user: Bool { item.kind == .user }
    var body: some View {
        HStack(spacing: 0) {
            if user { Spacer(minLength: 0) }
            message.frame(maxWidth: user ? availableWidth.map { $0 * ($0 <= 360 ? 0.95 : 0.87) } : .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovered = $0 }
    }
    private var message: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !user { SidePanelSignalMark().padding(.bottom, 2) }
            if user { Text(item.text).font(SidePanelTokens.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            else {
                Markdown(markdown, baseURL: URL(fileURLWithPath: item.workspace ?? presentation.timeline.workspace, isDirectory: true))
                    .markdownTheme(.companion)
                    .markdownImageProvider(SidePanelMarkdownImageProvider(onPreview: onPreview))
                    .markdownInlineImageProvider(SidePanelInlineImageProvider())
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        if url.isFileURL { onPreview(.init(path: url.path, title: url.lastPathComponent, isImage: false)); return .handled }
                        return ["https", "http", "mailto"].contains(url.scheme ?? "") ? .systemAction : .discarded
                    })
            }
            if !item.scenes.isEmpty || !item.attachments.isEmpty || !item.skills.isEmpty {
                SidePanelPillLayout(spacing: 6) {
                    ForEach(item.scenes) { scene in SidePanelSceneCard(scene: scene, onPreview: onPreview) }
                    ForEach(item.attachments) { attachment in SidePanelAttachmentCard(attachment: attachment, onPreview: onPreview) }
                    ForEach(item.skills, id: \.path) { skill in
                        SidePanelCapsule(title: skill.name, metadata: "Skill", icon: "viewfinder", detail: skill.path, iconColor: SidePanelTokens.accent)
                    }
                }
            }
            if item.controlForegroundAllowed == true {
                Label("Foreground control allowed", systemImage: "cursorarrow.motionlines")
                    .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.warning))
            }
            if user, ["queued", "cancelled"].contains(item.status) {
                Text(item.status.capitalized).font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
            }
            if !user { controls }
        }
        .padding(.horizontal, user ? 13 : 0).padding(.vertical, user ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(user ? Color(nsColor: SidePanelTokens.tint) : .clear,
                    in: UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12,
                                               bottomTrailingRadius: user ? 4 : 12, topTrailingRadius: 12))
        .contextMenu {
            if !item.text.isEmpty { Button("Copy message", systemImage: "doc.on.doc") { copy() } }
        }
    }
    private var controls: some View {
        HStack(spacing: 6) {
            if let duration = SidePanelActivity.responseDuration(item, in: presentation.timeline) {
                Label("Worked · " + duration, systemImage: "checkmark")
                    .font(.system(size: 11)).help("Total Codex turn time")
            }
            Spacer(minLength: 0)
            if !item.text.isEmpty {
                Button(action: copy) { Image(systemName: "doc.on.doc") }
                    .help("Copy response").accessibilityLabel("Copy response")
                    .focused($actionFocused)
                    .opacity(hovered || actionFocused ? 1 : 0)
            }
            if item.kind == .assistant, item.status == "completed", !item.text.isEmpty {
                Button { actions.onSpeak(item) } label: { Image(systemName: presentation.playingMessageID == item.id ? "speaker.slash" : "speaker.wave.2") }
                    .disabled(presentation.voice.microphoneActive || [.preparing, .listening].contains(presentation.voice.phase))
                    .help(presentation.playingMessageID == item.id ? "Stop speaking" : "Speak response")
                    .accessibilityLabel(presentation.playingMessageID == item.id ? "Stop speaking" : "Speak response")
                    .focused($actionFocused)
                    .opacity(hovered || actionFocused || presentation.playingMessageID == item.id ? 1 : 0)
            }
        }
        .font(.system(size: 12)).buttonStyle(SidePanelToolbarButtonStyle(size: 28))
        .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
    }
    private func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) }
}


extension Theme {
    static var companion: Theme {
        Theme()
            .text { FontSize(SidePanelTokens.bodySize); ForegroundColor(Color(nsColor: SidePanelTokens.ink)) }
            .link { ForegroundColor(Color(nsColor: SidePanelTokens.accent)) }
            .code { FontFamilyVariant(.monospaced); FontSize(.em(SidePanelTokens.codeScale)); BackgroundColor(Color(nsColor: SidePanelTokens.tint)) }
            .heading1 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle {
                FontWeight(.medium); FontSize(SidePanelTokens.titleSize)
            }.markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.smallGap) } }
            .heading2 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle {
                FontWeight(.medium); FontSize(SidePanelTokens.headingSize)
            }.markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.smallGap) } }
            .heading3 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.font(.system(size: SidePanelTokens.bodySize, weight: .semibold)).markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.smallGap) } }
            .heading4 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle { FontWeight(.semibold); FontSize(SidePanelTokens.bodySize) }.markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.smallGap) } }
            .heading5 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle { FontWeight(.semibold); FontSize(SidePanelTokens.labelSize) }.markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.smallGap) } }
            .heading6 { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownTextStyle { FontWeight(.semibold); FontSize(SidePanelTokens.labelSize); ForegroundColor(Color(nsColor: SidePanelTokens.secondary)) }.markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.smallGap) } }
            .paragraph { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content
                    .relativeLineSpacing(.em(SidePanelTokens.paragraphLineSpacing))
                    .markdownMargin(top: 0, bottom: SidePanelTokens.gap) } }
            .list { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownMargin(top: 0, bottom: SidePanelTokens.gap) } }
            .listItem { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownMargin(top: SidePanelTokens.smallGap, bottom: 0) } }
            .taskListMarker { configuration in let checked = configuration.isCompleted; return SidePanelMarkdownBlock { Image(systemName: checked ? "checkmark.square.fill" : "square").foregroundStyle(Color(nsColor: SidePanelTokens.accent)) } }
            .image { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.markdownMargin(top: SidePanelTokens.smallGap, bottom: SidePanelTokens.gap) } }
            .table { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { ScrollView(.horizontal) { label.content
                    .markdownTableBorderStyle(.init(color: Color(nsColor: SidePanelTokens.line)))
                    .markdownTableBackgroundStyle(.alternatingRows(Color(nsColor: SidePanelTokens.surface), Color(nsColor: SidePanelTokens.tint)))
                }.markdownMargin(top: SidePanelTokens.smallGap, bottom: SidePanelTokens.gap) } }
            .tableCell { configuration in let label = sidePanelStyleLabel(configuration.label); let isHeader = configuration.row == 0; return SidePanelMarkdownBlock { label.content
                    .markdownTextStyle { if isHeader { FontWeight(.semibold) }; BackgroundColor(nil) }
                    .padding(SidePanelTokens.smallGap) } }
            .thematicBreak { SidePanelMarkdownBlock { Rectangle().fill(Color(nsColor: SidePanelTokens.line)).frame(height: SidePanelTokens.lineWidth)
                    .markdownMargin(top: SidePanelTokens.gap, bottom: SidePanelTokens.gap) } }
            .blockquote { configuration in let label = sidePanelStyleLabel(configuration.label); return SidePanelMarkdownBlock { label.content.padding(.leading, SidePanelTokens.gap)
                    .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: SidePanelTokens.line)).frame(width: SidePanelTokens.lineWidth * 2) }
                    .markdownMargin(top: SidePanelTokens.smallGap, bottom: SidePanelTokens.gap) } }
            .codeBlock { configuration in
                let label = sidePanelStyleLabel(configuration.label)
                let language = configuration.language
                let content = configuration.content
                return SidePanelMarkdownBlock { VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    HStack {
                        Text(language ?? "Code").font(SidePanelTokens.caption)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(content, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                        .font(SidePanelTokens.caption).buttonStyle(CompanionIconButtonStyle()).help("Copy code").accessibilityLabel("Copy code")
                    }
                    ScrollView(.horizontal) { label.content.markdownTextStyle { FontFamilyVariant(.monospaced); FontSize(SidePanelTokens.captionSize) }.fixedSize(horizontal: true, vertical: false) }
                }
                .padding(SidePanelTokens.compactInset)
                .background(Color(nsColor: SidePanelTokens.surface), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
                .markdownMargin(top: SidePanelTokens.smallGap, bottom: SidePanelTokens.gap)
                }
            }
    }
}

/// MarkdownUI 2.4.1's Swift 5 style factory is nonisolated. Defer native
/// content construction to this View's main-actor body instead of moving
/// non-Sendable SwiftUI views across actors or weakening Swift 6 checking.
struct SidePanelMarkdownBlock<Content: View>: View {
    private let content: @MainActor () -> Content
    nonisolated init(@ViewBuilder _ content: @escaping @MainActor () -> Content) { self.content = content }
    var body: some View { content() }
}

/// The old library calls its style factory synchronously from SwiftUI body.
/// Verify that boundary, then keep its non-Sendable label in main-actor
/// storage. Only this globally isolated reference enters deferred builders.
@MainActor
final class SidePanelStyleLabel<Content: View> {
    let content: Content
    init(_ content: Content) { self.content = content }
}
func sidePanelStyleLabel<Content: View>(_ content: sending Content) -> SidePanelStyleLabel<Content> {
    MainActor.assumeIsolated { SidePanelStyleLabel(content) }
}

private struct SidePanelRequestCard: View {
    @ObservedObject var store: InteractionRequestStore
    let actions: SidePanelActions
    var body: some View {
        if let prompt = store.latest {
            InteractionRequestCard(store: store, id: prompt.id,
                permissionDecision: actions.onPermissionDecision)
        }
    }
}
