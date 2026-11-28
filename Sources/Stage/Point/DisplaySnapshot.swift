import AppKit
import CoreGraphics
import Foundation

/// Immutable display and focus signature captured alongside a full-display screenshot.
/// Verified again before placing a screen pointer so Oko never points at stale geometry.
struct DisplaySignature: Codable, Equatable, Sendable {
    let displayID: UInt32
    /// Global Quartz display bounds in points (top-left origin; secondary monitors may have negative X/Y).
    let displayBoundsCG: CGRect
    /// AppKit `NSScreen.frame` in points (bottom-left origin).
    let displayFrameAppKit: CGRect
    let backingScaleFactor: CGFloat
    let frontmostPID: Int32?
    let frontmostBundleID: String?
    let frontmostWindowID: UInt32?
    let frontmostWindowBounds: CGRect?
}

/// A captured full-display frame bound to an invocation/turn, for placing screen marks and quick actions.
struct DisplaySnapshot: Codable, Equatable, Sendable {
    let id: UUID
    let shortID: String
    let invokedAt: Date
    let capturedAt: Date
    let signature: DisplaySignature
    let encodedWidth: Int
    let encodedHeight: Int
    let imagePath: String

    init(id: UUID = UUID(), invokedAt: Date, capturedAt: Date,
         signature: DisplaySignature, encodedWidth: Int, encodedHeight: Int, imagePath: String) {
        self.id = id
        self.shortID = String(id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        self.invokedAt = invokedAt
        self.capturedAt = capturedAt
        self.signature = signature
        self.encodedWidth = encodedWidth
        self.encodedHeight = encodedHeight
        self.imagePath = imagePath
    }
}

/// Quadrant where the circular eye orb + label pill sit relative to the `(0, 0)` dart tip.
enum PointerQuadrant: String, Equatable, Sendable {
    case bottomRight = "br"
    case bottomLeft = "bl"
    case topRight = "tr"
    case topLeft = "tl"

    var flipsHorizontally: Bool { self == .bottomLeft || self == .topLeft }
    var flipsVertically: Bool { self == .topRight || self == .topLeft }
}

/// Pure, unit-tested coordinate math converting normalized `0...1000` model coordinates
/// into local display points, global Quartz points, global AppKit points, and clamping quadrants.
enum DisplayCoordinateMapper {
    struct MappedPoint: Equatable, Sendable {
        /// Local display point inside the display (top-left origin, matches SwiftUI overlay panel space).
        let localPoint: CGPoint
        /// Global Core Graphics / Quartz point (top-left origin, handles negative secondary display origins).
        let quartzPoint: CGPoint
        /// Global AppKit point (bottom-left origin, matches `NSScreen.frame`).
        let appKitPoint: CGPoint
    }

    static func map(normalizedX x: Int, normalizedY y: Int, signature: DisplaySignature) -> MappedPoint? {
        guard (0...1000).contains(x), (0...1000).contains(y),
              signature.displayBoundsCG.width > 0, signature.displayBoundsCG.height > 0 else {
            return nil
        }
        let localX = (CGFloat(x) / 1000.0) * signature.displayBoundsCG.width
        let localY = (CGFloat(y) / 1000.0) * signature.displayBoundsCG.height
        let quartz = CGPoint(
            x: signature.displayBoundsCG.minX + localX,
            y: signature.displayBoundsCG.minY + localY
        )
        let appKit = CGPoint(
            x: signature.displayFrameAppKit.minX + localX,
            y: signature.displayFrameAppKit.maxY - localY
        )
        return MappedPoint(
            localPoint: CGPoint(x: localX, y: localY),
            quartzPoint: quartz,
            appKitPoint: appKit
        )
    }

    static func quadrant(for localPoint: CGPoint, in displaySize: CGSize,
                         companionWidth: CGFloat, companionHeight: CGFloat = 30,
                         offsetX: CGFloat = 16, offsetY: CGFloat = 17, margin: CGFloat = 12) -> PointerQuadrant {
        let flipX = (localPoint.x + offsetX + companionWidth) > (displaySize.width - margin)
        let flipY = (localPoint.y + offsetY + companionHeight) > (displaySize.height - margin)
        switch (flipX, flipY) {
        case (true, true): return .topLeft
        case (true, false): return .bottomLeft
        case (false, true): return .topRight
        case (false, false): return .bottomRight
        }
    }
}

/// Live OS facts inspected right before displaying a screen pointer.
struct LiveDisplayEnvironment: Equatable, Sendable {
    struct OnlineDisplay: Equatable, Sendable {
        var boundsCG: CGRect
        var scale: CGFloat
    }
    var onlineDisplays: [UInt32: OnlineDisplay]
    var frontmostPID: Int32?
    var frontmostBundleID: String?
    var frontmostWindowBounds: CGRect?
}

protocol DisplayEnvironmentProbing: Sendable {
    @MainActor func probe(windowID: UInt32?) -> LiveDisplayEnvironment
}

struct NativeDisplayEnvironmentProbe: DisplayEnvironmentProbing {
    @MainActor func probe(windowID: UInt32?) -> LiveDisplayEnvironment {
        var displays: [UInt32: LiveDisplayEnvironment.OnlineDisplay] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let id = number.uint32Value
            displays[id] = .init(boundsCG: CGDisplayBounds(id), scale: screen.backingScaleFactor)
        }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        let externalPID = front?.processIdentifier == selfPID ? nil : front.flatMap(NativeProcessIdentity.processID)
        let externalBundle = front?.processIdentifier == selfPID ? nil : front?.bundleIdentifier
        var windowBounds: CGRect?
        if let windowID, let row = NativeWindowCapture.exactWindow(windowID) {
            windowBounds = NativeWindowCapture.bounds(row)
        }
        return .init(
            onlineDisplays: displays,
            frontmostPID: externalPID,
            frontmostBundleID: externalBundle,
            frontmostWindowBounds: windowBounds
        )
    }
}

enum DisplayVerificationFailure: String, Error, Equatable, Sendable {
    case missingSnapshot
    case snapshotMismatch
    case invalidCoordinates
    case displayChanged
    case staleScene
}

/// Verifies that the active display topology and frontmost scene still match the captured
/// `DisplaySnapshot` signature before placing a pointer on screen.
struct DisplaySignatureVerifier: Sendable {
    static let displayBoundsTolerance: CGFloat = 1.0
    static let windowBoundsTolerance: CGFloat = 8.0
    static let menuBarExemptionHeight: CGFloat = 32.0

    let strictWindowBoundsCheck: Bool

    init(strictWindowBoundsCheck: Bool = true) {
        self.strictWindowBoundsCheck = strictWindowBoundsCheck
    }

    func verify(x: Int, y: Int, requestedSnapshotID: String?,
                snapshot: DisplaySnapshot?,
                live: LiveDisplayEnvironment) -> Result<DisplayCoordinateMapper.MappedPoint, DisplayVerificationFailure> {
        guard let snapshot else { return .failure(.missingSnapshot) }
        if let requested = requestedSnapshotID?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
            guard requested.lowercased() == snapshot.shortID.lowercased() ||
                  requested.lowercased() == snapshot.id.uuidString.lowercased() else {
                return .failure(.snapshotMismatch)
            }
        }
        guard let mapped = DisplayCoordinateMapper.map(normalizedX: x, normalizedY: y, signature: snapshot.signature) else {
            return .failure(.invalidCoordinates)
        }
        guard let liveDisplay = live.onlineDisplays[snapshot.signature.displayID],
              Self.rectsClose(liveDisplay.boundsCG, snapshot.signature.displayBoundsCG, tolerance: Self.displayBoundsTolerance),
              abs(liveDisplay.scale - snapshot.signature.backingScaleFactor) < 0.01 else {
            return .failure(.displayChanged)
        }

        // Menu-bar targets stay valid even if a background window shifts slightly.
        let inMenuBar = mapped.localPoint.y <= Self.menuBarExemptionHeight
        if !inMenuBar {
            if let expectedPID = snapshot.signature.frontmostPID,
               let livePID = live.frontmostPID,
               livePID != expectedPID {
                return .failure(.staleScene)
            }
            if let expectedBundle = snapshot.signature.frontmostBundleID,
               let liveBundle = live.frontmostBundleID,
               liveBundle != expectedBundle {
                return .failure(.staleScene)
            }
            if strictWindowBoundsCheck, let expectedBounds = snapshot.signature.frontmostWindowBounds {
                guard let liveBounds = live.frontmostWindowBounds,
                      Self.rectsClose(liveBounds, expectedBounds, tolerance: Self.windowBoundsTolerance) else {
                    return .failure(.staleScene)
                }
            }
        }
        return .success(mapped)
    }

    private static func rectsClose(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance &&
        abs(a.minY - b.minY) <= tolerance &&
        abs(a.width - b.width) <= tolerance &&
        abs(a.height - b.height) <= tolerance
    }
}
