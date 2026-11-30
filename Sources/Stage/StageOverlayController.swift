// File: StageOverlayController.swift
// Owns the transparent, click-through `NSPanel` and `TimelineView` host for live
// screen-pinned marks, delegating stroke geometry and rendering to `StagePenRenderer`.

import AppKit
import IslandCore
import IslandUI
import SwiftUI

/// Presenting boundary for live stage marks (`ring`, `frame`, `arrow`, `point`, `clear`, `wait_for`).
/// Protocol-backed so `StageCoordinator` is unit-testable without AppKit windows.
@MainActor
protocol StageMarksPresenting: AnyObject {
    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature)
    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature, inkTone: StageInkTone)
    func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?)
    func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?, inkTone: StageInkTone)
    func updateHeldModifiers(_ flags: NSEvent.ModifierFlags)
    func finishWait(outcome: StageWaitFinishOutcome)
    func setScrollSlip(_ offset: CGSize)
    func updateBeatOpacity(beat: Int, opacity: Double)
    func clearMarks(fadeDuration: Double)
    func clearMarks(reason: StageClearReason)
    func dismissImmediately()
}

extension StageMarksPresenting {
    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature, inkTone: StageInkTone) {
        showMark(mark, displaySignature: displaySignature)
    }

    func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?) {}

    func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?, inkTone: StageInkTone) {
        setActiveWait(spec, displaySignature: displaySignature)
    }

    func updateHeldModifiers(_ flags: NSEvent.ModifierFlags) {}

    func finishWait(outcome: StageWaitFinishOutcome) {
        clearMarks(fadeDuration: outcome == .timedOut ? 0.25 : StagePacer.interruptFadeDuration)
    }

    func setScrollSlip(_ offset: CGSize) {}

    func clearMarks(reason: StageClearReason) {
        clearMarks(fadeDuration: reason.duration)
    }
}

/// One live mark tracked by `StageMarksViewModel`.
struct LiveOverlayMark: Identifiable {
    let id: Int
    var beat: Int
    var mark: StageMark
    var drawDuration: Double
    var createdAt: TimeInterval
    var beatOpacity: Double = 1.0
    var beatAge: Double = 0.0
    var inkTone: StageInkTone = .onDark
    /// Previous stroke endpoint in display points used for one-pen glide wakes.
    var travelFrom: CGPoint? = nil
    /// Previous normalized `(x, y)` used by `cursor()` to glide smoothly from its last target.
    var fromX: Double? = nil
    var fromY: Double? = nil
}

@MainActor
final class StageMarksViewModel: ObservableObject {
    @Published var displaySize: CGSize = .zero
    @Published var displayFrameAppKit: CGRect = .zero
    @Published var marks: [LiveOverlayMark] = []
    @Published var activeWait: StageActiveWait? = nil
    @Published var activeClear: StageActiveClear? = nil
    @Published var scrollSlip: CGSize = .zero
    @Published var keyPress: StageKeyPressVisual? = nil
    @Published var actionVisual: StageActionVisual? = nil
    @Published var masterOpacity: Double = 1.0
    @Published var reducedMotion = false

    var isIdle: Bool {
        marks.isEmpty && activeWait == nil && keyPress == nil && actionVisual == nil
    }
}

/// Transparent, borderless, non-activating, click-through overlay panel covering one `NSScreen`.
private final class ScreenMarksPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }
}

private struct StageOverlayView: View {
    @ObservedObject var model: StageMarksViewModel
    @AppStorage(PointerPalette.key) private var palette = PointerPalette.initial

    var body: some View {
        TimelineView(.animation(paused: model.isIdle)) { timeline in
            let pointerLocation: CGPoint? = {
                guard let wait = model.activeWait,
                      wait.event == .click,
                      wait.finishOutcome == nil,
                      model.activeClear == nil,
                      !model.reducedMotion else { return nil }
                return StagePenRenderer.localOverlayPoint(
                    forAppKitMouseLocation: NSEvent.mouseLocation,
                    displayFrameAppKit: model.displayFrameAppKit
                )
            }()
            StageMarksCanvasView(
                marks: model.marks,
                displaySize: model.displaySize,
                now: timeline.date.timeIntervalSinceReferenceDate,
                masterOpacity: model.masterOpacity,
                reducedMotion: model.reducedMotion,
                palette: palette,
                activeWait: model.activeWait,
                pointerLocation: pointerLocation,
                activeClear: model.activeClear,
                scrollSlip: model.scrollSlip,
                keyPress: model.keyPress,
                actionVisual: model.actionVisual
            )
            .transaction { $0.animation = nil }
        }
        .allowsHitTesting(false)
    }
}

/// Owns the click-through `ScreenMarksPanel` for live stage overlays.
@MainActor
final class StageOverlayController: StageMarksPresenting {
    private var panel: ScreenMarksPanel?
    private var activeDisplayID: UInt32?
    private let viewModel = StageMarksViewModel()
    private var fadeTask: Task<Void, Never>?
    private var keyPressTask: Task<Void, Never>?
    private var actionDismissTask: Task<Void, Never>?
    private let staleWatch = ScreenPointerStaleWatch()
    private var pointerDismissTask: Task<Void, Never>?
    private var lastPenPosition: CGPoint?

    var isActive: Bool { !viewModel.isIdle }

    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature) {
        showMark(mark, displaySignature: displaySignature, inkTone: .onDark)
    }

    func showMark(_ mark: ReleasedStageMark, displaySignature: DisplaySignature, inkTone: StageInkTone) {
        fadeTask?.cancel()
        fadeTask = nil
        // If a previous guided step or clear transition was exiting, reset before drawing new marks.
        if viewModel.activeWait?.finishOutcome != nil || viewModel.activeClear != nil {
            viewModel.marks.removeAll()
            viewModel.activeWait = nil
            viewModel.activeClear = nil
            viewModel.scrollSlip = .zero
            lastPenPosition = nil
        }
        viewModel.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.masterOpacity = 1.0
        viewModel.scrollSlip = .zero
        let displaySize = displaySignature.displayBoundsCG.size
        ensurePanel(displayID: displaySignature.displayID,
                    frameAppKit: displaySignature.displayFrameAppKit,
                    displaySize: displaySize)
        let now = Date().timeIntervalSinceReferenceDate
        let endpoints = StagePenRenderer.strokeEndpoints(for: mark.mark, in: displaySize)

        if case .cursor = mark.mark,
           let existingIdx = viewModel.marks.firstIndex(where: { if case .cursor = $0.mark { return true }; return false }),
           case .cursor(let prevNX, let prevNY, _) = viewModel.marks[existingIdx].mark {
            let prev = viewModel.marks[existingIdx]
            let elapsed = max(0, now - prev.createdAt)
            let raw = prev.drawDuration > 0 ? min(1, elapsed / prev.drawDuration) : 1
            let eased = viewModel.reducedMotion ? 1.0 : StagePenRenderer.easeOutCubic(raw)
            let curX = prev.fromX.map { $0 + (prevNX - $0) * eased } ?? prevNX
            let curY = prev.fromY.map { $0 + (prevNY - $0) * eased } ?? prevNY
            viewModel.marks[existingIdx].beat = mark.beat
            viewModel.marks[existingIdx].mark = mark.mark
            viewModel.marks[existingIdx].drawDuration = mark.drawDuration
            viewModel.marks[existingIdx].createdAt = now
            viewModel.marks[existingIdx].beatOpacity = 1.0
            viewModel.marks[existingIdx].beatAge = 0.0
            viewModel.marks[existingIdx].inkTone = inkTone
            viewModel.marks[existingIdx].fromX = curX
            viewModel.marks[existingIdx].fromY = curY
            if let end = endpoints?.end { lastPenPosition = end }
            return
        }

        let travelFrom = viewModel.marks.isEmpty ? nil : lastPenPosition
        viewModel.marks.append(LiveOverlayMark(
            id: mark.id,
            beat: mark.beat,
            mark: mark.mark,
            drawDuration: mark.drawDuration,
            createdAt: now,
            inkTone: inkTone,
            travelFrom: travelFrom
        ))
        if let end = endpoints?.end { lastPenPosition = end }
    }

    func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?) {
        setActiveWait(spec, displaySignature: displaySignature, inkTone: .onDark)
    }

    func setActiveWait(_ spec: StageWaitSpec?, displaySignature: DisplaySignature?, inkTone: StageInkTone) {
        guard let spec else {
            if viewModel.activeWait?.finishOutcome == nil {
                viewModel.activeWait = nil
            }
            return
        }
        fadeTask?.cancel()
        fadeTask = nil
        viewModel.activeClear = nil
        viewModel.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.masterOpacity = 1.0
        if let displaySignature {
            ensurePanel(displayID: displaySignature.displayID,
                        frameAppKit: displaySignature.displayFrameAppKit,
                        displaySize: displaySignature.displayBoundsCG.size)
        }
        viewModel.activeWait = StageActiveWait(
            id: spec.id,
            event: spec.event,
            region: spec.region,
            armedAt: Date().timeIntervalSinceReferenceDate,
            keys: spec.keys,
            label: spec.label,
            heldModifiersRaw: 0,
            inkTone: inkTone
        )
    }

    func updateHeldModifiers(_ flags: NSEvent.ModifierFlags) {
        guard var wait = viewModel.activeWait, wait.finishOutcome == nil else { return }
        let raw = flags.intersection([.command, .option, .control, .shift]).rawValue
        guard wait.heldModifiersRaw != raw else { return }
        wait.heldModifiersRaw = raw
        viewModel.activeWait = wait
    }

    func setScrollSlip(_ offset: CGSize) {
        guard !viewModel.marks.isEmpty || viewModel.activeWait != nil else { return }
        viewModel.scrollSlip = offset
    }

    func finishWait(outcome: StageWaitFinishOutcome) {
        fadeTask?.cancel()
        guard !viewModel.marks.isEmpty || viewModel.activeWait != nil else {
            viewModel.activeWait = nil
            orderOutIfIdle()
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        if var wait = viewModel.activeWait {
            wait.finishOutcome = outcome
            wait.finishedAt = now
            viewModel.activeWait = wait
        } else {
            viewModel.activeWait = StageActiveWait(
                id: "",
                event: .click,
                region: nil,
                armedAt: now,
                finishOutcome: outcome,
                finishedAt: now
            )
        }
        let duration = viewModel.reducedMotion ? 0.16 : outcome.animationDuration
        fadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((duration * 1000).rounded()) + 30))
            guard let self, !Task.isCancelled else { return }
            self.viewModel.marks.removeAll()
            self.viewModel.activeWait = nil
            self.viewModel.activeClear = nil
            self.viewModel.scrollSlip = .zero
            self.viewModel.masterOpacity = 1.0
            self.lastPenPosition = nil
            self.orderOutIfIdle()
        }
    }

    func updateBeatOpacity(beat: Int, opacity: Double) {
        if opacity <= 0.005 {
            viewModel.marks.removeAll { $0.beat == beat }
            if viewModel.marks.isEmpty && viewModel.activeWait == nil {
                lastPenPosition = nil
                orderOutIfIdle()
            }
            return
        }
        let age = StageQuietStyle.beatAge(fromBeatOpacity: opacity)
        for idx in viewModel.marks.indices where viewModel.marks[idx].beat == beat {
            viewModel.marks[idx].beatOpacity = opacity
            viewModel.marks[idx].beatAge = age
        }
    }

    func clearMarks(fadeDuration: Double) {
        clearMarks(reason: .fade(fadeDuration))
    }

    func clearMarks(reason: StageClearReason) {
        fadeTask?.cancel()
        guard !viewModel.marks.isEmpty || viewModel.activeWait != nil else {
            lastPenPosition = nil
            viewModel.activeWait = nil
            viewModel.activeClear = nil
            viewModel.scrollSlip = .zero
            orderOutIfIdle()
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        viewModel.activeClear = StageActiveClear(reason: reason, startedAt: now)
        let duration = viewModel.reducedMotion ? min(0.16, reason.duration) : reason.duration
        fadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((duration * 1000).rounded()) + 30))
            guard let self, !Task.isCancelled else { return }
            self.viewModel.marks.removeAll()
            self.viewModel.activeWait = nil
            self.viewModel.activeClear = nil
            self.viewModel.scrollSlip = .zero
            self.viewModel.masterOpacity = 1.0
            self.lastPenPosition = nil
            self.orderOutIfIdle()
        }
    }

    func dismissImmediately() {
        fadeTask?.cancel()
        fadeTask = nil
        viewModel.marks.removeAll()
        viewModel.activeWait = nil
        viewModel.activeClear = nil
        viewModel.scrollSlip = .zero
        viewModel.masterOpacity = 1.0
        lastPenPosition = nil
        orderOutIfIdle()
    }

    private func orderOutIfIdle() {
        if viewModel.isIdle {
            panel?.orderOut(nil)
        }
    }

    private func ensurePanel(displayID: UInt32, frameAppKit: CGRect, displaySize: CGSize) {
        viewModel.displaySize = displaySize
        viewModel.displayFrameAppKit = frameAppKit
        if let existing = panel, activeDisplayID == displayID {
            if existing.frame != frameAppKit { existing.setFrame(frameAppKit, display: false) }
            existing.orderFrontRegardless()
            return
        }
        panel?.orderOut(nil)
        let newPanel = ScreenMarksPanel(frame: frameAppKit)
        newPanel.contentView = NSHostingView(rootView: StageOverlayView(model: viewModel))
        newPanel.orderFrontRegardless()
        panel = newPanel
        activeDisplayID = displayID
    }

    private func fallbackDisplaySignature() -> (displayID: UInt32, frameAppKit: CGRect, size: CGSize)? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let id = number.uint32Value
        return (id, screen.frame, CGDisplayBounds(id).size)
    }
}

enum ScreenPointerActionMode: Equatable, Sendable {
    case clickTap
}

/// Presenting protocol so quick-action handlers
/// share `StageOverlayController` while remaining unit-testable without AppKit windows.
@MainActor
protocol ScreenPointerPresenting: AnyObject {
    func show(point: DisplayCoordinateMapper.MappedPoint,
              label: String?,
              signature: DisplaySignature)
    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool
    func showKeyPress(combo: ParsedKeyCombo, label: String?, signature: DisplaySignature?)
    func showTypedText(text: String, submit: Bool, at point: DisplayCoordinateMapper.MappedPoint?, signature: DisplaySignature)
    func dismiss(reason: ScreenPointerStaleWatch.Reason)
}

extension ScreenPointerPresenting {
    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool {
        true
    }

    func showKeyPress(combo: ParsedKeyCombo, label: String?, signature: DisplaySignature?) {}

    func showTypedText(text: String, submit: Bool, at point: DisplayCoordinateMapper.MappedPoint?, signature: DisplaySignature) {}
}

extension StageOverlayController: ScreenPointerPresenting {
    private static let pointerMarkID = -1

    func show(point: DisplayCoordinateMapper.MappedPoint,
              label: String?,
              signature: DisplaySignature) {
        let size = signature.displayBoundsCG.size
        guard size.width > 1, size.height > 1 else { return }
        let nx = Double(point.localPoint.x / size.width) * 1000.0
        let ny = Double(point.localPoint.y / size.height) * 1000.0
        let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mark = ReleasedStageMark(
            id: Self.pointerMarkID,
            beat: -1,
            mark: .cursor(x: nx, y: ny, label: cleanLabel?.isEmpty == true ? nil : cleanLabel.map { String($0.prefix(48)) }),
            drawDuration: 0.28
        )
        showMark(mark, displaySignature: signature)
        staleWatch.start(timeout: ScreenPointerStaleWatch.defaultTimeout) { [weak self] reason in
            self?.dismiss(reason: reason)
        }
    }

    func performActionFlight(to point: DisplayCoordinateMapper.MappedPoint,
                             label: String?,
                             signature: DisplaySignature,
                             mode: ScreenPointerActionMode) async -> Bool {
        staleWatch.stop()
        actionDismissTask?.cancel()
        actionDismissTask = nil
        viewModel.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.masterOpacity = 1.0
        let displaySize = signature.displayBoundsCG.size
        ensurePanel(displayID: signature.displayID,
                    frameAppKit: signature.displayFrameAppKit,
                    displaySize: displaySize)

        let now = Date().timeIntervalSinceReferenceDate
        let startPoint = lastPenPosition ?? CGPoint(x: displaySize.width * 0.5, y: 42)
        let flightDuration: TimeInterval = viewModel.reducedMotion ? 0.05 : 0.42
        viewModel.actionVisual = StageActionVisual(
            from: startPoint,
            to: point.localPoint,
            label: label,
            startedAt: now,
            flightDuration: flightDuration,
            tone: .onDark,
            phase: .flying
        )

        if viewModel.reducedMotion {
            let arrivedAt = Date().timeIntervalSinceReferenceDate
            viewModel.actionVisual?.phase = .clicked(at: arrivedAt)
            lastPenPosition = point.localPoint
            scheduleActionAutoDismiss(after: 0.55)
            return true
        }

        let startMouse = NSEvent.mouseLocation
        var userInterrupted = false
        let keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { _ in
            userInterrupted = true
        }
        defer {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        }
        let startClock = ContinuousClock.now
        while !Task.isCancelled {
            let currentMouse = NSEvent.mouseLocation
            if userInterrupted || hypot(currentMouse.x - startMouse.x, currentMouse.y - startMouse.y) > 10.0 {
                let stopTime = Date().timeIntervalSinceReferenceDate
                if let visual = viewModel.actionVisual {
                    let pos = StagePenRenderer.actionPointerState(for: visual, now: stopTime, reducedMotion: false).point
                    viewModel.actionVisual?.phase = .cancelled(at: stopTime, stoppedPoint: pos)
                    scheduleActionAutoDismiss(after: 0.48)
                }
                return false
            }
            let d = startClock.duration(to: .now).components
            let elapsed = Double(d.seconds) + Double(d.attoseconds) / 1e18
            if elapsed >= flightDuration { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled, !userInterrupted else {
            let stopTime = Date().timeIntervalSinceReferenceDate
            if let visual = viewModel.actionVisual {
                let pos = StagePenRenderer.actionPointerState(for: visual, now: stopTime, reducedMotion: false).point
                viewModel.actionVisual?.phase = .cancelled(at: stopTime, stoppedPoint: pos)
                scheduleActionAutoDismiss(after: 0.48)
            }
            return false
        }

        let arrivedAt = Date().timeIntervalSinceReferenceDate
        viewModel.actionVisual?.phase = .clicked(at: arrivedAt)
        lastPenPosition = point.localPoint
        scheduleActionAutoDismiss(after: 0.58)
        return true
    }

    func showKeyPress(combo: ParsedKeyCombo, label: String?, signature: DisplaySignature?) {
        keyPressTask?.cancel()
        viewModel.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.masterOpacity = 1.0
        if let signature {
            ensurePanel(displayID: signature.displayID,
                        frameAppKit: signature.displayFrameAppKit,
                        displaySize: signature.displayBoundsCG.size)
        } else if let fallback = fallbackDisplaySignature() {
            ensurePanel(displayID: fallback.displayID,
                        frameAppKit: fallback.frameAppKit,
                        displaySize: fallback.size)
        } else {
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        viewModel.keyPress = StageKeyPressVisual(
            glyphs: combo.keycapGlyphs,
            label: label,
            startedAt: now,
            tone: .onDark
        )
        let duration = viewModel.reducedMotion ? 0.55 : StageKeyPressVisual.totalDuration
        keyPressTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((duration * 1000).rounded()) + 30))
            guard let self, !Task.isCancelled else { return }
            self.viewModel.keyPress = nil
            self.orderOutIfIdle()
        }
    }

    func showTypedText(text: String, submit: Bool, at point: DisplayCoordinateMapper.MappedPoint?, signature: DisplaySignature) {
        actionDismissTask?.cancel()
        viewModel.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        viewModel.masterOpacity = 1.0
        let displaySize = signature.displayBoundsCG.size
        ensurePanel(displayID: signature.displayID,
                    frameAppKit: signature.displayFrameAppKit,
                    displaySize: displaySize)
        let now = Date().timeIntervalSinceReferenceDate
        let anchor = point?.localPoint ?? CGPoint(x: displaySize.width * 0.5 - 80, y: displaySize.height * 0.5)
        let from = viewModel.actionVisual?.from ?? CGPoint(x: displaySize.width * 0.5, y: 42)
        viewModel.actionVisual = StageActionVisual(
            from: from,
            to: anchor,
            label: nil,
            startedAt: now,
            flightDuration: 0,
            tone: .onDark,
            phase: .typing(text: text, submit: submit, startedAt: now)
        )
        let typeDur = min(0.85, max(0.32, Double(text.count) * 0.032))
        let total = typeDur + (submit ? 1.25 : 0.95)
        scheduleActionAutoDismiss(after: viewModel.reducedMotion ? 0.55 : total)
    }

    func dismiss(reason: ScreenPointerStaleWatch.Reason) {
        staleWatch.stop()
        pointerDismissTask?.cancel()
        pointerDismissTask = nil
        actionDismissTask?.cancel()
        actionDismissTask = nil
        viewModel.marks.removeAll { $0.id == Self.pointerMarkID }
        viewModel.actionVisual = nil
        if viewModel.isIdle {
            lastPenPosition = nil
            panel?.orderOut(nil)
        }
    }

    private func scheduleActionAutoDismiss(after seconds: TimeInterval) {
        actionDismissTask?.cancel()
        actionDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((seconds * 1000).rounded()) + 30))
            guard let self, !Task.isCancelled else { return }
            self.viewModel.actionVisual = nil
            self.orderOutIfIdle()
        }
    }
}
