import AppKit
@preconcurrency import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers

/// Tracks external application activation, not a speculative app-to-thread map.
@MainActor
final class SceneTargetTracker: NSObject {
    private var lastExternal: NSRunningApplication?
    /// Another app came to the front.
    var onExternalActivation: (() -> Void)?
    private let center = NSWorkspace.shared.notificationCenter
    override init() {
        super.init()
        remember(NSWorkspace.shared.frontmostApplication)
        center.addObserver(self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }
    @objc private func activated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        remember(app)
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { onExternalActivation?() }
    }
    private func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { lastExternal = app }
    }
    /// The app the person was in when Oko is in front. Until an activation has been
    /// seen (Oko was just launched, as after macOS reopens it for Screen Recording),
    /// that is the owner of the topmost ordinary window that is not Oko's.
    private var external: NSRunningApplication? {
        if let lastExternal, !lastExternal.isTerminated { return lastExternal }
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Self.topmostExternalProcess(rows: rows, own: ProcessInfo.processInfo.processIdentifier)
            .flatMap(NSRunningApplication.init(processIdentifier:))
    }
    /// `rows` are front to back, as the window server lists them.
    static func topmostExternalProcess(rows: [[String: Any]], own: Int32) -> Int32? {
        rows.first {
            ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0 &&
            ($0[kCGWindowOwnerPID as String] as? Int32).map { $0 != own } == true
        }.flatMap { $0[kCGWindowOwnerPID as String] as? Int32 }
    }
    /// Fix the source before Oko presents. AX acquisition can happen later.
    func contextSource() -> WindowContextSource? {
        let foreground = NSWorkspace.shared.frontmostApplication
        let app = foreground?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? external : foreground
        guard let app, !app.isTerminated, let bundle = app.bundleIdentifier, let pid = NativeProcessIdentity.processID(app),
              let launched = NativeProcessIdentity.startDate(app) else { return nil }
        let candidate = try? select().get()
        let target = candidate.flatMap { target in
            target.processID == pid && target.processLaunchedAt == launched && target.bundleID == bundle ? target : nil
        }
        return .init(application: app.localizedName ?? bundle, bundleID: bundle, processID: pid,
                     launchedAt: launched, screenshotTarget: target)
    }
    func select() -> Result<SceneTarget, SceneCaptureFailure> {
        guard CGPreflightScreenCaptureAccess() else { return .failure(.permissionDenied) }
        let foreground = NSWorkspace.shared.frontmostApplication
        let app = foreground?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? external : foreground
        guard let app, !app.isTerminated, let launched = NativeProcessIdentity.startDate(app),
              let bundle = app.bundleIdentifier, let pid = NativeProcessIdentity.processID(app),
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let row = NativeWindowCapture.selectWindow(processID: pid, rows: rows),
              let id = row[kCGWindowNumber as String] as? UInt32,
              let bounds = NativeWindowCapture.bounds(row) else { return .failure(.noWindow) }
        return .success(.init(processID: pid, processLaunchedAt: launched,
            bundleID: bundle, application: app.localizedName ?? bundle, windowID: id,
            title: row[kCGWindowName as String] as? String ?? "Untitled window", bounds: bounds))
    }
    deinit { center.removeObserver(self) }
}

struct NativeWindowCapture: WindowScreenshotCapturing {
    static func selectWindow(processID: Int32, rows: [[String: Any]]) -> [String: Any]? {
        rows.first {
            ($0[kCGWindowOwnerPID as String] as? Int32) == processID &&
            ($0[kCGWindowLayer as String] as? Int) == 0 &&
            ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0 &&
            bounds($0).map { $0.width >= 1 && $0.height >= 1 } == true
        }
    }
    static func imageSize(rect: CGRect, pixelsPerPoint: CGFloat) -> CGSize {
        let width = rect.width * pixelsPerPoint, height = rect.height * pixelsPerPoint
        let scale = min(1, 4096 / max(width, height))
        return CGSize(width: max(1, Int(width * scale)), height: max(1, Int(height * scale)))
    }
    static func bounds(_ row: [String: Any]) -> CGRect? {
        guard let value = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: value as CFDictionary)
    }
    static func validate(_ target: SceneTarget) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.processID), !app.isTerminated,
              NativeProcessIdentity.startDate(app) == target.processLaunchedAt, app.bundleIdentifier == target.bundleID,
              let row = exactWindow(target.windowID),
              matches(target, row: row) else { return false }
        return true
    }
    /// Exact lookup must use the same catalogue as discovery. Some live
    /// off-Space/minimized windows are absent from optionIncludingWindow.
    /// Never substitute another window when the requested ID is absent.
    static func exactWindow(_ id: CGWindowID,
                            list: (CGWindowListOption, CGWindowID) -> [[String: Any]]? = {
                                CGWindowListCopyWindowInfo($0, $1) as? [[String: Any]]
                            }) -> [String: Any]? {
        if let row = list(.optionIncludingWindow, id)?.first(where: { ($0[kCGWindowNumber as String] as? UInt32) == id }) { return row }
        return list([.optionAll, .excludeDesktopElements], kCGNullWindowID)?.first { ($0[kCGWindowNumber as String] as? UInt32) == id }
    }
    static func matches(_ target: SceneTarget, row: [String: Any]) -> Bool {
        row[kCGWindowNumber as String] as? UInt32 == target.windowID &&
        row[kCGWindowOwnerPID as String] as? Int32 == target.processID &&
        bounds(row) == target.bounds &&
        (row[kCGWindowName as String] as? String ?? "Untitled window") == target.title
    }
    func capture(_ target: SceneTarget) async throws -> SceneImage {
        guard CGPreflightScreenCaptureAccess() else { throw SceneCaptureFailure.permissionDenied }
        guard Self.validate(target) else { throw SceneCaptureFailure.targetChanged }
        let request = WindowImageRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.start(target, continuation: continuation)
            }
        } onCancel: { request.finish(.failure(SceneCaptureFailure.cancelled)) }
    }
}

/// ScreenCaptureKit has no cancellation API for a single-image request. This
/// lock owns exactly-once completion; timeout/cancel discard later OS callbacks.
private final class WindowImageRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var waiter: CheckedContinuation<SceneImage, Error>?
    private var terminal: Result<SceneImage, Error>?
    private var timer: DispatchWorkItem?
    func start(_ target: SceneTarget, continuation: CheckedContinuation<SceneImage, Error>) {
        lock.lock()
        if let terminal { lock.unlock(); continuation.resume(with: terminal); return }
        waiter = continuation
        let timer = DispatchWorkItem { [weak self] in self?.finish(.failure(SceneCaptureFailure.timedOut)) }
        self.timer = timer
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 6, execute: timer)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [self] content, error in
            guard isPending else { return }
            guard error == nil, let window = content?.windows.first(where: {
                $0.windowID == target.windowID && $0.owningApplication?.processID == target.processID
            }), NativeWindowCapture.validate(target) else {
                finish(.failure(error == nil ? SceneCaptureFailure.targetChanged : SceneCaptureFailure.captureFailed)); return
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let size = NativeWindowCapture.imageSize(rect: filter.contentRect, pixelsPerPoint: CGFloat(filter.pointPixelScale))
            config.width = Int(size.width); config.height = Int(size.height)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { [self] image, error in
                guard isPending else { return }
                guard error == nil, let image else { finish(.failure(SceneCaptureFailure.captureFailed)); return }
                let capturedAt = Date() // Completion time; not an atomic UI/scene timestamp.
                let pixels = WindowPixels(image: image)
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    guard isPending else { return }
                    guard NativeWindowCapture.validate(target) else { finish(.failure(SceneCaptureFailure.targetChanged)); return }
                    let data = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                        finish(.failure(SceneCaptureFailure.captureFailed)); return
                    }
                    CGImageDestinationAddImage(destination, pixels.image, nil)
                    guard CGImageDestinationFinalize(destination) else { finish(.failure(SceneCaptureFailure.captureFailed)); return }
                    finish(.success(.init(png: data as Data, width: pixels.image.width,
                        height: pixels.image.height, capturedAt: capturedAt)))
                }
            }
        }
    }
    private var isPending: Bool { lock.lock(); defer { lock.unlock() }; return terminal == nil }
    func finish(_ result: Result<SceneImage, Error>) {
        lock.lock()
        guard terminal == nil else { lock.unlock(); return }
        terminal = result; let waiter = waiter; self.waiter = nil; timer?.cancel(); timer = nil
        lock.unlock()
        waiter?.resume(with: result)
    }
}

/// CGImage is immutable; encoding reads it on a dedicated queue.
private struct WindowPixels: @unchecked Sendable { let image: CGImage }
