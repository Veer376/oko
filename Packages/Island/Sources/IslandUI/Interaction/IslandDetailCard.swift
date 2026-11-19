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
        work = !snapshot.isVoiceDraft && promptID == nil && snapshot.phase.isActive ? snapshot.work.last : nil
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
    @State private var metrics = IslandReaderMetrics()
    @State private var scrollRequest: UUID?
    @State private var scrollButtonHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var snapshot: IslandActivitySnapshot { controller.state.snapshot }
    private var content: IslandDetailContent { .init(snapshot) }
    private var commanding: Bool { controller.commandQuery != nil }
    private var showScrollButton: Bool { metrics.hasMoreBelow && !commanding && (metrics.userScrolling || scrollButtonHovered) }

    @ViewBuilder var body: some View {
        if let onboarding = controller.onboardingCard, controller.state.snapshot.requestPrompt == nil {
            onboarding
        } else { conversationBody }
    }

    private var conversationBody: some View {
        VStack(spacing: 0) {
            if includesTopBand { IslandTopBand(controller: controller, cameraWidth: 0, height: 32) }
            IslandReader(identity: snapshot.conversationID, contentKey: .init(content: content),
                         width: IslandLayout.readerWidth, content: AnyView(readerContent),
                         scrollRequest: scrollRequest, reduceMotion: reduceMotion,
                         viewportRange: min(controller.readerViewportHeight, controller.readingHeight)...controller.readingHeight,
                         onLayout: controller.onReaderLayout,
                         onBeginSelection: controller.focusComposerEditor, onMetrics: { next in
                             metrics = next; controller.measureReader(next.contentHeight)
                         })
                .frame(width: IslandLayout.readerWidth, height: controller.readerViewportHeight)
                .animation(reduceMotion ? nil : SignatureMotion.arrive(0.32), value: controller.readerViewportHeight)
                .maskedScrollEdges(top: metrics.offset > 2, bottom: metrics.hasMoreBelow, topHeight: 14, bottomHeight: 18)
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
                        }.frame(width: IslandLayout.width - 16)
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
                    }
                    }.frame(width: IslandLayout.width - 16, height: controller.readerViewportHeight)
                        .clipped()
                        .animation(reduceMotion ? nil : SignatureMotion.arrive(0.28), value: commanding)
                }
                .padding(.horizontal, 16)
            controller.composerContent(controller)
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
        }
        .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)
        .font(SignatureTypography.font(size: 13))
        .frame(width: IslandLayout.width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityIdentifier("island.details")
    }

    private var readerContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(content.messages.enumerated()), id: \.element.id) { index, message in
                Group {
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
                    }
                }.padding(.top, index == 0 ? 0 : message.kind == .user ? 26 : 14)
                    .id(message.id).accessibilityIdentifier("island.message." + message.id)
                    .modifier(IslandMessageEntrance())
            }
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
                    SignatureIcon(.init(toolSymbol: work.symbol), live: controller.state.presentation == .details)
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
            if let greeting = content.greeting {
                Text(greeting).font(SignatureTypography.font(size: 19, weight: .medium)).padding(.horizontal, 6).padding(.top, 24).padding(.bottom, 16)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10).padding(.bottom, 24)
            .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)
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
    public init(status: IslandMessageStatus) { self.status = status }
    public var body: some View {
        Group { if status.isVisible(at: date) { Text(status.text) } }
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

private struct IslandMessageEntrance: ViewModifier {
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content.opacity(appeared || reduced ? 1 : 0).offset(y: appeared || reduced ? 0 : 6)
            .onAppear { withAnimation(reduced ? nil : SignatureMotion.arrive(0.4)) { appeared = true } }
    }
}

/// The conversation renders submitted text. The composer owns dictation.
struct IslandRequestText: View {
    let text: String
    var availableWidth: CGFloat = 376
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
