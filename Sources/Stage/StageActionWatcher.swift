// File: StageActionWatcher.swift
// Native macOS event observer for guided `wait_for(...)` steps (`click`, `app_switch`, `key`, `submit`).
// Disarms cleanly on match, `Esc`, timeout, or turn interruption, and emits a unified `HostEventEnvelope`.

import AppKit
import Carbon.HIToolbox
import Foundation

enum StageWaitEventKind: String, Equatable, Sendable {
    case click
    case appSwitch = "app_switch"
    case key
    case submit
}

/// Parsed specification for a single guided `wait_for(...)` step.
struct StageWaitSpec: Equatable, Sendable {
    var event: StageWaitEventKind
    var id: String
    /// Normalized `0...1000` top-left target box for `click`.
    var region: CGRect?
    /// Optional target bundle ID or app name for `app_switch`.
    var app: String?
    /// Shortcut string (parsed via `KeyComboParser`) for `key`.
    var keys: String?
    var timeout: Double
    var label: String?

    var pillStatusText: String {
        if let label, !label.isEmpty {
            return "Waiting: \(label) · Esc to cancel"
        }
        switch event {
        case .click: return "Waiting for click · Esc to cancel"
        case .appSwitch: return "Waiting for app switch · Esc to cancel"
        case .key: return keys.map { "Waiting for \($0) · Esc to cancel" } ?? "Waiting for shortcut · Esc to cancel"
        case .submit: return "Waiting for submit · Esc to cancel"
        }
    }
}

enum StageWaitOutcome: Equatable, Sendable {
    case matched(HostEventEnvelope)
    case timedOut
    case cancelled
}

/// Protocol boundary so `StageCoordinator` can unit-test `wait_for(...)` deterministically without OS monitors.
@MainActor
protocol StageActionWatching: AnyObject {
    func start(spec: StageWaitSpec,
               displaySignature: DisplaySignature,
               speakResponse: Bool,
               onOutcome: @escaping @MainActor (StageWaitOutcome) -> Void)
    func start(spec: StageWaitSpec,
               displaySignature: DisplaySignature,
               speakResponse: Bool,
               onModifiersChanged: (@MainActor (NSEvent.ModifierFlags) -> Void)?,
               onOutcome: @escaping @MainActor (StageWaitOutcome) -> Void)
    func cancel()
}

extension StageActionWatching {
    func start(spec: StageWaitSpec,
               displaySignature: DisplaySignature,
               speakResponse: Bool,
               onModifiersChanged: (@MainActor (NSEvent.ModifierFlags) -> Void)?,
               onOutcome: @escaping @MainActor (StageWaitOutcome) -> Void) {
        start(spec: spec, displaySignature: displaySignature, speakResponse: speakResponse, onOutcome: onOutcome)
    }
}

/// Watches macOS global input and workspace events for a single guided `wait_for(...)` step.
@MainActor
final class StageActionWatcher: StageActionWatching {
    static let clickTolerancePoints: CGFloat = 24.0

    private var eventMonitors: [Any] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var timeoutTask: Task<Void, Never>?
    private var submitCheckTask: Task<Void, Never>?
    private var finished = false
    private var onOutcome: ((StageWaitOutcome) -> Void)?
    private var onModifiersChanged: ((NSEvent.ModifierFlags) -> Void)?

    func start(spec: StageWaitSpec,
               displaySignature: DisplaySignature,
               speakResponse: Bool,
               onOutcome: @escaping @MainActor (StageWaitOutcome) -> Void) {
        start(spec: spec, displaySignature: displaySignature, speakResponse: speakResponse, onModifiersChanged: nil, onOutcome: onOutcome)
    }

    func start(spec: StageWaitSpec,
               displaySignature: DisplaySignature,
               speakResponse: Bool,
               onModifiersChanged: (@MainActor (NSEvent.ModifierFlags) -> Void)?,
               onOutcome: @escaping @MainActor (StageWaitOutcome) -> Void) {
        cancel()
        self.onOutcome = onOutcome
        self.onModifiersChanged = onModifiersChanged
        self.finished = false

        // Always allow Escape to cancel an armed guided step immediately.
        let keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            Task { @MainActor [weak self] in
                guard let self, !self.finished else { return }
                if keyCode == UInt16(kVK_Escape), flags.isEmpty {
                    self.complete(.cancelled)
                    return
                }
                if spec.event == .key,
                   let rawKeys = spec.keys,
                   let expected = KeyComboParser.parse(rawKeys),
                   Self.matchesKey(keyCode: keyCode, modifierFlags: flags, expected: expected) {
                    let appID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                    let summary = spec.label ?? "Pressed \(expected.displayLabel)"
                    let envelope = HostEventEnvelope(
                        kind: .stepWatch,
                        id: spec.id,
                        source: "stage",
                        summary: summary,
                        speakResponse: speakResponse,
                        payload: [
                            "event": .string(spec.event.rawValue),
                            "status": .string("matched"),
                            "keys": .string(rawKeys),
                            "app": .string(appID),
                            "summary": .string(summary),
                        ]
                    )
                    self.complete(.matched(envelope))
                } else if spec.event == .submit,
                          (keyCode == UInt16(kVK_Return) || keyCode == UInt16(kVK_ANSI_KeypadEnter)),
                          flags.isEmpty {
                    self.handleSubmitKey(spec: spec, speakResponse: speakResponse)
                }
            }
        }
        if let keyMonitor { eventMonitors.append(keyMonitor) }

        switch spec.event {
        case .click:
            let clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                let mouseLocation = NSEvent.mouseLocation
                Task { @MainActor [weak self] in
                    guard let self, !self.finished else { return }
                    guard let normalized = Self.normalizedPoint(
                        forAppKitMouseLocation: mouseLocation,
                        in: displaySignature.displayFrameAppKit
                    ) else { return }
                    if let region = spec.region {
                        guard Self.isClickInRegion(
                            point: normalized,
                            region: region,
                            displaySize: displaySignature.displayBoundsCG.size,
                            tolerancePoints: Self.clickTolerancePoints
                        ) else {
                            // Ignore stray clicks outside the step's target region.
                            return
                        }
                    }
                    let appID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                    let summary = spec.label.map { "\($0) clicked" } ?? "Step \(spec.id) clicked"
                    let envelope = HostEventEnvelope(
                        kind: .stepWatch,
                        id: spec.id,
                        source: "stage",
                        summary: summary,
                        speakResponse: speakResponse,
                        payload: [
                            "event": .string("click"),
                            "status": .string("matched"),
                            "at": .array([.integer(Int(normalized.x.rounded())), .integer(Int(normalized.y.rounded()))]),
                            "app": .string(appID),
                            "summary": .string(summary),
                        ]
                    )
                    self.complete(.matched(envelope))
                }
            }
            if let clickMonitor { eventMonitors.append(clickMonitor) }

        case .appSwitch:
            let selfPID = ProcessInfo.processInfo.processIdentifier
            let wsCenter = NSWorkspace.shared.notificationCenter
            let obs = wsCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let app, app.processIdentifier != selfPID else { return }
                let bundleID = app.bundleIdentifier ?? ""
                let appName = app.localizedName ?? bundleID
                MainActor.assumeIsolated {
                    guard let self, !self.finished else { return }
                    if let expected = spec.app?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty {
                        let matchesBundle = bundleID.localizedCaseInsensitiveContains(expected)
                        let matchesName = appName.localizedCaseInsensitiveContains(expected)
                        guard matchesBundle || matchesName else { return }
                    }
                    let summary = spec.label ?? "Switched to \(appName)"
                    let envelope = HostEventEnvelope(
                        kind: .stepWatch,
                        id: spec.id,
                        source: "stage",
                        summary: summary,
                        speakResponse: speakResponse,
                        payload: [
                            "event": .string("app_switch"),
                            "status": .string("matched"),
                            "app": .string(bundleID),
                            "appName": .string(appName),
                            "summary": .string(summary),
                        ]
                    )
                    self.complete(.matched(envelope))
                }
            }
            workspaceObservers.append(obs)

        case .key:
            let flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                Task { @MainActor [weak self] in
                    guard let self, !self.finished else { return }
                    self.onModifiersChanged?(flags)
                }
            }
            if let flagsMonitor { eventMonitors.append(flagsMonitor) }

        case .submit:
            break
        }

        let clampedTimeout = min(60.0, max(5.0, spec.timeout))
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((clampedTimeout * 1000).rounded())))
            guard let self, !Task.isCancelled, !self.finished else { return }
            self.complete(.timedOut)
        }
    }

    func cancel() {
        timeoutTask?.cancel()
        timeoutTask = nil
        submitCheckTask?.cancel()
        submitCheckTask = nil
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors.removeAll()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()
        onOutcome = nil
        onModifiersChanged = nil
        finished = true
    }

    private func handleSubmitKey(spec: StageWaitSpec, speakResponse: Bool) {
        submitCheckTask?.cancel()
        submitCheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard let self, !Task.isCancelled, !self.finished else { return }
            let appID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            let summary = spec.label ?? "Submitted input"
            let envelope = HostEventEnvelope(
                kind: .stepWatch,
                id: spec.id,
                source: "stage",
                summary: summary,
                speakResponse: speakResponse,
                payload: [
                    "event": .string("submit"),
                    "status": .string("matched"),
                    "app": .string(appID),
                    "summary": .string(summary),
                ]
            )
            self.complete(.matched(envelope))
        }
    }

    private func complete(_ outcome: StageWaitOutcome) {
        guard !finished else { return }
        finished = true
        let handler = onOutcome
        cancel()
        handler?(outcome)
    }

    // MARK: - Pure coordinate & key matching helpers (unit-tested)

    /// Converts a global AppKit mouse point (bottom-left origin) into normalized `0...1000`
    /// top-left coordinates within the captured display's AppKit frame.
    static func normalizedPoint(forAppKitMouseLocation point: CGPoint, in displayFrameAppKit: CGRect) -> CGPoint? {
        guard displayFrameAppKit.width > 1, displayFrameAppKit.height > 1,
              displayFrameAppKit.contains(point) else { return nil }
        let localX = point.x - displayFrameAppKit.minX
        let localY = displayFrameAppKit.maxY - point.y
        return CGPoint(
            x: (localX / displayFrameAppKit.width) * 1000.0,
            y: (localY / displayFrameAppKit.height) * 1000.0
        )
    }

    /// Checks whether a normalized `0...1000` click lands inside `region` expanded by `tolerancePoints`.
    static func isClickInRegion(point: CGPoint, region: CGRect, displaySize: CGSize,
                                tolerancePoints: CGFloat = StageActionWatcher.clickTolerancePoints) -> Bool {
        guard displaySize.width > 1, displaySize.height > 1 else { return false }
        let tolX = (tolerancePoints / displaySize.width) * 1000.0
        let tolY = (tolerancePoints / displaySize.height) * 1000.0
        let expanded = region.insetBy(dx: -tolX, dy: -tolY)
        return expanded.contains(point)
    }

    static func matchesKey(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, expected: ParsedKeyCombo) -> Bool {
        guard CGKeyCode(keyCode) == expected.keyCode else { return false }
        let wantCmd = expected.flags.contains(.maskCommand)
        let wantOpt = expected.flags.contains(.maskAlternate)
        let wantCtrl = expected.flags.contains(.maskControl)
        let wantShift = expected.flags.contains(.maskShift)
        return modifierFlags.contains(.command) == wantCmd &&
               modifierFlags.contains(.option) == wantOpt &&
               modifierFlags.contains(.control) == wantCtrl &&
               modifierFlags.contains(.shift) == wantShift
    }
}
