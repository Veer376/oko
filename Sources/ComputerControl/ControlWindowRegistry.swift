import AppKit
import ApplicationServices
import Darwin

/// Semantic identity belongs to a retained AX window, not a compositor surface.
/// Owned exclusively by the control service's serial execution lane.
struct ControlWindowTarget {
    let reference: UUID
    let processID: pid_t
    let processLaunchedAt: Date
    let bundleID: String
    let application: String
    let title: String
    let bounds: CGRect
    let captureTarget: SceneTarget?
    var windowID: CGWindowID? { captureTarget?.windowID }
    var captureGeometryAligned: Bool { captureTarget?.bounds == bounds }
    func requireCaptureTarget() throws -> SceneTarget {
        guard let captureTarget else {
            throw ControlFailure("capture_mapping_unavailable", "No exact native window-ID mapping. AX remains available; the experimental identity bridge is disabled, unavailable or unresolved.")
        }
        guard captureGeometryAligned else {
            throw ControlFailure("transformed_window_surface", "The exact window ID currently has transformed Quartz geometry (for example a Stage Manager thumbnail). No full-window screenshot or coordinate mapping is claimed; AX remains available.")
        }
        return captureTarget
    }
}

final class ControlWindowRegistry {
    struct Entry {
        let runID: UUID
        let target: ControlWindowTarget
        let element: AXUIElement
    }
    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private var runID: UUID?

    func reset(for run: UUID) {
        guard runID != run else { return }
        entries.removeAll(); order.removeAll(); runID = run
    }

    func discover(pid: pid_t?, lease: ControlLease) throws -> (windows: [Entry], incomplete: Bool) {
        guard AXIsProcessTrusted() else { throw ControlFailure("accessibility_denied", "Allow Accessibility for Companion to discover native application windows.") }
        reset(for: lease.runID)
        let apps = NativeComputerControl.main {
            NSWorkspace.shared.runningApplications.filter { app in
                if let pid { return app.processIdentifier == pid }
                return app.activationPolicy == .regular
            }.compactMap { app -> (pid_t, Date, String, String)? in
                guard !app.isTerminated, let launched = app.launchDate, let bundle = app.bundleIdentifier else { return nil }
                return (app.processIdentifier, launched, bundle, app.localizedName ?? bundle)
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var result: [Entry] = [], incomplete = false
        for (pid, launched, bundle, name) in apps {
            try lease.check()
            guard ProcessInfo.processInfo.systemUptime < deadline else { incomplete = true; break }
            let windows: [AXUIElement]
            do { windows = try Self.nativeWindows(pid: pid) }
            catch { incomplete = true; continue }
            for element in windows {
                try lease.check()
                guard result.count < 256, ProcessInfo.processInfo.systemUptime < deadline else { incomplete = true; break }
                guard NativeComputerControl.text(element, kAXRoleAttribute) == kAXWindowRole,
                      let bounds = NativeComputerControl.frame(element), bounds.width > 0, bounds.height > 0 else { incomplete = true; continue }
                let reference = entries.values.first {
                    $0.runID == lease.runID && $0.target.processID == pid && $0.target.processLaunchedAt == launched && CFEqual($0.element, element)
                }?.target.reference ?? UUID()
                let capture = lease.policy.experimentalWindowIdentity ? ExperimentalWindowIdentity.captureTarget(
                    element: element, pid: pid, launched: launched, bundle: bundle, name: name) : nil
                let target = ControlWindowTarget(reference: reference, processID: pid, processLaunchedAt: launched,
                    bundleID: bundle, application: name, title: NativeComputerControl.text(element, kAXTitleAttribute), bounds: bounds, captureTarget: capture)
                let entry = Entry(runID: lease.runID, target: target, element: element)
                if entries[reference] == nil { order.append(reference) }
                entries[reference] = entry; result.append(entry)
            }
        }
        while order.count > 256 { entries.removeValue(forKey: order.removeFirst()) }
        try lease.check()
        return (result, incomplete)
    }

    func resolve(_ args: ControlValue, lease: ControlLease) throws -> Entry {
        reset(for: lease.runID)
        let entry: Entry?
        if let ref = args["windowRef"].text.flatMap(UUID.init(uuidString:)) { entry = entries[ref] }
        else if let pid = args["pid"].int, let id = args["windowID"].int {
            // Compatibility accepts only a unique, already-discovered exact mapping.
            let matches = entries.values.filter { Int($0.target.processID) == pid && $0.target.windowID.map(Int.init) == id }
            entry = matches.count == 1 ? matches.first : nil
        } else { entry = nil }
        guard let entry, entry.runID == lease.runID,
              args["pid"].int.map({ $0 == Int(entry.target.processID) }) ?? true,
              args["windowID"].int.map({ entry.target.windowID.map(Int.init) == $0 }) ?? true else {
            throw ControlFailure("target_required", "Select a windowRef from this run's windows discovery; pid/windowID requires a proven mapping.")
        }
        try Self.validate(entry.target, element: entry.element)
        return entry
    }

    static func nativeWindows(pid: pid_t) throws -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw)
        guard status == .success, let windows = raw as? [AXUIElement] else {
            throw ControlFailure("ax_windows_unavailable", "Target AX windows query returned \(status.rawValue).")
        }
        windows.forEach { AXUIElementSetMessagingTimeout($0, 0.5) }
        return windows
    }

    static func processMatches(_ target: ControlWindowTarget) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.processID) else { return false }
        return !app.isTerminated && app.launchDate == target.processLaunchedAt && app.bundleIdentifier == target.bundleID
    }

    struct WindowReads {
        var process: (ControlWindowTarget) -> Bool = ControlWindowRegistry.processMatches
        var windows: (pid_t) throws -> [AXUIElement] = ControlWindowRegistry.nativeWindows
        var attributes: (AXUIElement) -> (role: String, title: String, bounds: CGRect?) = {
            (NativeComputerControl.text($0, kAXRoleAttribute), NativeComputerControl.text($0, kAXTitleAttribute), NativeComputerControl.frame($0))
        }
    }
    static func validate(_ target: ControlWindowTarget, element: AXUIElement, reads: WindowReads = .init()) throws {
        guard reads.process(target), try reads.windows(target.processID).contains(where: { CFEqual($0, element) }) else {
            throw ControlFailure("target_changed", "Retained AX window or process generation changed; discover and observe again.")
        }
        let attributes = reads.attributes(element)
        guard attributes.role == kAXWindowRole, attributes.bounds == target.bounds,
              attributes.title == target.title, reads.process(target) else {
            throw ControlFailure("target_changed", "Retained AX window, process generation, title or geometry changed; discover and observe again.")
        }
    }
}

/// Optional private *read* bridge, separate from private input delivery. Never
/// use title/geometry scoring to manufacture a native window ID. Public AX
/// observations/actions continue to work when this bridge is disabled or absent.
/// References: AXorcist AXWindowResolver; BackgroundComputerUse AXHelpers.
enum ExperimentalWindowIdentity {
    typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let getWindow: GetWindow? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindow.self)
    }()
    static var available: Bool { getWindow != nil }
    static func captureTarget(element: AXUIElement, pid: pid_t, launched: Date, bundle: String, name: String) -> SceneTarget? {
        guard let getWindow else { return nil }
        var id: CGWindowID = 0
        guard getWindow(element, &id) == .success, id != 0,
              let row = NativeWindowCapture.exactWindow(id), row[kCGWindowOwnerPID as String] as? pid_t == pid,
              let bounds = NativeWindowCapture.bounds(row) else { return nil }
        return .init(processID: pid, processLaunchedAt: launched, bundleID: bundle, application: name, windowID: id,
                     title: row[kCGWindowName as String] as? String ?? "Untitled window", bounds: bounds)
    }
}
