import AppKit

/// What opening an allowed target did.
enum OpenResult: Equatable, Sendable {
    /// Opened. The app that took it, when macOS said which.
    case opened(HostActionApplication?)
    /// No app can open it, or macOS refused to.
    case failed
}

/// Opens a target the rules allowed. `WorkspaceOpener` is the only code in Open that touches
/// the system; tests use a fake that records what it was asked to open.
protocol Opening: Sendable {
    @MainActor func open(_ target: OpenTarget) async -> OpenResult
}

/// Opens with the user's default app for the item, the same as a double-click in Finder, and
/// brings that app to the front.
struct WorkspaceOpener: Opening {
    @MainActor func open(_ target: OpenTarget) async -> OpenResult {
        let workspace = NSWorkspace.shared, configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let handler: URL
        switch target {
        case .application(let url): handler = url
        case .web(let url), .settings(let url), .folder(let url), .document(let url):
            guard let app = workspace.urlForApplication(toOpen: url) else { return .failed }
            handler = app
        }
        return await withCheckedContinuation { continuation in
            let done: @Sendable (NSRunningApplication?, (any Error)?) -> Void = { app, error in
                continuation.resume(returning: error == nil ? .opened(app.flatMap { HostActionApplication($0) }) : .failed)
            }
            if case .application = target {
                workspace.openApplication(at: handler, configuration: configuration, completionHandler: done)
            } else {
                workspace.open([target.url], withApplicationAt: handler, configuration: configuration, completionHandler: done)
            }
        }
    }
}

extension HostActionApplication {
    /// Nil for a process without a bundle identifier, which the notch cannot draw.
    init?(_ app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier else { return nil }
        self.init(name: app.localizedName ?? bundleID, bundleID: bundleID, processID: app.processIdentifier,
                  launchedAt: app.launchDate?.ISO8601Format(.init(includingFractionalSeconds: true)) ?? "")
    }
}
