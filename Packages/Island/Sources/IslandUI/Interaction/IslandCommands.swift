import SwiftUI
import IslandCore

public enum IslandCommand: String, CaseIterable, Identifiable {
    case new, copy, speak, stop, context, history, panel, settings
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .new: "New conversation"; case .copy: "Copy last answer"; case .speak: "Speak last answer"
        case .stop: "Stop"; case .context: "Add window context"; case .history: "History"
        case .panel: "Open the panel"; case .settings: "Settings"
        }
    }
    var icon: SignatureIcon.Name {
        switch self {
        case .new: .compose; case .copy: .copy; case .speak: .speak; case .stop: .stop
        case .context: .window; case .history: .history; case .panel: .hide; case .settings: .settings
        }
    }
    public static func matching(_ query: String) -> [Self] {
        let word = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let named = allCases.filter { $0.rawValue.hasPrefix(word) }
        return named + allCases.filter { !named.contains($0) && $0.title.lowercased().contains(word) }
    }
    func action(for snapshot: IslandActivitySnapshot) -> IslandHostAction? {
        switch self {
        case .new: snapshot.canNavigate ? .newConversation : nil
        case .copy: snapshot.lastAnswer.map { .copyResponse(messageID: $0.id) }
        case .speak: !snapshot.isVoiceDraft && !snapshot.playbackActive && snapshot.lastAnswer?.canSpeak == true
            ? snapshot.lastAnswer.map { .speakResponse(messageID: $0.id) } : nil
        case .stop: snapshot.canStop ? .stop : nil
        case .context: snapshot.isVoiceDraft ? nil : .addContext
        case .history: snapshot.canNavigate ? .history : nil
        case .panel: .openConversation
        case .settings: .settings
        }
    }
}

struct IslandCommandList: View {
    @ObservedObject var controller: IslandController
    let height: CGFloat
    @State private var hoverGate = IslandPointerHoverGate()
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 1) {
                    Spacer(minLength: 0)
                    if controller.commands.isEmpty {
                        Text("No command by that name").font(SignatureTypography.font(size: 13))
                            .foregroundStyle(IslandNotchStyle.secondary).padding(10)
                    }
                    ForEach(Array(controller.commands.enumerated()), id: \.element) { index, command in
                        Button { controller.runCommand(command) } label: {
                            HStack(spacing: 10) {
                                SignatureIcon(command.icon)
                                Text(command.title)
                                Spacer(minLength: 4)
                                Text("/" + command.rawValue).font(SignatureTypography.font(size: 11.5, mono: true))
                                    .opacity(0.5)
                            }.font(SignatureTypography.font(size: 13))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SignatureButtonStyle(selected: index == controller.commandIndex))
                        .disabled(command.action(for: controller.state.snapshot) == nil)
                        .help(command.title).accessibilityLabel(command.title)
                        .accessibilityAddTraits(index == controller.commandIndex ? .isSelected : [])
                        .onContinuousHover { phase in
                            if case .active = phase, hoverGate.shouldSelect(at: NSEvent.mouseLocation) {
                                controller.selectCommand(index)
                            }
                        }
                        .id(command)
                    }
                }.frame(minHeight: max(0, height - 10), alignment: .bottom)
                    .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: controller.selectedCommand) { _, command in
                if let command { proxy.scrollTo(command) }
            }
        }.frame(height: height).clipped().accessibilityIdentifier("island.commands")
            .onAppear { hoverGate.arm(at: NSEvent.mouseLocation) }
            .onChange(of: controller.commands) { _, _ in hoverGate.arm(at: NSEvent.mouseLocation) }
    }
}

/// Prevents a stationary pointer already resting over the menu from overriding
/// the default first-match selection until the user actually moves the mouse.
public struct IslandPointerHoverGate: Equatable, Sendable {
    private var anchor: CGPoint?
    private var unlocked = false
    private let threshold: CGFloat
    public init(threshold: CGFloat = 2) { self.threshold = threshold }
    public mutating func arm(at location: CGPoint) {
        anchor = location
        unlocked = false
    }
    public mutating func shouldSelect(at location: CGPoint) -> Bool {
        if unlocked { return true }
        guard let anchor else {
            self.anchor = location
            return false
        }
        if hypot(location.x - anchor.x, location.y - anchor.y) >= threshold {
            unlocked = true
            return true
        }
        return false
    }
}

/// Shared native surface budget, including the editor at its largest size.
public enum IslandLayout {
    public static let width: CGFloat = 520
    public static let readerWidth: CGFloat = width - 24
    public static let minimumReaderHeight: CGFloat = 188
    public static let maximumReaderHeight: CGFloat = 468
    public static let composerMinimumHeight: CGFloat = 30
    public static let composerMaximumHeight: CGFloat = 132
    public static let outerCornerRadius: CGFloat = IslandDesignTokens.radius
    public static let composerInset: CGFloat = 10
    /// Dynamically keeps the composer's inner radius concentric with the outer surface radius.
    public static var composerCornerRadius: CGFloat { max(8, outerCornerRadius - composerInset) }
    public static let backingHeightFraction: CGFloat = 0.82
}

/// Height belongs to the reader, never to the command list or activity phase.
/// Shorter content retains empty space below it while the notch is engaged.
struct IslandReadingLayout {
    private(set) var natural: CGFloat = IslandLayout.minimumReaderHeight
    private(set) var held: CGFloat = IslandLayout.minimumReaderHeight
    mutating func measure(_ height: CGFloat, cap: CGFloat, preserve: Bool, commanding: Bool) {
        guard height.isFinite, height > 0 else { return }
        natural = min(cap, max(IslandLayout.minimumReaderHeight, ceil(height)))
        guard !commanding else { return }
        held = min(cap, preserve ? max(held, natural) : natural)
    }
    mutating func settle(cap: CGFloat) { held = min(cap, natural) }
}
