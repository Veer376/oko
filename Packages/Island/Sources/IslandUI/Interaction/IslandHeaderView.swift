import AppKit
import SwiftUI
import IslandCore

/// Keep the eyes and event/activity on opposite sides of the physical camera.
struct IslandTopBand: View {
    @ObservedObject var controller: IslandController
    let cameraWidth: CGFloat
    let height: CGFloat

    var body: some View {
        let wingWidth = max(0, (IslandLayout.width - cameraWidth) / 2 - 16)
        HStack(spacing: 0) {
            IslandBrandMark(controller.state.snapshot, activity: controller.state.liveActivity, cue: controller.state.headerCue)
                .frame(width: wingWidth, alignment: .leading).accessibilityHidden(true)
            Color.clear.frame(width: cameraWidth)
            Group {
                if let cue = controller.state.headerCue { IslandCueTrailing(cue: cue) }
                else if let activity = controller.state.liveActivity {
                    IslandLiveActivityView(activity: activity, snapshot: controller.state.snapshot,
                                           active: controller.state.presentation == .details)
                }
            }.frame(width: wingWidth, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(width: IslandLayout.width, height: max(32, height))
        .opacity(controller.onboardingCard != nil && controller.state.snapshot.requestPrompt == nil ? 0 : 1)
        .accessibilityHidden(controller.onboardingCard != nil && controller.state.snapshot.requestPrompt == nil)
        .accessibilityIdentifier("island.header")
    }
}

struct IslandCueTrailing: View {
    static let iconWidth: CGFloat = 20
    static let spacing: CGFloat = 7
    let cue: IslandHeaderCue

    var body: some View {
        HStack(spacing: Self.spacing) {
            Text(cue.title).font(SignatureTypography.font(size: 12, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
            IslandCueIcon(indicator: cue.indicator).id(cue.id)
                .frame(width: Self.iconWidth, height: Self.iconWidth)
                .accessibilityHidden(true)
        }
        .foregroundStyle(IslandNotchStyle.text)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .help(cue.detail.isEmpty ? cue.title : cue.detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cue.title).accessibilityValue(cue.detail)
        .accessibilityIdentifier("island.cue.trailing")
    }
}

private struct IslandCueIcon: View {
    let indicator: IslandCueIndicator
    @State private var appIcon: NSImage?

    var body: some View {
        if case .application = indicator {
            Group {
                if let appIcon {
                    Image(nsImage: appIcon).renderingMode(.original).resizable().scaledToFit()
                        .frame(width: 16, height: 16)
                } else { fallback }
            }.task {
                let image = await IslandApplicationIcons.image(for: indicator)
                guard !Task.isCancelled else { return }
                appIcon = image
            }
        } else { fallback }
    }

    private var fallback: some View {
        Image(systemName: indicator.fallbackSymbol).font(.system(size: 14, weight: .medium))
    }
}

/// Only the icon slot waits for AppKit. Identity comes from the actual insert,
/// so switching frontmost apps cannot change the displayed destination.
@MainActor
enum IslandApplicationIcons {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>(); cache.countLimit = 32
        return cache
    }()

    static func image(for indicator: IslandCueIndicator) async -> NSImage? {
        guard case let .application(bundleID, processID, launchedAt) = indicator, !bundleID.isEmpty else { return nil }
        let key = "\(bundleID):\(processID):\(launchedAt)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let lookup = Task.detached(priority: .userInitiated) { () -> NSImage? in
            guard !Task.isCancelled else { return nil }
            let workspace = NSWorkspace.shared
            if let app = NSRunningApplication(processIdentifier: processID), !app.isTerminated, app.bundleIdentifier == bundleID,
               app.launchDate?.ISO8601Format(.init(includingFractionalSeconds: true)) == launchedAt {
                if let icon = app.icon { return icon }
                if let url = app.bundleURL { return workspace.icon(forFile: url.path) }
            }
            guard !Task.isCancelled, let url = workspace.urlForApplication(withBundleIdentifier: bundleID),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return workspace.icon(forFile: url.path)
        }
        let icon = await withTaskCancellationHandler { await lookup.value } onCancel: { lookup.cancel() }
        guard !Task.isCancelled else { return nil }
        if let icon { cache.setObject(icon, forKey: key) }
        return icon
    }
}

/// The notch is the product's body: black, with one warm-white ink on it.
/// The only hues are the two signals. Values come from Design/tokens.json.
enum IslandNotchStyle {
    static let text = Color(nsColor: IslandDesignTokens.signatureInk)
    static let secondary = text.opacity(0.56)
    static let accent = text
    static let error = Color(nsColor: IslandDesignTokens.signatureFailure)
    static let attention = Color(nsColor: IslandDesignTokens.signatureAttention)
}

/// The mark is the eyes, and the eyes report what is actually happening: the
/// state, the running tool, a warning or failure as light, and what just ended.
struct IslandBrandMark: View {
    var state = SignatureEyeState.idle
    var level: Double?
    var tool: SignatureEyeGesture?
    var signal: SignatureEyeSignal?
    var outcome: SignatureEyeOutcome?
    var active = true

    init() {}
    init(_ snapshot: IslandActivitySnapshot, activity: IslandLiveActivity? = nil, cue: IslandHeaderCue? = nil, active: Bool = true) {
        self.active = active
        let asks: SignatureEyeState = snapshot.requestPrompt?.kind == .question ? .question : .access
        state = activity?.kind == .voiceSetup ? .idle :
            cue?.severity == .failure ? .failing : cue?.requiresAttention == true ? asks : SignatureEyeState(snapshot)
        signal = cue?.severity == .failure ? .failure :
            cue?.requiresAttention == true || cue?.warns == true || snapshot.requestPrompt != nil ? .attention : nil
        level = snapshot.microphoneActive ? Double(snapshot.inputLevel) : nil
        tool = activity.flatMap { $0.kind == .tool ? SignatureEyeGesture(toolSymbol: $0.symbol) : nil }
        outcome = cue.flatMap(SignatureEyeOutcome.init) ?? SignatureEyeOutcome(snapshot)
    }

    var body: some View {
        SignatureEyes(state: state, level: level, tool: tool, signal: signal, outcome: outcome, active: active)
            .frame(width: 23, height: 16)
    }
}

struct IslandIconButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }.buttonStyle(IslandIconButtonStyle()).help(title).accessibilityLabel(title)
    }
}

private struct IslandIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IslandButtonLabel(configuration: configuration)
    }
    private struct IslandButtonLabel: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false
        var body: some View {
            configuration.label
                .foregroundStyle(IslandNotchStyle.text.opacity(enabled ? hovered ? 1 : 0.74 : 0.35))
                .background(Color.white.opacity(enabled && (hovered || configuration.isPressed) ? 0.09 : 0),
                            in: RoundedRectangle(cornerRadius: 8))
                .animation(reduceMotion ? nil : .easeOut(duration: IslandDesignTokens.feedback), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

/// Animation runs only for a real playback snapshot. Input bars use actual
/// capture level; a finalization operation never keeps the microphone moving.
public struct IslandSignal: View {
    let snapshot: IslandActivitySnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(snapshot: IslandActivitySnapshot) { self.snapshot = snapshot }
    public var body: some View {
        Group {
            if snapshot.playbackActive && !snapshot.microphoneActive && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    bars(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else { bars(time: 0) }
        }
        .frame(width: 16, height: 18)
        .foregroundStyle(snapshot.microphoneActive ? IslandNotchStyle.accent : IslandNotchStyle.text)
        .accessibilityHidden(true)
    }
    private func bars(time: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<4) { index in
                let level = reduceMotion ? 0 : snapshot.microphoneActive ? Double(snapshot.inputLevel) :
                    snapshot.playbackActive ? (sin(time * 8 + Double(index) * 1.7) + 1) / 2 : 0
                Capsule().frame(width: 2, height: 4 + CGFloat(level) * CGFloat([7, 12, 9, 5][index]))
            }
        }
    }
}

/// Kept for public fixture callers; the permanent compact phase marker is gone.
struct IslandActivityIndicator: View {
    let snapshot: IslandActivitySnapshot
    var body: some View {
        Group {
            if snapshot.microphoneActive || snapshot.playbackActive { IslandSignal(snapshot: snapshot) }
            else { IslandBrandMark(snapshot) }
        }
    }
}
