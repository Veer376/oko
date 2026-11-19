import AppKit
import UniformTypeIdentifiers

/// Read-only Launch Services lookup. Rules can use fixture handlers without launching an app.
struct OpenApplications: Sendable {
    var defaultForFile: @Sendable (URL) -> URL?
    var defaultForPlainText: @Sendable () -> URL?

    static let workspace = Self(
        defaultForFile: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
        defaultForPlainText: { NSWorkspace.shared.urlForApplication(toOpen: UTType.plainText) }
    )
}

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

/// Opens with the app the rules picked, or the system handler for a non-document target.
struct WorkspaceOpener: Opening {
    @MainActor func open(_ target: OpenTarget) async -> OpenResult {
        let workspace = NSWorkspace.shared, configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let handler: URL
        switch target {
        case .application(let url), .document(_, let url):
            configuration.allowsRunningApplicationSubstitution = false
            handler = url
        case .web(let url, let application), .folder(let url, let application):
            guard let app = application ?? workspace.urlForApplication(toOpen: url) else { return .failed }
            configuration.allowsRunningApplicationSubstitution = application == nil
            handler = app
        case .settings(let url):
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
