import AppKit
import SwiftUI
import MVCIslandCore

/// Reads the canonical turn without owning a draft, tools or execution.
struct IslandDetailCard: View {
    @ObservedObject var controller: MVCIslandController
    var includesTopBand = true
    private var snapshot: IslandActivitySnapshot { controller.state.snapshot }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if includesTopBand { IslandTopBand(controller: controller, cameraWidth: 0, height: 32) }
            if let request = snapshot.permissionRequest {
                permissionCard(request)
            } else if snapshot.phase == .failed {
                Text(snapshot.title).font(.system(size: 14, weight: .medium))
                Text(snapshot.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(3)
            } else if snapshot.responseText.isEmpty && snapshot.work.isEmpty {
                if snapshot.phase.isActive {
                    Text(snapshot.request.isEmpty ? snapshot.title : snapshot.request).font(.system(size: 14)).lineLimit(3)
                    if !snapshot.detail.isEmpty { Text(snapshot.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(2) }
                } else { Text(snapshot.request.isEmpty ? snapshot.greeting : snapshot.request).font(.system(size: 14)).lineLimit(3) }
            }
            if let status = snapshot.inputStatus { Text(status).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            ForEach(snapshot.permissionRequest == nil ? snapshot.work : []) { activity in
                VStack(alignment: .leading, spacing: 4) {
                    Text(activity.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    if !activity.command.isEmpty { Text(activity.command).font(.system(size: 12, design: .monospaced)).lineLimit(2) }
                }
            }
            if snapshot.permissionRequest == nil, let worked = snapshot.worked { Text(worked).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)) }
            if snapshot.permissionRequest == nil && !snapshot.responseText.isEmpty {
                ScrollView {
                    controller.responseContent(snapshot.responseText).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(height: controller.readingExpanded ? controller.readingHeight : 82)
                .background(IslandReadingGesture(expanded: controller.readingExpanded) { controller.setReadingExpanded(true) })
            }
            if let failure = snapshot.speechFailure { Text(failure).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(3) }
            else if let note = snapshot.speechNote { Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(2) }
            HStack(spacing: 4) {
                if !snapshot.responseText.isEmpty {
                    IslandIconButton(symbol: controller.readingExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", title: controller.readingExpanded ? "Reduce reading area" : "Expand reading area") {
                        controller.setReadingExpanded(!controller.readingExpanded)
                    }
                }
                Spacer(minLength: 0)
                if snapshot.canStop {
                    IslandIconButton(symbol: snapshot.phase == .stopping ? "stop.circle.fill" : "stop.fill", title: snapshot.phase == .stopping ? "Force stop" : "Stop") {
                        controller.dispatch(.interaction(.actionSelected(.stop)))
                    }
                }
                IslandIconButton(symbol: "arrow.up.right", title: "Open conversation") { controller.dispatch(.interaction(.actionSelected(.openConversation))) }
            }
        }.foregroundStyle(.white).padding(16).frame(width: 400, alignment: .leading).contentShape(Rectangle())
    }
    private func permissionCard(_ request: IslandPermissionRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Label(request.title, systemImage: "lock.shield").font(.system(size: 14, weight: .medium)).lineLimit(2)
                Spacer(minLength: 4)
                if request.count > 1 { Text("1 of \(request.count)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)) }
            }
            Text(request.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { permissionButtons(request.id) }
                VStack(alignment: .leading, spacing: 8) { permissionButtons(request.id) }
            }
            Button("Access details") { controller.dispatch(.interaction(.actionSelected(.permissionDetails))) }
                .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
        }.accessibilityElement(children: .contain).accessibilityLabel("Access needed")
    }
    @ViewBuilder private func permissionButtons(_ id: String) -> some View {
        permissionButton("Not now", id: id, choice: .notNow)
        permissionButton("This chat", id: id, choice: .thisChat)
            .help("Allow until Companion quits")
        permissionButton("Always", id: id, choice: .always)
            .help("Save access for future chats")
    }
    private func permissionButton(_ title: String, id: String, choice: IslandPermissionChoice) -> some View {
        Button { controller.dispatch(.interaction(.actionSelected(.permissionDecision(requestID: id, choice: choice)))) } label: {
            Text(title).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 8)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct IslandTopBand: View {
    @ObservedObject var controller: MVCIslandController
    let cameraWidth: CGFloat
    let height: CGFloat
    var body: some View {
        HStack(spacing: 0) {
            IslandActivityIndicator(snapshot: controller.state.snapshot).frame(width: 16, height: 16).frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: cameraWidth)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { newButton; settingsButton }
                settingsButton
                Color.clear.frame(width: 0)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(.horizontal, 16).frame(width: 400, height: max(32, height))
    }
    private var newButton: some View {
        IslandIconButton(symbol: "square.and.pencil", title: "New conversation") { controller.dispatch(.interaction(.actionSelected(.newConversation))) }
            .disabled(!controller.state.snapshot.canNavigate)
    }
    private var settingsButton: some View {
        IslandIconButton(symbol: "gearshape", title: "Settings") { controller.dispatch(.interaction(.actionSelected(.settings))) }
    }
}

private struct IslandIconButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).frame(width: 32, height: 32).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(hovered ? 1 : 0.7))
            .background(hovered ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .help(title).accessibilityLabel(title).onHover { hovered = $0 }
    }
}

/// Consume the first downward scroll over the response to grow its viewport.
/// One scroll view stays mounted across expansion and streaming updates.
private struct IslandReadingGesture: NSViewRepresentable {
    let expanded: Bool
    let expand: @MainActor () -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(); context.coordinator.view = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak coordinator = context.coordinator] event in
            let consumed = MainActor.assumeIsolated {
                guard let coordinator, !coordinator.expanded, let view = coordinator.view,
                      view.window === event.window, event.scrollingDeltaY < 0,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return false }
                coordinator.expand?(); return true
            }
            return consumed ? nil : event
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.expanded = expanded; context.coordinator.expand = expand }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil; coordinator.expand = nil
    }
    @MainActor final class Coordinator {
        weak var view: NSView?
        var expanded = false
        var expand: (@MainActor () -> Void)?
        var monitor: Any?
    }
}

public struct IslandSignal: View {
    let snapshot: IslandActivitySnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(snapshot: IslandActivitySnapshot) { self.snapshot = snapshot }
    public var body: some View {
        Group {
            if snapshot.phase == .speaking && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in bars(time: context.date.timeIntervalSinceReferenceDate) }
            } else { bars(time: 0) }
        }.frame(width: 16, height: 16).accessibilityHidden(true)
    }
    private func bars(time: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<4) { index in
                let level = reduceMotion ? 0 : snapshot.microphoneActive ? Double(snapshot.inputLevel) :
                    snapshot.phase == .speaking ? (sin(time * 8 + Double(index) * 1.7) + 1) / 2 : 0
                Capsule().frame(width: 2, height: 4 + CGFloat(level) * CGFloat([7, 12, 9, 5][index]))
            }
        }
    }
}


/// Host phases change the indicator, never the original island geometry or
/// transition policy. Capture and playback are driven by the service snapshot.
struct IslandActivityIndicator: View {
    let snapshot: IslandActivitySnapshot
    var body: some View {
        Group {
            if snapshot.microphoneActive || snapshot.phase == .speaking {
                IslandSignal(snapshot: snapshot)
            } else if snapshot.speechFailure != nil { Image(systemName: "speaker.slash") }
            else if [.idle, .completed, .interrupted].contains(snapshot.phase) { Capsule().frame(width: 5, height: 3).opacity(0.6) }
            else { Image(systemName: symbol) }
        }
        .foregroundStyle(snapshot.phase == .failed || snapshot.speechFailure != nil ? Color(red: 1, green: 0.376, blue: 0.412) : Color.white.opacity(0.8))
        .accessibilityLabel(snapshot.title)
    }
    private var symbol: String {
        switch snapshot.phase {
        case .idle: "waveform"
        case .preparing: "ellipsis"
        case .listening: "mic"
        case .transcribing: "ellipsis"
        case .connecting: "ellipsis"
        case .working: "ellipsis"
        case .preparingSpeech: "ellipsis"
        case .speaking: "speaker.wave.2"
        case .stopping: "stop.fill"
        case .waiting: "pause.fill"
        case .awaitingApproval: "lock.shield"
        case .completed: "checkmark"
        case .interrupted: "stop.circle"
        case .failed: "exclamationmark.circle.fill"
        }
    }
}
