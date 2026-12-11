import SwiftUI

/// Presentation only. The host owns transfer, pause, readiness and shutdown.
public struct IslandSetupDownload: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case checking, downloading, preparing, paused, failed, ready }
    public let phase: Phase
    public let fraction: Double
    public let detail: String
    public var isActive: Bool { phase == .checking || phase == .downloading || phase == .preparing }
    public init(phase: Phase, fraction: Double, detail: String) {
        self.phase = phase; self.fraction = min(1, max(0, fraction)); self.detail = detail
    }
}

/// A progress ornament, separate from both the compact glyph and the work
/// owner. Draw inside the shell mask with no unfilled track or second border.
/// Smoothly paces the visible setup download bar:
/// - Starts immediately at 10% (`0.10`) for a fresh download.
/// - Glides from 10% to 20% (`0.20`) over the first 2 seconds.
/// - Tracks actual download progress from there using a rate-limited glide so
///   sudden jumps (e.g. actual already at 30% while passing 20%) ease smoothly
///   instead of snapping.
public struct IslandSetupProgressPacer: Equatable, Sendable {
    public static let initialFloor: Double = 0.10
    public static let rampTargetEnd: Double = 0.20
    public static let rampDuration: TimeInterval = 2.0

    public private(set) var displayed: Double
    public private(set) var elapsed: TimeInterval

    public init(initialFraction: Double = 0) {
        let clamped = min(1, max(0, initialFraction))
        self.displayed = max(Self.initialFloor, clamped)
        self.elapsed = clamped >= Self.rampTargetEnd ? Self.rampDuration : 0
    }

    @discardableResult
    public mutating func advance(by dt: TimeInterval, actual: Double, phase: IslandSetupDownload.Phase) -> Double {
        guard dt > 0 else { return displayed }
        let step = min(dt, 1.0 / 20.0)
        let clampedActual = min(1, max(0, actual))

        if phase == .paused || phase == .failed {
            return displayed
        }

        elapsed += step
        let rampProgress = min(elapsed / Self.rampDuration, 1.0)
        let rampTarget = Self.initialFloor + (Self.rampTargetEnd - Self.initialFloor) * rampProgress

        let target: Double
        if phase == .ready {
            target = 1.0
        } else if elapsed < Self.rampDuration {
            target = max(displayed, rampTarget)
        } else {
            target = max(displayed, max(Self.rampTargetEnd, clampedActual))
        }

        let gap = target - displayed
        guard gap > 0 else { return displayed }

        if phase == .ready || clampedActual >= 1.0 {
            if 1.0 - displayed < 0.002 {
                displayed = 1.0
                return displayed
            }
            let velocity = min(max(gap * 4.0, 0.20), 0.65)
            displayed = min(target, displayed + velocity * step)
        } else if elapsed < Self.rampDuration {
            let rampRate = (Self.rampTargetEnd - Self.initialFloor) / Self.rampDuration
            displayed = min(target, displayed + rampRate * step)
        } else {
            let velocity = min(max(gap * 1.8, 0.045), 0.14)
            displayed = min(target, displayed + velocity * step)
        }
        return displayed
    }
}

@MainActor
private final class SetupProgressDriver: ObservableObject {
    @Published private(set) var displayed: Double
    private var pacer: IslandSetupProgressPacer
    private var lastTick: TimeInterval?
    private var latestActual: Double
    private var latestPhase: IslandSetupDownload.Phase

    init(download: IslandSetupDownload) {
        let initial = IslandSetupProgressPacer(initialFraction: download.fraction)
        self.pacer = initial
        self.displayed = initial.displayed
        self.latestActual = download.fraction
        self.latestPhase = download.phase
    }

    func sync(with download: IslandSetupDownload) {
        latestActual = download.fraction
        latestPhase = download.phase
        if !download.isActive && download.phase != .ready {
            lastTick = nil
        }
    }

    func tick(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        defer { lastTick = now }
        guard let prev = lastTick else { return }
        let next = pacer.advance(by: now - prev, actual: latestActual, phase: latestPhase)
        if abs(next - displayed) > 0.0002 || (next == 1.0 && displayed != 1.0) {
            displayed = next
        }
    }

    func resetTickClock() {
        lastTick = nil
    }
}

struct IslandLiveActivityProgress: View {
    static let lineHeight: CGFloat = 3
    // Reserve the stroke and a little clearance below the camera band.
    static let compactExtension: CGFloat = lineHeight + 2
    private static let shimmerCycle: TimeInterval = 0.65
    let fraction: Double
    let colors: [Color]
    let shimmerColors: [Color]
    let label: String
    let value: String
    var shimmering = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        GeometryReader { geometry in
            let clamped = min(1, max(0, fraction))
            let width = geometry.size.width * clamped
            let gradient = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
            // The shell mask is the only clipping at the two corners.
            ZStack(alignment: .bottomLeading) {
                Rectangle()
                    .fill(gradient)
                    .frame(height: Self.lineHeight)

                if !reduced && shimmering && width > 2 && !shimmerColors.isEmpty {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                        let raw = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: Self.shimmerCycle)
                        let phase = (raw < 0 ? raw + Self.shimmerCycle : raw) / Self.shimmerCycle
                        let threadWidth = min(max(width * 0.30, 24), 72)
                        let travel = width + threadWidth
                        let xOffset = -threadWidth + travel * phase

                        LinearGradient(colors: shimmerColors, startPoint: .leading, endPoint: .trailing)
                            .frame(width: threadWidth, height: Self.lineHeight)
                            .offset(x: xOffset)
                            .blendMode(.plusLighter)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .mask(alignment: .leading) { Rectangle().frame(width: width) }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct IslandSetupLight: View {
    // Oko Glacier palette (Cobalt -> Glacier Blue -> Electric Cyan -> Aqua Ice -> Frost Ice).
    private static let glacierColors: [Color] = [
        Color(red: 0x50 / 255.0, green: 0x67 / 255.0, blue: 0xFF / 255.0),
        Color(red: 0x15 / 255.0, green: 0x98 / 255.0, blue: 0xFF / 255.0),
        Color(red: 0x00 / 255.0, green: 0xD9 / 255.0, blue: 0xFF / 255.0),
        Color(red: 0x51 / 255.0, green: 0xFF / 255.0, blue: 0xDC / 255.0),
        Color(red: 0xBC / 255.0, green: 0xFF / 255.0, blue: 0xF5 / 255.0),
    ]
    // Luminous shimmering thread sampled directly from the Glacier spectrum.
    private static let glacierShimmerColors: [Color] = [
        .clear,
        Color(red: 0x15 / 255.0, green: 0x98 / 255.0, blue: 0xFF / 255.0).opacity(0.28),
        Color(red: 0x00 / 255.0, green: 0xD9 / 255.0, blue: 0xFF / 255.0).opacity(0.55),
        Color(red: 0x7E / 255.0, green: 0xF4 / 255.0, blue: 0xFF / 255.0).opacity(0.72),
        Color(red: 0x51 / 255.0, green: 0xFF / 255.0, blue: 0xDC / 255.0).opacity(0.42),
        .clear,
    ]

    let download: IslandSetupDownload
    @StateObject private var driver: SetupProgressDriver
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(download: IslandSetupDownload) {
        self.download = download
        _driver = StateObject(wrappedValue: SetupProgressDriver(download: download))
    }

    private var colors: [Color] {
        if download.phase == .failed { return [Color(nsColor: IslandDesignTokens.signatureFailure)] }
        if download.phase == .paused { return [.white.opacity(0.42), .white.opacity(0.62)] }
        return Self.glacierColors
    }

    private var shouldRunTicker: Bool {
        download.isActive || (download.phase == .ready && driver.displayed < 1.0)
    }

    var body: some View {
        let waiting = download.phase == .checking || (download.phase == .downloading && download.fraction == 0)
        let visibleFraction = reduced ? max(IslandSetupProgressPacer.initialFloor, download.fraction) : driver.displayed
        IslandLiveActivityProgress(
            fraction: visibleFraction,
            colors: colors,
            shimmerColors: Self.glacierShimmerColors,
            label: "Voice setup",
            value: waiting ? download.detail : "\(Int(download.fraction * 100)) percent. \(download.detail)",
            shimmering: download.isActive
        )
        .onChange(of: download) { _, updated in
            driver.sync(with: updated)
        }
        .task(id: shouldRunTicker) {
            driver.sync(with: download)
            guard shouldRunTicker, !reduced else {
                driver.resetTickClock()
                return
            }
            driver.resetTickClock()
            while !Task.isCancelled {
                driver.tick()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

/// The open setup card's cross. It folds the card into the notch; setup is not skipped,
/// and quitting stays in the menu bar.
struct SetupLaterButton: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(hovered ? 0.92 : 0.65))
                .frame(width: 28, height: 28)
                .background(Circle().fill(.white.opacity(hovered ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Finish setup later. Point at the notch to come back.")
        .accessibilityLabel("Finish setup later")
        .accessibilityHint("Setup folds into the notch")
        .accessibilityIdentifier("island.setup.later")
    }
}

/// Anchored to the actual shell, outside the narrower centered setup card.
struct IslandSetupShellOverlay: View {
    @ObservedObject var controller: IslandController
    var sideInset: CGFloat = 0
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let download = controller.setupDownload {
                IslandSetupLight(download: download)
            }
            if controller.onboardingCard != nil && controller.state.presentation == .details,
               let later = controller.laterOnboarding {
                SetupLaterButton(action: later)
                    .padding(.top, 6)
                    .padding(.trailing, sideInset + 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}
