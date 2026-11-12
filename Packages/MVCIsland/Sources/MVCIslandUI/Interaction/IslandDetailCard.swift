import AppKit
import SwiftUI
import MVCIslandCore

/// Conversation identity is independent of turn/capture identity. Projection
/// never owns a second history and never interprets an old answer as a new one.
struct IslandDetailContent: Equatable {
    var messages: [IslandMessage]
    let liveRequestID: String?
    let promptID: String?
    let receipt: IslandMessage?
    let work: IslandWorkActivity?
    let greeting: String?
    let status: String?
    let failure: String?

    init(_ snapshot: IslandActivitySnapshot) {
        messages = snapshot.messages
        liveRequestID = snapshot.isVoiceDraft ? snapshot.requestID : nil
        // Snapshot-only fixtures and small package clients can still supply a
        // single request/answer. The application always supplies its timeline.
        if messages.isEmpty, let response = snapshot.response, !snapshot.isVoiceDraft {
            if !response.request.isEmpty { messages.append(.init(id: response.requestID, kind: .user, text: response.request)) }
            messages.append(.init(id: response.id, kind: .assistant, text: response.text, canSpeak: response.canSpeak))
        }
        if snapshot.isVoiceDraft || (snapshot.messages.isEmpty && !snapshot.request.isEmpty && !messages.contains { $0.id == snapshot.requestID }) {
            if !messages.contains(where: { $0.id == snapshot.requestID }) {
                messages.append(.init(id: snapshot.requestID, kind: .user, text: snapshot.request))
            }
        }
        promptID = snapshot.isVoiceDraft ? nil : snapshot.requestPrompt?.id
        receipt = snapshot.isVoiceDraft || promptID != nil ? nil : snapshot.requestReceipt
        work = !snapshot.isVoiceDraft && promptID == nil && snapshot.phase.isActive ? snapshot.work.last : nil
        greeting = messages.isEmpty && promptID == nil && !snapshot.phase.isActive ? snapshot.greeting : nil
        status = snapshot.phase == .stopping ? "Stopping…" : snapshot.inputStatus
        let cause = snapshot.phase == .failed ? snapshot.detail : snapshot.speechFailure ?? snapshot.speechNote
        let rows = messages
        failure = cause.flatMap { value in
            value.isEmpty || rows.contains(where: { $0.kind == .notice && $0.text == value }) ? nil : value
        }
    }
}

struct IslandReaderContentKey: Equatable {
    let content: IslandDetailContent
}

/// One mounted reader survives phase changes and command browsing. The command
/// list is an overlay in its exact viewport, so neither menu length nor filtering
/// feeds back into window height. The composer is the host's existing draft.
struct IslandDetailCard: View {
    @ObservedObject var controller: MVCIslandController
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
                // The fades are cut out of the reader, not painted over it:
                // the notch body may be glass, so there is no surface colour to match.
                .mask {
                    Rectangle()
                        .overlay(alignment: .top) {
                            ScrollEdgeFade(edge: .top, surface: .black, height: 14).opacity(metrics.offset > 2 ? 1 : 0)
                                .blendMode(.destinationOut)
                        }
                        .overlay(alignment: .bottom) {
                            ScrollEdgeFade(edge: .bottom, surface: .black, height: 18).opacity(metrics.hasMoreBelow ? 1 : 0)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                }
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
                            IslandRequestText(text: message.text, availableWidth: IslandLayout.readerWidth, live: message.id == content.liveRequestID)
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
                        controller.responseContent(message.text).padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    case .notice:
                        Text(message.text).foregroundStyle(IslandNotchStyle.secondary)
                            .textSelection(.enabled).padding(.horizontal, 4)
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
            if let failure = content.failure { Text(failure).foregroundStyle(IslandNotchStyle.secondary).textSelection(.enabled).padding(.horizontal, 4).padding(.top, 12) }
            if let greeting = content.greeting {
                Text(greeting).font(SignatureTypography.font(size: 19, weight: .medium)).padding(.horizontal, 6).padding(.top, 24).padding(.bottom, 16)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10).padding(.bottom, 24)
            .foregroundStyle(IslandNotchStyle.text).environment(\.colorScheme, .dark)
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

/// The exact same bubble is retained through recognition, submission and reply.
/// It never folds or becomes a button; native text selection owns the gesture.
struct IslandRequestText: View {
    let text: String
    var availableWidth: CGFloat = 376
    var live = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var previous = ""
    @State private var stableCount = 0
    @State private var reveal: Double = 1
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            IslandTranscriptInk(text: text, live: live, stableCount: stableCount, reveal: reduced || !live ? 1 : reveal)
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
            .task(id: text) {
                let prefix = previous.commonPrefix(with: text)
                previous = text
                guard live, !reduced, prefix != text else { reveal = 1; return }
                stableCount = prefix.count; reveal = 0
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(SignatureMotion.arrive(0.34)) { reveal = 1 }
            }
    }
}

/// Colour only the incoming recognition suffix. This is still one selectable
/// text layout, including when the recognizer corrects a partial word in place.
private struct IslandTranscriptInk: View, Animatable {
    let text: String
    let live: Bool
    let stableCount: Int
    nonisolated var reveal: Double
    nonisolated var animatableData: Double { get { reveal } set { reveal = newValue } }
    var body: some View {
        var ink = AttributedString(text.isEmpty ? " " : text)
        if live && !text.isEmpty {
            let split = ink.characters.index(ink.startIndex, offsetBy: min(stableCount, ink.characters.count))
            let word = ink.characters.lastIndex(where: { $0.isWhitespace }).map { ink.characters.index(after: $0) } ?? ink.startIndex
            ink[split...].foregroundColor = IslandNotchStyle.text.opacity(reveal)
            ink[word...].foregroundColor = IslandNotchStyle.text.opacity(0.56)
            ink[max(split, word)...].foregroundColor = IslandNotchStyle.text.opacity(0.56 * reveal)
        }
        return Text(ink)
    }
}
