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
struct IslandLiveActivityProgress: View {
    static let lineHeight: CGFloat = 3
    // Reserve the stroke and a little clearance below the camera band.
    static let compactExtension: CGFloat = lineHeight + 2
    let fraction: Double
    let colors: [Color]
    let label: String
    let value: String
    var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width * fraction
            let gradient = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
            // The shell mask is the only clipping at the two corners.
            let line = Rectangle().fill(gradient).frame(height: Self.lineHeight)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .mask(alignment: .leading) { Rectangle().frame(width: width) }
                .animation(reduced ? nil : .smooth(duration: 0.65, extraBounce: 0), value: width)
            if !reduced && pulsing {
                line.phaseAnimator([false, true]) { content, phase in content.opacity(phase ? 1 : 0.55) }
                    animation: { _ in .easeInOut(duration: 1.4) }
            } else { line }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct IslandSetupLight: View {
    private static let minimumFill = 0.10
    let download: IslandSetupDownload
    private var colors: [Color] {
        if download.phase == .failed { return [Color(nsColor: IslandDesignTokens.signatureFailure)] }
        if download.phase == .paused { return [.white.opacity(0.42), .white.opacity(0.62)] }
        return [IslandDesignTokens.signatureDownloadWarm, IslandDesignTokens.signatureDownloadRose,
                IslandDesignTokens.signatureDownloadViolet, IslandDesignTokens.signatureDownloadCool].map { Color(nsColor: $0) }
    }
    var body: some View {
        let waiting = download.phase == .checking || (download.phase == .downloading && download.fraction == 0)
        // Keep the first bytes from shrinking the initial activity indicator.
        IslandLiveActivityProgress(fraction: max(Self.minimumFill, download.fraction), colors: colors, label: "Voice setup",
            value: waiting ? download.detail : "\(Int(download.fraction * 100)) percent. \(download.detail)",
            pulsing: download.isActive && (download.fraction < Self.minimumFill || download.phase == .preparing))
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
            if controller.onboardingCard != nil && controller.state.presentation == .details {
                Button { controller.quitOnboarding?() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65)).frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6).padding(.trailing, sideInset + 16)
                .help("Quit Oko; setup resumes next launch")
                .accessibilityLabel("Quit Oko")
                .accessibilityHint("Setup resumes next launch")
                .accessibilityIdentifier("island.setup.quit")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}
