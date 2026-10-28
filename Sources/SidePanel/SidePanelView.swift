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
    @State private var accessPresented = false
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
    private var active: Bool { [.connecting, .working, .awaitingApproval, .stopping].contains(presentation.agent.phase) }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                Divider().overlay(Color(nsColor: SidePanelTokens.line))
                transcript
                if let request = presentation.pendingPermissions.first {
                    permissionCard(request, availableHeight: geometry.size.height)
                        .padding(.horizontal, SidePanelTokens.inset)
                        .padding(.top, SidePanelTokens.gap)
                }
                composerArea(availableHeight: geometry.size.height)
            }
        }
        .font(SidePanelTokens.body)
        .foregroundStyle(Color(nsColor: SidePanelTokens.ink))
        .background(Color(nsColor: SidePanelTokens.canvas), in: RoundedRectangle(cornerRadius: SidePanelTokens.radius))
        .clipShape(RoundedRectangle(cornerRadius: SidePanelTokens.radius))
        .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.radius)
            .stroke(Color(nsColor: dropTargeted ? SidePanelTokens.accent : SidePanelTokens.line), lineWidth: SidePanelTokens.lineWidth))
        .ignoresSafeArea(.container, edges: .top)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted, perform: receiveDrop)
        .sheet(isPresented: $presentation.settingsPresented) { settingsContent() }
        .sheet(item: $preview) { item in SidePanelPreviewView(preview: item) { preview = nil } }
        .onChange(of: presentation.visible) { _, visible in if !visible { preview = nil } }
        .onChange(of: presentation.timeline.conversationID) { _, _ in
            visibleHistory = SidePanelTokens.historyBatch; following = true; preview = nil
        }
        .onChange(of: composer.text) { _, _ in commandIndex = 0; commandsDismissed = false }
    }
    private var header: some View {
        HStack(alignment: .center, spacing: SidePanelTokens.gap) {
            Menu { Button("Workspace selection · Coming soon") {}.disabled(true) } label: {
                Label(workspaceName, systemImage: "folder").font(SidePanelTokens.label).lineLimit(1)
            }.menuStyle(.borderlessButton)
                .help(presentation.timeline.workspace).accessibilityLabel("Workspace")
            Spacer()
            Menu {
                ForEach(presentation.timeline.chats) { chat in
                    Button { actions.onSelectChat(chat.id) } label: {
                        Text("\(chat.preview.isEmpty ? "New conversation" : String(chat.preview.prefix(60))) · \(URL(fileURLWithPath: chat.workspace).lastPathComponent) · \(chat.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
            } label: { Image(systemName: "clock.arrow.circlepath").frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize) }
                .menuStyle(.borderlessButton).disabled(!presentation.timeline.canNavigate || presentation.timeline.chats.isEmpty)
                .help("Conversation history").accessibilityLabel("Conversation history")
            Button { preview = nil; actions.onNewConversation() } label: { Image(systemName: "square.and.pencil")
                    .frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize) }
                .help("New conversation").accessibilityLabel("New conversation").disabled(!presentation.timeline.canNavigate)
            Button(action: actions.onOpenSettings) { Image(systemName: "gearshape")
                    .frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize) }
                .help("Settings").accessibilityLabel("Settings")
            Button(action: onClose) { Image(systemName: "xmark")
                    .frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize) }
                .help("Hide panel · Control Shift P").accessibilityLabel("Hide conversation panel")
        }
        .buttonStyle(CompanionIconButtonStyle())
        .padding(.horizontal, SidePanelTokens.inset)
        .padding(.vertical, 12)
        .background(PanelDragHandle())
    }
    private var transcript: some View {
        GeometryReader { viewport in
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
                        if presentation.timeline.items.isEmpty && !presentation.timeline.isLoading && viewport.size.height >= 128 {
                            VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
                                Text(presentation.activity.greeting).font(SidePanelTokens.title)
                            }.padding(.vertical, SidePanelTokens.rowGap)
                        }
                        ForEach(SidePanelActivity.entries(Array(presentation.timeline.items.suffix(visibleHistory)), turns: presentation.timeline.turns)) { entry in
                            if entry.isActivity {
                                SidePanelWorkingRow(entry: entry, presentation: presentation, onPreview: { preview = $0 })
                            } else if let item = entry.items.first {
                                SidePanelMessageRow(item: item, markdown: presentation.markdown(for: item),
                                    presentation: presentation, actions: actions, onPreview: { preview = $0 })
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
                    .padding(SidePanelTokens.inset)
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
        }
    }
    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        proxy.scrollTo("latest", anchor: .bottom)
    }
    private var hasComposerDetails: Bool {
        presentation.agent.error != nil || presentation.speechWarning != nil || composer.error != nil || composer.voiceAppend != nil ||
        composer.isPreparing || composer.context != nil || !composer.additionalContext.isEmpty ||
        !composer.attachments.isEmpty || !composer.skills.isEmpty || presentation.skillsError != nil ||
        (transientVoice && (presentation.voiceScene != nil || presentation.voiceContext != nil || composer.voiceAppend == nil))
    }
    private var composerDetails: some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
            if let error = presentation.agent.error {
                SidePanelErrorText(text: error)
            }
            if let warning = presentation.speechWarning { SidePanelErrorText(text: warning) }
            if composer.isPreparing {
                HStack { ProgressView().controlSize(.small); Text("Preparing context…") }.font(SidePanelTokens.caption)
            }
            if let context = composer.context {
                VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    Text("Draft context").font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    SidePanelSceneCard(scene: context, onPreview: { preview = $0 },
                        onRefresh: composer.canEdit ? actions.onAddScreenshot : nil,
                        onRemove: composer.canEdit ? { composer.removeScene() } : nil, onAllow: actions.onAllowScreenRecording)
                }
            }
            if transientVoice, let scene = presentation.voiceScene {
                VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    Text("Voice context").font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    SidePanelSceneCard(scene: scene, onPreview: { preview = $0 })
                }
            }
            if transientVoice, let attachment = presentation.voiceContext {
                SidePanelAttachmentCard(attachment: attachment, onPreview: { preview = $0 })
            }
            ForEach(composer.additionalContext) { evidence in
                VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    Text("Recovered voice context").font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    SidePanelSceneCard(scene: evidence, onPreview: { preview = $0 },
                        onRemove: composer.canEdit ? { composer.removeRecoveryScene(evidence.id) } : nil)
                }
            }
            if transientVoice, composer.voiceAppend == nil {
                VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    HStack { ProgressView().controlSize(.small); Text("Voice shortcut · " + presentation.voice.title) }
                        .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    if !presentation.voice.transcript.isEmpty { Text(presentation.voice.transcript).font(SidePanelTokens.body).textSelection(.enabled) }
                }
                .padding(SidePanelTokens.compactInset)
                .background(Color(nsColor: SidePanelTokens.tint), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
            }
            if !composer.attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: SidePanelTokens.smallGap) {
                        ForEach(composer.attachments) { attachment in
                            SidePanelAttachmentCard(attachment: attachment, onPreview: { preview = $0 },
                                onRemove: { composer.removeAttachment(attachment.id) }, onAccessibility: actions.onContextAccessibility).disabled(!composer.canEdit)

                        }
                    }.padding(.vertical, SidePanelTokens.lineWidth)
                }
            }
            if !composer.skills.isEmpty {
                ScrollView(.horizontal) { HStack(spacing: SidePanelTokens.smallGap) {
                    ForEach(composer.skills) { skill in
                        HStack(spacing: SidePanelTokens.smallGap) {
                            Image(systemName: "sparkles"); Text(skill.name).lineLimit(1)
                            Button { composer.removeSkill(skill.path) } label: { Image(systemName: "xmark") }
                                .buttonStyle(CompanionIconButtonStyle()).disabled(!composer.canEdit).help("Remove skill").accessibilityLabel("Remove \(skill.name)")
                        }.font(SidePanelTokens.caption).padding(SidePanelTokens.smallGap)
                            .background(Color(nsColor: SidePanelTokens.tint), in: Capsule()).help(skill.path)
                    }
                } }
            }
            if let append = composer.voiceAppend {
                VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    if !append.transcription.isEmpty { Text(append.transcription).font(SidePanelTokens.body).textSelection(.enabled) }
                    HStack { ProgressView().controlSize(.small); Text(append.phase == .listening ? "Listening" : "Finalizing") }
                        .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                }
            }
            if let error = composer.error { SidePanelErrorText(text: error) }
            if let error = presentation.skillsError { SidePanelErrorText(text: error) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func composerArea(availableHeight: CGFloat) -> some View {
        let editorHeight = min(composerHeight, max(SidePanelTokens.composerMinimumHeight, availableHeight / 4))
        // Reserve header, controls, margins and a readable transcript region.
        let commandHeight = commands.isEmpty ? 0 : min(SidePanelTokens.commandMenuMaximumHeight, max(56, availableHeight - editorHeight - 260))
        let detailLimit = min(commands.isEmpty ? 220 : 100, max(0, availableHeight - editorHeight - commandHeight - 260))
        return VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
            if hasComposerDetails {
                ScrollView {
                    composerDetails
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                            let value = ceil(height)
                            if detailsHeight != value { detailsHeight = value }
                        }
                }
                .frame(height: min(detailLimit, max(1, detailsHeight)))
                .scrollBounceBehavior(.basedOnSize)
            }
            if !commands.isEmpty { commandPicker(maximumHeight: commandHeight) }
            VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                ZStack(alignment: .topLeading) {
                    if composer.text.isEmpty {
                        Text("Message…").font(SidePanelTokens.body)
                            .foregroundStyle(Color(nsColor: SidePanelTokens.secondary)).allowsHitTesting(false)
                    }
                    SidePanelNativeComposer(text: $composer.text, focusRequest: presentation.focusRequest,
                        commandsVisible: !commands.isEmpty, onSend: send,
                        onMoveCommand: { delta in commandIndex = (commandIndex + delta + commands.count) % max(1, commands.count) },
                        onChooseCommand: chooseCommand, onDismissCommands: { commandsDismissed = true },
                        onFiles: stageFiles, onImage: { data in
                            let draftID = composer.draftID
                            Task { await composer.stagePastedImage(data, draftID: draftID) }
                        },
                        onHeight: { composerHeight = $0 }, isEditable: composer.canEdit)
                        .frame(height: editorHeight)
                        .accessibilityLabel("Message Companion")
                }
                HStack(spacing: SidePanelTokens.gap) {
                    Menu {
                        Button("Capture window context", action: actions.onAddContext)
                        Button("Attach screenshot", action: actions.onAddScreenshot)
                        Button("Attach image…") { pickFiles(imagesOnly: true) }
                        Button("Attach file…") { pickFiles(imagesOnly: false) }
                        Button("Refresh skills", action: actions.onLoadSkills)
                    } label: { Image(systemName: "plus") }
                        .menuStyle(.borderlessButton).frame(width: SidePanelTokens.controlSize)
                        .disabled(!composer.canEdit).help("Attach context, files, or skills").accessibilityLabel("Attach context, files, or skills")
                    Spacer()
                    if presentation.canStop {
                        Button(action: actions.onStop) { Image(systemName: presentation.agent.phase == .stopping ? "stop.circle.fill" : "stop.fill") }
                            .buttonStyle(CompanionIconButtonStyle())
                            .help(presentation.agent.phase == .stopping ? "Force stop" : "Stop")
                            .accessibilityLabel(presentation.agent.phase == .stopping ? "Force stop" : "Stop")
                    }
                    Button(action: send) { Image(systemName: "arrow.up")
                            .frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize) }
                        .buttonStyle(.plain).background(Color(nsColor: SidePanelTokens.ink),
                            in: RoundedRectangle(cornerRadius: SidePanelTokens.controlRadius))
                        .foregroundStyle(Color(nsColor: SidePanelTokens.onInk)).disabled(!composer.canSend)
                        .opacity(composer.canSend ? 1 : SidePanelTokens.disabledOpacity).accessibilityLabel(active ? "Steer current request" : "Send message")
                }
            }
            .padding(SidePanelTokens.compactInset)
            .background(Color(nsColor: SidePanelTokens.surface), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius).stroke(Color(nsColor: SidePanelTokens.line)))
            if presentation.diagnosticCaptureActive {
                HStack { Image(systemName: "record.circle"); Text("Diagnostic capture active") }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.warning))
            }
            HStack {
                if presentation.activity.phase.isActive {
                    IslandSignal(snapshot: presentation.activity).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    Text(presentation.activity.title)
                }
                Spacer(minLength: 0)
                Button { accessPresented.toggle() } label: { Label("Access", systemImage: "lock.shield") }
                    .buttonStyle(.plain).help("Command resource access").accessibilityLabel("Command resource access")
                    .popover(isPresented: $accessPresented) { accessPopover }
            }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
        }
        .padding(SidePanelTokens.inset)
        .background(Color(nsColor: SidePanelTokens.canvas))
    }
    private func permissionCard(_ request: PendingResourcePermission, availableHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
            ScrollView {
                VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                    HStack(alignment: .top) {
                        Label(request.title, systemImage: "lock.shield").font(SidePanelTokens.label)
                        Spacer(minLength: SidePanelTokens.smallGap)
                        if presentation.pendingPermissions.count > 1 {
                            Text("1 of \(presentation.pendingPermissions.count)").font(SidePanelTokens.caption)
                        }
                    }
                    Text(request.detail).font(SidePanelTokens.caption).textSelection(.enabled)
                        .lineLimit(3).help(request.detail)
                    if let reason = request.reason, !reason.isEmpty {
                        Text(reason).font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)).lineLimit(2)
                    }
                    DisclosureGroup("Access details") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                                Text(request.resourcesSummary).textSelection(.enabled)
                                if let command = request.command, !command.isEmpty {
                                    Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 100)
                    }.font(SidePanelTokens.caption)
                    if let error = presentation.permissionError { SidePanelErrorText(text: error) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: min(150, max(64, availableHeight * 0.22)))
            .scrollBounceBehavior(.basedOnSize)
            ViewThatFits(in: .horizontal) {
                HStack { permissionButtons(request.id) }
                VStack(alignment: .leading) { permissionButtons(request.id) }
            }
        }
        .padding(SidePanelTokens.compactInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: SidePanelTokens.tint), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Access needed")
    }
    @ViewBuilder private func permissionButtons(_ id: UUID) -> some View {
        Button("Not now") { actions.onPermissionDecision(id, .notNow) }
        Button("This chat") { actions.onPermissionDecision(id, .thisChat) }.help("Allow until Companion quits")
        Button("Always") { actions.onPermissionDecision(id, .always) }.help("Save access for future chats")
    }
    private var accessPopover: some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
            Text("Command access").font(SidePanelTokens.label)
            Text("Scratch is shared between chats. Additional access is listed below.")
                .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
            ScrollView {
                VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
                    if presentation.permissionGrants.isEmpty {
                        Text("No additional access").font(SidePanelTokens.caption)
                    }
                    ForEach(presentation.permissionGrants) { grant in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(grant.title).font(SidePanelTokens.label)
                                Text(grant.scopeLabel).font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                                Text(grant.detail).font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                                    .textSelection(.enabled)
                            }
                            Spacer(minLength: 4)
                            Button { actions.onRevokePermission(grant.id) } label: { Image(systemName: "minus.circle") }
                                .help("Remove this grant").accessibilityLabel("Remove access to " + grant.title)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 240)
            if let error = presentation.permissionError { SidePanelErrorText(text: error) }
            HStack {
                Button("Add file or folder…") { accessPresented = false; actions.onAddPermission() }
                Spacer()
                Button("Manage…") { accessPresented = false; actions.onManagePermissions() }
            }.font(SidePanelTokens.caption)
        }.padding(16).frame(width: 320)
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
        }.background(Color(nsColor: SidePanelTokens.surface), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
    }
    private func commandRow(_ command: SidePanelCommand, selected: Bool) -> some View {
        Button { run(command) } label: {
            HStack(spacing: SidePanelTokens.gap) {
                Image(systemName: command.icon)
                VStack(alignment: .leading) {
                    Text(command.title).font(SidePanelTokens.label).lineLimit(1)
                    Text(command.detail).font(SidePanelTokens.caption).lineLimit(1)
                }
                Spacer()
            }
            .padding(SidePanelTokens.compactInset)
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
        guard composer.canEdit else { return false }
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
    var body: some View {
        HStack(alignment: .top, spacing: SidePanelTokens.smallGap) {
            Image(systemName: "exclamationmark.circle")
            Markdown(text).markdownTheme(.companion).textSelection(.enabled)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.openURL, OpenURLAction { url in
                    ["http", "https"].contains(url.scheme ?? "") ? .systemAction : .discarded
                })
        }.font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.warning))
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
        _disclosure = State(initialValue: .init(status: entry.turn?.status ?? "completed", working: true))
    }
    var body: some View {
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
    var body: some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
                if item.kind == .user { Text(item.text).font(SidePanelTokens.body).textSelection(.enabled) }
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
                ForEach(item.scenes) { scene in SidePanelSceneCard(scene: scene, onPreview: onPreview) }
                ForEach(item.attachments) { attachment in SidePanelAttachmentCard(attachment: attachment, onPreview: onPreview) }
                if !item.skills.isEmpty { Text(item.skills.map { "/" + $0.name }.joined(separator: " · ")).font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary)) }
                if item.controlForegroundAllowed == true {
                    Label("Foreground control allowed", systemImage: "cursorarrow.motionlines")
                        .font(SidePanelTokens.caption).foregroundStyle(.orange)
                }
                if item.kind == .user, ["queued", "cancelled"].contains(item.status) {
                    Text(item.status.capitalized).font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                }
                controls
        }
        .padding(item.kind == .user ? SidePanelTokens.compactInset : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.kind == .user ? Color(nsColor: SidePanelTokens.tint) : Color.clear,
            in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
    }
    private var controls: some View {
        HStack(spacing: SidePanelTokens.gap) {
            if let duration = SidePanelActivity.responseDuration(item, in: presentation.timeline) {
                Label(duration, systemImage: "clock").help("Total Codex turn time")
                    .accessibilityLabel("Total Codex turn time: " + duration)
            }
            if !item.text.isEmpty {
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) }
                    label: { Image(systemName: "doc.on.doc") }
                    .help("Copy message").accessibilityLabel("Copy message")
            }
            if item.kind == .assistant, item.status == "completed", !item.text.isEmpty {
                Button { actions.onSpeak(item) } label: { Image(systemName: presentation.playingMessageID == item.id ? "speaker.slash" : "speaker.wave.2") }
                    .disabled(presentation.voice.microphoneActive || [.preparing, .listening].contains(presentation.voice.phase))
                    .help(presentation.playingMessageID == item.id ? "Stop speaking" : "Speak message")
                    .accessibilityLabel(presentation.playingMessageID == item.id ? "Stop speaking" : "Speak message")
            }
        }.font(SidePanelTokens.caption).buttonStyle(CompanionIconButtonStyle()).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
    }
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
