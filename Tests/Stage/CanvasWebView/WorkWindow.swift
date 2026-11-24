import AppKit
import Foundation

/// The disposable app the user is "working in" (Tests/CanvasWorkWindow), launched in front of
/// everything. Its log tells whether it ever lost activation or its key window, and which clicks
/// and keys reached it.
@MainActor
final class WorkWindow {
    struct Event: Codable, Sendable {
        let uptime: Double
        let name: String
        let detail: String
    }

    let app: NSRunningApplication
    let log: URL
    let frame: CGRect

    private init(app: NSRunningApplication, log: URL, frame: CGRect) {
        self.app = app
        self.log = log
        self.frame = frame
    }

    /// Launches the fixture app at `frame` (AppKit screen points) and waits until it is in front.
    static func launch(bundle: URL, frame: CGRect, log: URL) async throws -> WorkWindow {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [log.path, "\(frame.minX)", "\(frame.minY)", "\(frame.width)", "\(frame.height)", "\(getpid())"]
        let app = try await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
        let window = WorkWindow(app: app, log: log, frame: frame)
        for _ in 0..<300 where !(window.isFrontmost && window.events.contains { $0.name == "key" }) {
            if window.events.contains(where: { $0.name == "launched" }) { app.activate() }
            try await Task.sleep(for: .milliseconds(20))
        }
        return window
    }

    var isFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier }

    var events: [Event] {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard fields.count >= 2, let uptime = Double(fields[0]) else { return nil }
            return Event(uptime: uptime, name: fields[1], detail: fields.count > 2 ? fields[2] : "")
        }
    }

    /// Focus changes after `uptime`: any `inactive` or `unkey` means the window lost the keyboard.
    func focusLosses(since uptime: Double) -> [Event] {
        events.filter { $0.uptime >= uptime && ($0.name == "inactive" || $0.name == "unkey") }
    }

    func terminate() {
        app.terminate()
    }
}

/// Everything in this process that could take focus from the app in front: this app becoming
/// active, any of its windows becoming key, and which app macOS activates meanwhile.
@MainActor
final class FocusWatch {
    private(set) var events: [String] = []
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.note("host became active") }
        })
        tokens.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            let title = (note.object as? NSWindow).map { "\(type(of: $0))" } ?? "?"
            MainActor.assumeIsolated { self?.note("host window became key: \(title)") }
        })
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let name = "app activated: \(app?.bundleIdentifier ?? app?.localizedName ?? "?") (\(app?.processIdentifier ?? 0))"
            MainActor.assumeIsolated { self?.note(name) }
        })
    }

    /// Each event with the system uptime it happened at, to line up with the work window's log.
    private func note(_ event: String) {
        events.append(String(format: "%.3f %@", ProcessInfo.processInfo.systemUptime, event))
    }

    func stop() {
        tokens.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        tokens = []
    }
}
