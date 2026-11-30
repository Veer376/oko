import AppKit
import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

/// Result of capturing a full active display together with its immutable signature.
struct CapturedDisplay: Sendable {
    let image: SceneImage
    let signature: DisplaySignature
}

protocol DisplayCapturing: Sendable {
    func captureDisplay(for source: WindowContextSource?, invokedAt: Date) async throws -> CapturedDisplay
}

/// Captures the active macOS display via ScreenCaptureKit.
///
/// Excludes Oko's own chrome windows (notch, settings, handoff, ephemeral stage marks), but
/// intentionally keeps visible `CanvasPanel` windows in the screenshot. When the user is looking
/// at an open canvas, hiding it makes the agent assume the user dismissed the canvas and shift
/// prematurely back to the background window context.
///
/// Downstream `HarnessTurnInput` compresses the staged PNG through `HarnessScreenshot.encode`
/// (<=1280px long side, JPEG quality 0.8) so token cost stays identical to the validated budget.
struct NativeDisplayCapture: DisplayCapturing {
    struct TargetDisplay: Sendable {
        let displayID: UInt32
        let boundsCG: CGRect
        let frameAppKit: CGRect
        let backingScaleFactor: CGFloat
    }

    @MainActor
    static func visibleCanvasWindowIDs(in windows: [NSWindow] = NSApp.windows) -> Set<CGWindowID> {
        Set(windows.compactMap { window -> CGWindowID? in
            guard window is CanvasPanel, window.isVisible, window.windowNumber > 0 else { return nil }
            return CGWindowID(window.windowNumber)
        })
    }

    /// Returns whether a ScreenCaptureKit window should be excluded from the display capture.
    /// Own-process chrome is excluded, while visible `CanvasPanel` windows (listed in
    /// `includedOwnWindowIDs`) remain visible so the agent sees open canvases the user is viewing.
    static func shouldExcludeWindow(
        ownerPID: pid_t?,
        windowID: CGWindowID,
        selfPID: pid_t,
        includedOwnWindowIDs: Set<CGWindowID>
    ) -> Bool {
        ownerPID == selfPID && !includedOwnWindowIDs.contains(windowID)
    }

    @MainActor
    static func resolveActiveDisplay(windowBoundsCG: CGRect?) -> TargetDisplay? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        func info(_ screen: NSScreen) -> TargetDisplay? {
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = num.uint32Value
            return TargetDisplay(
                displayID: id,
                boundsCG: CGDisplayBounds(id),
                frameAppKit: screen.frame,
                backingScaleFactor: screen.backingScaleFactor
            )
        }

        let all = screens.compactMap(info)
        if let bounds = windowBoundsCG {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            if let match = all.first(where: { $0.boundsCG.contains(center) }) { return match }
            if let overlap = all.max(by: {
                let a = $0.boundsCG.intersection(bounds), b = $1.boundsCG.intersection(bounds)
                let areaA = a.isNull ? 0 : a.width * a.height
                let areaB = b.isNull ? 0 : b.width * b.height
                return areaA < areaB
            }), !overlap.boundsCG.intersection(bounds).isNull {
                return overlap
            }
        }
        let mouse = NSEvent.mouseLocation
        if let underMouse = all.first(where: { $0.frameAppKit.contains(mouse) }) { return underMouse }
        if let main = NSScreen.main.flatMap(info) { return main }
        return all.first
    }

    func captureDisplay(for source: WindowContextSource?, invokedAt: Date) async throws -> CapturedDisplay {
        guard CGPreflightScreenCaptureAccess() else { throw SceneCaptureFailure.permissionDenied }
        let (targetDisplay, includedCanvasWindowIDs) = await MainActor.run {
            (
                Self.resolveActiveDisplay(windowBoundsCG: source?.screenshotTarget?.bounds),
                Self.visibleCanvasWindowIDs()
            )
        }
        guard let targetDisplay else { throw SceneCaptureFailure.noWindow }

        let signature = DisplaySignature(
            displayID: targetDisplay.displayID,
            displayBoundsCG: targetDisplay.boundsCG,
            displayFrameAppKit: targetDisplay.frameAppKit,
            backingScaleFactor: targetDisplay.backingScaleFactor,
            frontmostPID: source?.processID,
            frontmostBundleID: source?.bundleID,
            frontmostWindowID: source?.screenshotTarget?.windowID,
            frontmostWindowBounds: source?.screenshotTarget?.bounds
        )

        let request = DisplayImageRequest()
        let image = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.start(
                    display: targetDisplay,
                    includedOwnWindowIDs: includedCanvasWindowIDs,
                    continuation: continuation
                )
            }
        } onCancel: {
            request.finish(.failure(SceneCaptureFailure.cancelled))
        }
        return CapturedDisplay(image: image, signature: signature)
    }
}

/// Exactly-once ScreenCaptureKit display screenshot request with timeout and cancellation fencing.
private final class DisplayImageRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var waiter: CheckedContinuation<SceneImage, Error>?
    private var terminal: Result<SceneImage, Error>?
    private var timer: DispatchWorkItem?

    func start(
        display: NativeDisplayCapture.TargetDisplay,
        includedOwnWindowIDs: Set<CGWindowID>,
        continuation: CheckedContinuation<SceneImage, Error>
    ) {
        lock.lock()
        if let terminal { lock.unlock(); continuation.resume(with: terminal); return }
        waiter = continuation
        let timer = DispatchWorkItem { [weak self] in self?.finish(.failure(SceneCaptureFailure.timedOut)) }
        self.timer = timer
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 6, execute: timer)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [self] content, error in
            guard isPending else { return }
            guard error == nil, let content,
                  let scDisplay = content.displays.first(where: { $0.displayID == display.displayID }) else {
                finish(.failure(SceneCaptureFailure.captureFailed))
                return
            }
            let selfPID = ProcessInfo.processInfo.processIdentifier
            // Keep visible CanvasPanel windows out of `excluded` so the model sees open canvases
            // instead of assuming the user dismissed them and shifting to the background window.
            let excluded = content.windows.filter {
                NativeDisplayCapture.shouldExcludeWindow(
                    ownerPID: $0.owningApplication?.processID,
                    windowID: $0.windowID,
                    selfPID: selfPID,
                    includedOwnWindowIDs: includedOwnWindowIDs
                )
            }
            let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)
            let config = SCStreamConfiguration()
            let size = NativeWindowCapture.imageSize(rect: display.boundsCG, pixelsPerPoint: display.backingScaleFactor)
            config.width = Int(size.width)
            config.height = Int(size.height)
            config.showsCursor = true
            config.scalesToFit = false

            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { [self] cgImage, error in
                guard isPending else { return }
                guard error == nil, let cgImage else {
                    finish(.failure(SceneCaptureFailure.captureFailed))
                    return
                }
                let capturedAt = Date()
                let box = DisplayPixels(image: cgImage)
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    guard isPending else { return }
                    let data = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                        finish(.failure(SceneCaptureFailure.captureFailed))
                        return
                    }
                    CGImageDestinationAddImage(destination, box.image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        finish(.failure(SceneCaptureFailure.captureFailed))
                        return
                    }
                    finish(.success(SceneImage(
                        png: data as Data,
                        width: box.image.width,
                        height: box.image.height,
                        capturedAt: capturedAt
                    )))
                }
            }
        }
    }

    private var isPending: Bool { lock.lock(); defer { lock.unlock() }; return terminal == nil }

    func finish(_ result: Result<SceneImage, Error>) {
        lock.lock()
        guard terminal == nil else { lock.unlock(); return }
        terminal = result
        let waiter = waiter
        self.waiter = nil
        timer?.cancel()
        timer = nil
        lock.unlock()
        waiter?.resume(with: result)
    }
}

private struct DisplayPixels: @unchecked Sendable { let image: CGImage }

/// Holds the active invocation's captured `DisplaySnapshot`, the frame that screen marks and
/// quick actions (`point_cursor`, `ring`, `click`, ...) are placed on and checked against.
@MainActor
final class DisplaySnapshotStore {
    private(set) var current: DisplaySnapshot?
    private(set) var invocationID: UUID?

    func replace(_ snapshot: DisplaySnapshot?, invocation: UUID? = nil) {
        current = snapshot
        if let invocation { invocationID = invocation }
    }

    func clear() {
        current = nil
        invocationID = nil
    }
}
