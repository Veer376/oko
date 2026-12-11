import AppKit
import SwiftUI
import IslandCore

/// Conversation identity is independent of turn/capture identity. Projection
/// never owns a second history and never interprets an old answer as a new one.
struct IslandDetailContent: Equatable {
    var messages: [IslandMessage]
    let promptID: String?
    let receipt: IslandMessage?
    let work: IslandWorkActivity?
    let greeting: String?
    let status: String?
    let failure: String?
    let warning: String?

    init(_ snapshot: IslandActivitySnapshot) {
        messages = snapshot.messages
        // Snapshot-only fixtures and small package clients can still supply a
        // single request/answer. The application always supplies its timeline.
        if messages.isEmpty, let response = snapshot.response, !snapshot.isVoiceDraft {
            if !response.request.isEmpty { messages.append(.init(id: response.requestID, kind: .user, text: response.request)) }
            messages.append(.init(id: response.id, kind: .assistant, text: response.text, canSpeak: response.canSpeak))
        }
        if !snapshot.isVoiceDraft, snapshot.messages.isEmpty, !snapshot.request.isEmpty {
            if !messages.contains(where: { $0.id == snapshot.requestID }) {
                messages.append(.init(id: snapshot.requestID, kind: .user, text: snapshot.request))
            }
        }
        promptID = snapshot.isVoiceDraft ? nil : snapshot.requestPrompt?.id
        receipt = snapshot.isVoiceDraft || promptID != nil ? nil : snapshot.requestReceipt
        let thinkingPhase = snapshot.phase == .connecting || snapshot.phase == .working
        if !snapshot.isVoiceDraft && promptID == nil && thinkingPhase {
            let currentRows = messages
            let hasTrailingActivity = currentRows.last?.kind == .activity
            if let idx = currentRows.lastIndex(where: { $0.kind == .user }) {
                let hasAssistantAfterLastUser = currentRows[(idx + 1)...].contains(where: { $0.kind == .assistant && !$0.text.isEmpty })
                if !hasTrailingActivity && !hasAssistantAfterLastUser {
                    let activityID = "activity:" + currentRows[idx].id
                    let block = IslandActivityBlock(id: activityID, status: .working, items: snapshot.work)
                    messages.append(.init(id: activityID, kind: .activity, text: "", activity: block))
                }
            }
        }
        let hasActivityRow = messages.contains(where: { $0.kind == .activity })
        work = !hasActivityRow && !snapshot.isVoiceDraft && promptID == nil && snapshot.phase.isActive ? snapshot.work.last : nil
        greeting = messages.isEmpty && promptID == nil && !snapshot.phase.isActive ? snapshot.greeting : nil
        status = snapshot.phase == .stopping ? "Stopping…" : snapshot.inputStatus
        let cause = snapshot.phase == .failed ? snapshot.detail : snapshot.speechFailure
        let rows = messages
        failure = cause.flatMap { value in
            value.isEmpty || rows.contains(where: { $0.kind == .failure && $0.text == value }) ? nil : value
        }
        warning = cause == nil ? snapshot.speechNote : nil
    }
}

struct IslandReaderContentKey: Equatable {
    let content: IslandDetailContent
}

/// One mounted reader survives phase changes and command browsing. The command
/// list is an overlay in its exact viewport, so neither menu length nor filtering
/// feeds back into window height. The composer is the host's existing draft.
struct IslandDetailCard: View {
    @ObservedObject var controller: IslandController
    var includesTopBand = true
    @State private var chrome = IslandReaderChrome()
    @State private var scrollRequest: UUID?
    @State private var scrollButtonHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var snapshot: IslandActivitySnapshot { controller.state.snapshot }
    private var commanding: Bool { controller.commandQuery != nil }
    private var showScrollButton: Bool { chrome.hasMoreBelow && !commanding && (chrome.userScrolling || scrollButtonHovered) }

    @ViewBuilder var body: some View {
        if let onboarding = controller.onboardingCard, controller.state.snapshot.requestPrompt == nil {
            onboarding
        } else { conversationBody(IslandDetailContent(snapshot)) }
    }

    private func conversationBody(_ content: IslandDetailContent) -> some View {
        VStack(spacing: 0) {
            if includesTopBand { IslandTopBand(controller: controller, cameraWidth: 0, height: 32) }
            IslandReader(identity: snapshot.conversationID, contentKey: .init(content: content),
                         width: IslandLayout.readerWidth, pages: pages(content), footer: footer(content),
                         scrollRequest: scrollRequest, reduceMotion: reduceMotion,
                         viewportRange: min(controller.readerViewportHeight, controller.readingHeight)...controller.readingHeight,
                         onLayout: controller.onReaderLayout,
                         onBeginSelection: controller.focusComposerEditor, onMetrics: { next in
                             if next.chrome != chrome { chrome = next.chrome }
                             controller.measureReader(next.contentHeight)
                         })
                .frame(width: IslandLayout.readerWidth, height: controller.readerViewportHeight)
                .animation(reduceMotion ? nil : SignatureMotion.arrive(0.32), value: controller.readerViewportHeight)
                .maskedScrollEdges(top: chrome.topFaded, bottom: chrome.hasMoreBelow, topHeight: 14, bottomHeight: 18)
                .overlay(alignment: .bottom) {
                    Button { scrollRequest = UUID() } label: {
                        SignatureIcon(.scrollDown).frame(width: 30, height: 30)
                            .background(.black, in: Circle())
                            .overlay(Circle().strokeBorder(IslandNotchStyle.text.opacity(0.18)))
                    }.buttonStyle(SignatureButtonStyle())
                        .help("Scroll to latest message").accessibilityLabel("Scroll to latest message")
                        .accessibilityIdentifier("island.scroll-to-bottom")
                        .padding(.bottom, 6)
                        .onHover { scrollButtonHovered = $0 }
                        .opacity(showScrollButton ? 1 : 0)
                        .allowsHitTesting(showScrollButton)
                        .accessibilityHidden(!showScrollButton)
                        .animation(reduceMotion ? nil : SignatureMotion.arrive(0.18), value: showScrollButton)
                }
                .opacity(commanding ? 0 : 1)
                .animation(nil, value: commanding)
                .allowsHitTesting(!commanding).accessibilityHidden(commanding)
                .overlay {
                    ZStack {
                    if commanding {
                        Group {
                            if let commands = controller.commandContent { commands(controller, controller.readerViewportHeight) }
                            else { IslandCommandList(controller: controller, height: controller.readerViewportHeight) }
                        }.frame(width: IslandLayout.width - 12)
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
                    }
                    }.frame(width: IslandLayout.width - 12, height: controller.readerViewportHeight)
                        .clipped()
                        .animation(reduceMotion ? nil : SignatureMotion.arrive(0.28), value: commanding)
                }
                .padding(.horizontal, 12)
            controller.composerContent(controller)
                .padding(.horizontal, IslandLayout.composerInset)
                .padding(.top, IslandLayout.composerInset)
                .padding(.bottom, IslandLayout.composerInset)
        }
        .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)
        .font(SignatureTypography.font(size: 13))
        .frame(width: IslandLayout.width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityIdentifier("island.details")
    }

    /// Rows in fixed pages from the start of the thread:
    ///
    ///     messages  u0 a0 u1 x1 a1 u2 a2 u3 │ a3 u4 …
    ///     pages     ───────── 0 ───────────┘ └── 1 …
    ///
    /// Each page carries the kind of the row before it, which sets its first
    /// row's spacing, so a page renders the same alone as in one stack.
    private func pages(_ content: IslandDetailContent) -> [IslandReaderPage] {
        let rows = content.messages
        let live = controller.state.presentation == .details
        return stride(from: 0, to: rows.count, by: IslandReaderPage.rowCount).map { start in
            let page = IslandRowPage(rows: Array(rows[start..<min(rows.count, start + IslandReaderPage.rowCount)]),
                                     previous: start > 0 ? rows[start - 1].kind : nil, live: live)
            return IslandReaderPage(key: page) { [controller] in
                AnyView(IslandRowPageView(page: page, controller: controller))
            }
        }
    }

    private func footer(_ content: IslandDetailContent) -> IslandReaderPage {
        let footer = IslandDetailFooter(content: content, snapshot: snapshot, live: controller.state.presentation == .details)
        return IslandReaderPage(key: footer) { [controller] in AnyView(IslandDetailFooterView(footer: footer, controller: controller)) }
    }
}

/// One page of conversation rows. The first page carries the reader's top inset.
struct IslandRowPage: Equatable {
    let rows: [IslandMessage]
    let previous: IslandMessage.Kind?
    let live: Bool
}

struct IslandRowPageView: View {
    let page: IslandRowPage
    let controller: IslandController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(page.rows.enumerated()), id: \.element.id) { index, message in
                row(message)
                    .padding(.top, Self.spacing(message.kind, after: index == 0 ? page.previous : page.rows[index - 1].kind))
                    .id(message.id).accessibilityIdentifier("island.message." + message.id)
                    .modifier(IslandMessageEntrance())
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, page.previous == nil ? 10 : 0)
            .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func row(_ message: IslandMessage) -> some View {
        switch message.kind {
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                IslandRequestText(text: message.text, availableWidth: IslandLayout.readerWidth)
                if let detail = message.detail {
                    Text(detail).font(SignatureTypography.font(size: 10.5, mono: true))
                        .foregroundStyle(IslandNotchStyle.secondary).textSelection(.enabled)
                }
                if let status = message.status {
                    IslandMessageStatusLabel(status: status).font(SignatureTypography.font(size: 10.5, mono: true))
                        .foregroundStyle(IslandNotchStyle.secondary)
                        .padding(.trailing, 2)
                }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                if !message.text.isEmpty {
                    controller.responseContent(message.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let draft = message.draft {
                    IslandDraftCard(draft: draft) {
                        controller.copyDraft(messageID: message.id)
                    }
                }
                if !message.keptCanvases.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(message.keptCanvases) { canvas in
                            IslandKeptCanvasPill(canvas: canvas) {
                                controller.focusCanvas(id: canvas.id)
                            }
                        }
                    }
                }
                if let detail = message.detail {
                    Text(detail).font(SignatureTypography.font(size: 10.5, mono: true))
                        .foregroundStyle(IslandNotchStyle.secondary).textSelection(.enabled)
                        .accessibilityIdentifier("island.message.actions")
                }
            }.padding(.horizontal, 4)
        case .notice:
            Text(message.text).foregroundStyle(IslandNotchStyle.secondary)
                .textSelection(.enabled).padding(.horizontal, 4)
        case .failure:
            SignatureIssueRow { Text(message.text).textSelection(.enabled) }
                .padding(.horizontal, 4)
        case .activity:
            if let block = message.activity {
                IslandActivityRow(block: block, isLive: page.live)
                    .padding(.horizontal, 4)
            }
        case .userAction:
            if let action = message.userAction {
                IslandUserActionEcho(action: action)
                    .padding(.horizontal, 4)
            }
        }
    }

    static func spacing(_ kind: IslandMessage.Kind, after previous: IslandMessage.Kind?) -> CGFloat {
        guard let previous else { return 0 }
        if kind == .user { return 24 }
        if kind == .userAction { return 10 }
        if kind == .activity { return 12 }
        if kind == .assistant && previous == .activity { return 8 }
        return 14
    }
}

/// What follows the last row: a pending request, its receipt, the current
/// action, status and issues, or the greeting when there is nothing yet.
struct IslandDetailFooter: Equatable {
    let content: IslandDetailContent
    let leadsDocument: Bool
    let showsGreeting: Bool
    let greeting: String
    let live: Bool

    init(content: IslandDetailContent, snapshot: IslandActivitySnapshot, live: Bool) {
        // Rows render in their own pages; the footer depends only on whether any exist.
        var trailing = content
        trailing.messages = []
        self.content = trailing
        leadsDocument = content.messages.isEmpty
        showsGreeting = content.greeting != nil || (content.messages.isEmpty && content.promptID == nil && snapshot.isVoiceDraft)
        greeting = content.greeting ?? snapshot.greeting
        self.live = live
    }
}

struct IslandDetailFooterView: View {
    let footer: IslandDetailFooter
    let controller: IslandController

    var body: some View {
        let content = footer.content
        VStack(alignment: .leading, spacing: 0) {
            if let promptID = content.promptID { controller.requestContent(promptID).padding(.horizontal, 4).padding(.top, 20) }
            if let receipt = content.receipt {
                HStack(spacing: 8) {
                    SignatureIcon(.check)
                    Text(receipt.text).textSelection(.enabled)
                }.font(SignatureTypography.font(size: 13)).foregroundStyle(IslandNotchStyle.secondary)
                    .padding(.horizontal, 4).padding(.top, 16).id(receipt.id).modifier(IslandMessageEntrance())
                    .accessibilityIdentifier("island.request-receipt")
            }
            if let work = content.work {
                HStack(spacing: 8) {
                    SignatureIcon(.init(toolSymbol: work.symbol), live: footer.live)
                    Text(work.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }.font(SignatureTypography.font(size: 12)).foregroundStyle(IslandNotchStyle.secondary)
                    .padding(.horizontal, 4).padding(.top, 16).accessibilityIdentifier("island.current-action")
            }
            if let status = content.status { Text(status).foregroundStyle(IslandNotchStyle.secondary).padding(.horizontal, 4).padding(.top, 12) }
            if let failure = content.failure {
                SignatureIssueRow { Text(failure).textSelection(.enabled) }
                    .padding(.horizontal, 4).padding(.top, 12).accessibilityIdentifier("island.failure")
            } else if let warning = content.warning {
                SignatureIssueRow(warning: true) { Text(warning).textSelection(.enabled) }
                    .padding(.horizontal, 4).padding(.top, 12)
            }
            if footer.showsGreeting {
                IslandIdleMascotView(controller: controller, greeting: footer.greeting)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, footer.leadsDocument ? 10 : 0).padding(.bottom, 24)
            .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)
    }
}

/// One turn's collapsible agent activity block inside the notch.
/// Shows the live thinking icon while working, appends single-line tool rows
/// one after another, and collapses smoothly into a clickable settled row
/// the moment streaming begins or the turn finishes (staying open only on failure).
struct IslandActivityRow: View {
    let block: IslandActivityBlock
    let isLive: Bool
    @State private var expanded: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(block: IslandActivityBlock, isLive: Bool) {
        self.block = block
        self.isLive = isLive
        _expanded = State(initialValue: block.status == .working || block.status == .failed)
    }

    private var isWorking: Bool { block.status == .working }
    private var canToggle: Bool { !block.items.isEmpty }
    private var labelText: String {
        switch block.status {
        case .working: block.activeTitle ?? "Thinking"
        case .completed: block.settledTitle ?? "Worked"
        case .interrupted: "Stopped"
        case .failed: "Failed"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard canToggle else { return }
                withAnimation(reduced ? nil : SignatureMotion.arrive(0.28)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    if isWorking {
                        let headerIcon: SignatureIcon.Name = block.activeSymbol.map(SignatureIcon.Name.init(toolSymbol:)) ?? .thinking
                        SignatureIcon(headerIcon, live: isLive, size: 15)
                            .frame(width: 15, height: 15)
                            .transition(.opacity)
                    }
                    Text(labelText)
                        .font(SignatureTypography.font(size: 12.5))
                        .foregroundStyle(block.status == .failed ? IslandNotchStyle.error : IslandNotchStyle.secondary)
                        .contentTransition(.opacity)
                    if !isWorking && canToggle && (hovered || expanded) {
                        SignatureIcon(.chevron)
                            .scaleEffect(0.78)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .frame(width: 12, height: 12)
                            .foregroundStyle(IslandNotchStyle.secondary.opacity(0.8))
                            .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(canToggle)
            .onHover { inside in
                withAnimation(reduced ? nil : SignatureMotion.arrive(0.16)) {
                    hovered = inside
                }
            }
            .accessibilityIdentifier("island.activity.header")
            .accessibilityLabel(labelText)
            .accessibilityValue(canToggle ? (expanded ? "Expanded" : "Collapsed") : "")

            if expanded && !block.items.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(block.items) { item in
                        let activeStep = isWorking && item.status == "inProgress"
                        HStack(spacing: 7) {
                            SignatureIcon(.init(toolSymbol: item.symbol), live: isLive && activeStep, size: 14)
                                .frame(width: 14, height: 14)
                                .opacity(activeStep ? 1.0 : 0.68)
                            Text(item.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .font(SignatureTypography.font(size: 12))
                        .foregroundStyle(IslandNotchStyle.secondary.opacity(activeStep ? 0.95 : 0.72))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(IslandToolRowEntrance())
                        .accessibilityIdentifier("island.activity.item." + item.id)
                    }
                }
                .padding(.leading, 10)
                .padding(.top, 6)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(IslandNotchStyle.text.opacity(0.12))
                        .frame(width: 1)
                        .padding(.top, 6)
                }
                .transition(reduced ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
        .animation(reduced ? nil : SignatureMotion.arrive(0.32), value: isWorking)
        .animation(reduced ? nil : SignatureMotion.arrive(0.28), value: expanded)
        .onChange(of: block.status) { _, next in
            withAnimation(reduced ? nil : SignatureMotion.arrive(0.32)) {
                expanded = next == .working || next == .failed
            }
        }
        .accessibilityIdentifier("island.activity." + block.id)
    }
}

/// Glass etched pill echoing an automated event: a completed user desktop action (`wait_for` match)
/// sits right-justified with the pointer, on the user's side; a finished background command sits
/// left-justified with the terminal glyph, on Oko's side.
struct IslandUserActionEcho: View {
    let action: IslandUserAction

    var body: some View {
        HStack(spacing: 0) {
            if action.origin == .desktop { Spacer(minLength: 0) }
            HStack(spacing: 6) {
                if action.origin == .command {
                    SignatureIcon(.terminal, live: false, size: 12)
                        .foregroundStyle(IslandNotchStyle.secondary)
                        .accessibilityHidden(true)
                } else {
                    Canvas { ctx, sz in
                        let s = min(sz.width, sz.height) / 16.0
                        ctx.scaleBy(x: s, y: s)
                        var arrowCtx = ctx
                        arrowCtx.translateBy(x: 2.8, y: 2.4)
                        arrowCtx.scaleBy(x: 11.0 / 24.0, y: 11.0 / 24.0)
                        arrowCtx.opacity = 0.85
                        arrowCtx.fill(SignaturePointerIcon.arrowPath, with: .foreground)
                    }
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                }

                HStack(spacing: 4) {
                    Text(action.verb)
                        .foregroundStyle(IslandNotchStyle.secondary)
                    if let target = action.target, !target.isEmpty {
                        Text(target)
                            .foregroundStyle(IslandNotchStyle.text.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .font(SignatureTypography.font(size: 11.5))

                if let app = action.appName, !app.isEmpty {
                    Text(app)
                        .font(SignatureTypography.font(size: 10, mono: true))
                        .foregroundStyle(IslandNotchStyle.secondary.opacity(0.85))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(IslandNotchStyle.text.opacity(0.08), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(IslandNotchStyle.text.opacity(0.055), in: Capsule())
            .overlay(Capsule().strokeBorder(IslandNotchStyle.text.opacity(0.13), lineWidth: 1))
            if action.origin == .command { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: action.origin == .command ? .leading : .trailing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("island.user-action-echo")
    }
}

/// Quiet Focus pill beneath assistant prose when a canvas stays open (`keep: true`).
struct IslandKeptCanvasPill: View {
    let canvas: IslandCanvasRef
    let focus: @MainActor () -> Void

    var body: some View {
        Button(action: focus) {
            HStack(spacing: 6) {
                SignatureIcon(.canvas, live: false, size: 12)
                    .foregroundStyle(IslandNotchStyle.secondary)
                Text(canvas.title)
                    .font(SignatureTypography.font(size: 11.5))
                    .foregroundStyle(IslandNotchStyle.text.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("·")
                    .foregroundStyle(IslandNotchStyle.secondary.opacity(0.6))
                Text("Focus")
                    .font(SignatureTypography.font(size: 11.5))
                    .foregroundStyle(IslandNotchStyle.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(IslandNotchStyle.text.opacity(0.055), in: Capsule())
            .overlay(Capsule().strokeBorder(IslandNotchStyle.text.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus \(canvas.title)")
        .accessibilityIdentifier("island.kept-canvas." + canvas.id)
    }
}

private struct IslandToolRowEntrance: ViewModifier {
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content.opacity(appeared || reduced ? 1 : 0)
            .onAppear { withAnimation(reduced ? nil : SignatureMotion.arrive(0.22)) { appeared = true } }
    }
}

/// A draft written for the user's own text field: the text as written, what the host did
/// with it, and Copy. The host owns the outcome wording.
struct IslandDraftCard: View {
    let draft: IslandDraft
    let copy: @MainActor () -> Bool
    private var statusColor: Color {
        switch draft.outcome {
        case .failed: IslandNotchStyle.error
        case .unconfirmed: IslandNotchStyle.attention
        default: IslandNotchStyle.secondary
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(draft.text).font(SignatureTypography.font(size: 13)).lineSpacing(3)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("island.draft.text")
            HStack(spacing: 6) {
                if let status = draft.status {
                    if let outcome = draft.outcome { Image(systemName: outcome.symbol).accessibilityHidden(true) }
                    Text(status).accessibilityIdentifier("island.draft.status")
                }
                Spacer(minLength: 8)
                SignatureCopyButton("Copy draft", text: draft.text, label: "Copy", size: 24, copy: copy)
                    .accessibilityIdentifier("island.draft.copy")
            }.font(SignatureTypography.font(size: 11.5))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(IslandNotchStyle.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(IslandNotchStyle.text.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("island.draft")
    }
}

/// One cancellable deadline per mounted label, anchored by the host's status
/// transition time. Closing/reopening a surface cannot restart the badge.
public struct IslandMessageStatusLabel: View {
    public let status: IslandMessageStatus
    @State private var date = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduced
    public init(status: IslandMessageStatus) { self.status = status }
    public var body: some View {
        Group {
            if status.isVisible(at: date) {
                switch status.indicator {
                case .text:
                    Text(status.text)
                case .pending:
                    IslandDeliveryPendingView()
                        .foregroundStyle(IslandNotchStyle.secondary.opacity(0.85))
                case .delivered:
                    IslandDeliveryTickView(double: false)
                        .foregroundStyle(IslandNotchStyle.secondary)
                case .ingested:
                    IslandDeliveryTickView(double: true)
                        .foregroundStyle(IslandNotchStyle.text.opacity(0.78))
                }
            }
        }
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: status.indicator)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.text)
            .help(status.text)
            .task(id: status) {
                date = .now
                guard let deadline = status.expiresAt else { return }
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0 { do { try await Task.sleep(for: .seconds(remaining)) } catch { return } }
                guard !Task.isCancelled else { return }
                date = .now
            }
    }
}

/// Single tick for delivered, parallel double tick for ingested.
private struct IslandDeliveryTickView: View {
    let double: Bool
    private static let stroke = StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
    var body: some View {
        Path { path in
            let firstOriginX: CGFloat = double ? 1.2 : 1.5
            path.move(to: CGPoint(x: firstOriginX, y: 5.4))
            path.addLine(to: CGPoint(x: firstOriginX + 3.0, y: 8.3))
            path.addLine(to: CGPoint(x: firstOriginX + 9.0, y: 2.0))
            if double {
                // Second tick tucked cleanly parallel to the first rising stroke without crossing it.
                path.move(to: CGPoint(x: 7.4, y: 7.1))
                path.addLine(to: CGPoint(x: 8.6, y: 8.3))
                path.addLine(to: CGPoint(x: 14.6, y: 2.0))
            }
        }
        .stroke(style: Self.stroke)
        .frame(width: double ? 16 : 12, height: 10)
    }
}

/// Subtle clock glyph for a queued follow-up waiting to be sent.
private struct IslandDeliveryPendingView: View {
    private static let stroke = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
    var body: some View {
        Path { path in
            path.addEllipse(in: CGRect(x: 1.0, y: 1.0, width: 8.0, height: 8.0))
            path.move(to: CGPoint(x: 5.0, y: 2.8))
            path.addLine(to: CGPoint(x: 5.0, y: 5.0))
            path.addLine(to: CGPoint(x: 6.7, y: 5.9))
        }
        .stroke(style: Self.stroke)
        .frame(width: 10, height: 10)
    }
}

private struct IslandMessageEntrance: ViewModifier {
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.islandReaderRestoresHistory) private var restoresHistory
    func body(content: Content) -> some View {
        let shown = appeared || reduced || restoresHistory
        return content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 4)
            .onAppear { withAnimation(reduced ? nil : SignatureMotion.arrive(0.32)) { appeared = true } }
    }
}

/// The conversation renders submitted text. The composer owns dictation.
struct IslandRequestText: View {
    let text: String
    var availableWidth: CGFloat = IslandLayout.readerWidth
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(text)
                .font(SignatureTypography.font(size: 13))
                .foregroundStyle(IslandNotchStyle.text)
                .lineSpacing(3).textSelection(.enabled)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .frame(minWidth: 46, minHeight: 32, alignment: .trailing)
                .background(IslandNotchStyle.text.opacity(0.1), in: UnevenRoundedRectangle(
                    topLeadingRadius: 15, bottomLeadingRadius: 15, bottomTrailingRadius: 5, topTrailingRadius: 15))
                .frame(maxWidth: availableWidth * 0.8, alignment: .trailing)
        }.frame(width: availableWidth, alignment: .trailing)
            .accessibilityIdentifier("island.request")
    }
}
