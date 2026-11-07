import AppKit
import ApplicationServices

/// Historical URL observation, not authority to control a Chrome tab or window.
/// Never put these values in diagnostics, traces, or untrusted UI metadata.
struct BrowserInvocationSnapshot: Equatable, Sendable {
    let invocationID: UUID
    let capturedAt: Date
    let bundleID: String
    let processID: Int32
    let processLaunchedAt: Date
    let windowTitle: String?
    let windowIdentifier: String?
    let url: String
}

struct BrowserForegroundProcess: Equatable, Sendable {
    let bundleID: String
    let processID: Int32
    let launchedAt: Date

    var isChrome: Bool {
        ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary"].contains(bundleID)
    }
}

/// Read-only, synchronous OS seam, injectable for deterministic tests.
/// No AppleScript, activation, permission prompting, or full AX tree traversal.
@MainActor
protocol BrowserInvocationAXAccess {
    var isTrusted: Bool { get }
    func foreground() -> BrowserForegroundProcess?
    func application(_ processID: Int32) -> AXUIElement
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef?
}

@MainActor
struct NativeBrowserInvocationAXAccess: BrowserInvocationAXAccess {
    var isTrusted: Bool { AXIsProcessTrusted() }

    func foreground() -> BrowserForegroundProcess? {
        // Deliberately do not use SceneTargetTracker.lastExternal: when Companion
        // is frontmost, we cannot prove Chrome was frontmost at this shortcut.
        guard let app = NSWorkspace.shared.frontmostApplication,
              !app.isTerminated, let bundleID = app.bundleIdentifier,
              let launchedAt = app.launchDate else { return nil }
        return .init(bundleID: bundleID, processID: app.processIdentifier, launchedAt: launchedAt)
    }

    func application(_ processID: Int32) -> AXUIElement { AXUIElementCreateApplication(processID) }

    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        // Four to five bounded AX messages; this does not opt Chrome into an
        // accessibility mode or request TCC privileges. Per-message timeout
        // is best-effort at the macOS AX boundary, not a hard wall-clock SLA.
        AXUIElementSetMessagingTimeout(element, 0.08)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

/// Captures the focused Chrome *window's* selected document, never the first
/// Chrome tab, first window, previous foreground app, or a title-based guess.
@MainActor
struct BrowserInvocationCaptureReader {
    var access: any BrowserInvocationAXAccess = NativeBrowserInvocationAXAccess()

    func read(invocationID: UUID, at: Date = Date()) -> BrowserInvocationSnapshot? {
        guard let process = access.foreground(), process.isChrome, access.isTrusted else { return nil }
        let app = access.application(process.processID)
        guard let window = element(access.attribute(app, kAXFocusedWindowAttribute)) else { return nil }
        // Chromium exposes the active tab URL as AXDocument on its focused
        // window. Fail closed where Chrome does not expose that attribute;
        // AXTitle, another window, and browser history are not URL fallbacks.
        guard let firstURL = url(access.attribute(window, kAXDocumentAttribute) as? String) else { return nil }
        let title = (access.attribute(window, kAXTitleAttribute) as? String).map { String($0.prefix(500)) }
        let identifier = (access.attribute(window, kAXIdentifierAttribute) as? String).map { String($0.prefix(256)) }

        // Both the focused window and its selected document must remain the
        // same throughout the read. This rejects tab switches and stale PIDs;
        // identical window titles do not imply identical windows.
        guard let finalWindow = element(access.attribute(app, kAXFocusedWindowAttribute)),
              CFEqual(window, finalWindow),
              let finalURL = url(access.attribute(window, kAXDocumentAttribute) as? String),
              firstURL == finalURL, access.foreground() == process else { return nil }
        return .init(invocationID: invocationID, capturedAt: at,
                     bundleID: process.bundleID, processID: process.processID,
                     processLaunchedAt: process.launchedAt, windowTitle: title,
                     windowIdentifier: identifier, url: firstURL)
    }

    private func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func url(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.utf8.count <= 8192,
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              ["https", "http", "chrome", "chrome-extension", "about", "file"].contains(scheme) else { return nil }
        if scheme == "http" || scheme == "https" { guard components.host != nil else { return nil } }
        return raw
    }
}

/// Main-actor owner of bounded, invocation-scoped snapshots. Explicitly bind
/// successful accepted submissions to their authoritative Codex turn IDs.
/// Steering can add an invocation to an existing turn without losing the
/// original observation. Stop and turn retirement revoke their snapshots.
@MainActor
final class BrowserInvocationCapture {
    private struct State {
        let invocationID: UUID
        let snapshot: BrowserInvocationSnapshot?
        var turnID: UUID?
    }
    private var states: [UUID: State] = [:]
    private var pendingInvocationID: UUID?
    var reader = BrowserInvocationCaptureReader()

    func capture(invocationID: UUID) {
        // An unsubmitted recording cannot outlive the next recording. Accepted
        // snapshots stay with their turn even during a new steering shortcut.
        if let pendingInvocationID { states.removeValue(forKey: pendingInvocationID) }
        pendingInvocationID = invocationID
        states[invocationID] = .init(invocationID: invocationID, snapshot: reader.read(invocationID: invocationID))
        // Failsafe if a coordinator stops publishing terminal turn updates.
        // Never retain unbounded private URLs in a long-lived app process.
        if states.count > 8,
           let oldest = states.values.min(by: {
               ($0.snapshot?.capturedAt ?? .distantPast) < ($1.snapshot?.capturedAt ?? .distantPast)
           })?.invocationID {
            states.removeValue(forKey: oldest)
        }
    }

    /// An immutable observation, available only during the pending voice
    /// handoff. The accepted submission must bind it to one trusted run.
    func pending(invocationID: UUID) -> BrowserInvocationSnapshot? {
        guard pendingInvocationID == invocationID, states[invocationID]?.turnID == nil else { return nil }
        return states[invocationID]?.snapshot
    }

    func accept(invocationID: UUID, turnID: UUID) {
        guard pendingInvocationID == invocationID, var state = states[invocationID],
              state.snapshot != nil, state.turnID == nil else { return }
        state.turnID = turnID; states[invocationID] = state
        pendingInvocationID = nil
    }

    /// Internal trusted-turn API; neither an invocation nor a conversation
    /// alone permits reading the captured URL. Never serialize by default.
    func snapshot(invocationID: UUID, forTurn turnID: UUID) -> BrowserInvocationSnapshot? {
        guard let state = states[invocationID], state.turnID == turnID else { return nil }
        return state.snapshot
    }

    func discardIfUnsubmitted(invocationID: UUID) {
        if states[invocationID]?.turnID == nil { states.removeValue(forKey: invocationID) }
        if pendingInvocationID == invocationID { pendingInvocationID = nil }
    }

    func retire(turnID: UUID) {
        states = states.filter { $0.value.turnID != turnID }
    }

    func discard() { states.removeAll(); pendingInvocationID = nil }
}
