//
//  NotchView.swift
//  DynamicNotchKit
//
//  Created by Kai Azim on 2023-08-24.
//

import SwiftUI

struct NotchView<Expanded, CompactLeading, CompactTrailing>: View where Expanded: View, CompactLeading: View, CompactTrailing: View {
    @ObservedObject private var dynamicNotch: DynamicNotch<Expanded, CompactLeading, CompactTrailing>
    @State private var compactLeadingWidth: CGFloat = 0
    @State private var compactTrailingWidth: CGFloat = 0
    private let safeAreaInset: CGFloat = 7.5

    init(dynamicNotch: DynamicNotch<Expanded, CompactLeading, CompactTrailing>) {
        self.dynamicNotch = dynamicNotch
    }

    private var expandedNotchCornerRadii: (top: CGFloat, bottom: CGFloat) {
        if case let .notch(topCornerRadius, bottomCornerRadius) = dynamicNotch.style {
            (top: topCornerRadius, bottom: bottomCornerRadius)
        } else {
            (top: 15, bottom: 20)
        }
    }

    private var compactNotchCornerRadii: (top: CGFloat, bottom: CGFloat) {
        (top: 6, bottom: 14)
    }

    private var minWidth: CGFloat {
        dynamicNotch.notchSize.width + (restsAtPhysicalNotch ? 0 : topCornerRadius * 2)
    }

    private var restsAtPhysicalNotch: Bool {
        dynamicNotch.state != .expanded && !dynamicNotch.compactContentVisible
    }

    private var topCornerRadius: CGFloat {
        dynamicNotch.state == .expanded ? expandedNotchCornerRadii.top : compactNotchCornerRadii.top
    }

    private var bottomCornerRadius: CGFloat {
        dynamicNotch.state == .expanded ? expandedNotchCornerRadii.bottom : compactNotchCornerRadii.bottom
    }

    private var xOffset: CGFloat {
        if dynamicNotch.state != .compact {
            0
        } else {
            compactXOffset
        }
    }

    private var compactXOffset: CGFloat {
        (visibleTrailingWidth - visibleLeadingWidth) / 2
    }

    private var leadingContentWidth: CGFloat {
        explicitContentWidth ?? compactLeadingWidth
    }

    private var trailingContentWidth: CGFloat {
        explicitContentWidth ?? compactTrailingWidth
    }

    private var explicitContentWidth: CGFloat? {
        guard let width = dynamicNotch.compactContentWidth, width.isFinite else { return nil }
        return max(0, width)
    }

    private var visibleLeadingWidth: CGFloat {
        dynamicNotch.compactContentVisible && !dynamicNotch.disableCompactLeading ? leadingContentWidth + 8 : 0
    }

    private var visibleTrailingWidth: CGFloat {
        dynamicNotch.compactContentVisible && !dynamicNotch.disableCompactTrailing ? trailingContentWidth + 8 : 0
    }

    var body: some View {
        notchContent()
            .background {
                NotchBody(
                    bandHeight: dynamicNotch.notchSize.height,
                    glassDepth: dynamicNotch.glassDepth,
                    expanded: dynamicNotch.state == .expanded,
                    settleSeconds: dynamicNotch.transitionConfiguration.scaledDuration(0.6)
                )
            }
            .mask {
                NotchShape(
                    topCornerRadius: topCornerRadius,
                    bottomCornerRadius: bottomCornerRadius
                )
                .padding(.horizontal, 0.5)
                .frame(
                    width: dynamicNotch.state != .hidden ? nil : minWidth,
                    height: dynamicNotch.state != .hidden ? nil : dynamicNotch.notchSize.height
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .offset(x: xOffset)
    }

    private func notchContent() -> some View {
        ZStack {
            compactContent()
                .fixedSize()
                .offset(x: dynamicNotch.state == .compact ? 0 : compactXOffset)
                .frame(
                    width: dynamicNotch.state == .compact ? nil : dynamicNotch.notchSize.width,
                    height: (dynamicNotch.state == .compact && dynamicNotch.isHovering && !restsAtPhysicalNotch) ? dynamicNotch.menubarHeight : dynamicNotch.notchSize.height
                )

            expandedContent()
                .fixedSize()
                .frame(
                    maxWidth: dynamicNotch.state == .expanded ? nil : 0,
                    maxHeight: dynamicNotch.state == .expanded ? nil : 0
                )
                .offset(x: dynamicNotch.state == .compact ? -compactXOffset : 0)
                .allowsHitTesting(dynamicNotch.state == .expanded)
                .accessibilityHidden(dynamicNotch.state != .expanded)
        }
        .padding(.horizontal, restsAtPhysicalNotch ? 0 : topCornerRadius)
        .fixedSize()
        .frame(minWidth: minWidth, minHeight: dynamicNotch.notchSize.height)
        .onHover(perform: dynamicNotch.updateHoverState)
    }

    func compactContent() -> some View {
        HStack(spacing: 0) {
            if dynamicNotch.state == .compact, !dynamicNotch.disableCompactLeading {
                dynamicNotch.compactLeadingContent
                    .environment(\.notchSection, .compactLeading)
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { compactLeadingWidth = $0 }
                    .safeAreaInset(edge: .leading, spacing: 0) {
                        Color.clear.frame(width: dynamicNotch.compactContentVisible ? 8 : 0)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 4) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 8) }
                    .frame(width: visibleLeadingWidth, alignment: .leading)
                    .clipped()
                    .allowsHitTesting(dynamicNotch.compactContentVisible)
                    .accessibilityHidden(!dynamicNotch.compactContentVisible)
                    .transition(.blur(intensity: 10).combined(with: .scale(x: 0, anchor: .trailing)).combined(with: .opacity))
            }

            Spacer()
                .frame(width: dynamicNotch.notchSize.width)

            if dynamicNotch.state == .compact, !dynamicNotch.disableCompactTrailing {
                dynamicNotch.compactTrailingContent
                    .environment(\.notchSection, .compactTrailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { compactTrailingWidth = $0 }
                    .safeAreaInset(edge: .trailing, spacing: 0) {
                        Color.clear.frame(width: dynamicNotch.compactContentVisible ? 8 : 0)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 4) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 8) }
                    .frame(width: visibleTrailingWidth, alignment: .trailing)
                    .clipped()
                    .allowsHitTesting(dynamicNotch.compactContentVisible)
                    .accessibilityHidden(!dynamicNotch.compactContentVisible)
                    .transition(.blur(intensity: 10).combined(with: .scale(x: 0, anchor: .leading)).combined(with: .opacity))
            }
        }
        .frame(height: dynamicNotch.notchSize.height)
        .onChange(of: dynamicNotch.disableCompactLeading) { _ in
            if dynamicNotch.disableCompactLeading {
                compactLeadingWidth = 0
            }
        }
        .onChange(of: dynamicNotch.disableCompactTrailing) { _ in
            if dynamicNotch.disableCompactTrailing {
                compactTrailingWidth = 0
            }
        }
    }

    @ViewBuilder
    func expandedContent() -> some View {
        if dynamicNotch.state == .expanded {
            HStack(spacing: 0) {
                dynamicNotch.expandedContent
                    .transition(.blur(intensity: 10).combined(with: .scale(y: 0.6, anchor: .top)).combined(with: .opacity))
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let header = dynamicNotch.expandedHeader { header(dynamicNotch.notchSize) }
                else { Color.clear.frame(height: dynamicNotch.notchSize.height) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: safeAreaInset) }
            .safeAreaInset(edge: .leading, spacing: 0) { Color.clear.frame(width: safeAreaInset) }
            .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: safeAreaInset) }
            .frame(minWidth: dynamicNotch.notchSize.width)
        }
    }
}

/// The notch's body. Solid black by default, and always through the camera
/// band, where it joins the hardware. With a glass depth, the part of an
/// expanded notch that hangs over content is one behind-window blur under a
/// black tint. Content drawn on it must be tints, never a second blur.
private struct NotchBody: View {
    let bandHeight: CGFloat
    let glassDepth: CGFloat?
    let expanded: Bool
    /// How long the blur stays mounted after collapse, so it is never removed
    /// while the shape is still closing over it.
    let settleSeconds: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var settling = false
    /// The opening/closing animation can overshoot the content frame.
    private static let overshoot: CGFloat = 50

    private var depth: CGFloat? {
        guard let glassDepth, !reduceTransparency, contrast != .increased else { return nil }
        return min(1, max(0, glassDepth))
    }

    var body: some View {
        ZStack {
            if let depth {
                // Mounted only around the expanded state: a resting notch must
                // not keep a blur alive under an opaque cover.
                if expanded || settling {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, appearance: .darkAqua)
                        .transition(.identity)
                }
                VStack(spacing: 0) {
                    Color.black.frame(height: Self.overshoot + bandHeight + 4)
                    LinearGradient(stops: Self.tint(depth), startPoint: .top, endPoint: .bottom)
                    Color.black.opacity(depth).frame(height: Self.overshoot)
                }
            }
            // Solid cover. It lifts as the notch expands, in the same transaction as the shape.
            Color.black.opacity(depth != nil && expanded ? 0 : 1)
        }
        .padding(-Self.overshoot)
        .task(id: expanded) {
            if expanded { settling = true; return }
            guard settling else { return }
            try? await Task.sleep(for: .seconds(settleSeconds))
            guard !Task.isCancelled else { return }
            settling = false
        }
    }

    /// An eased fall from solid to `depth`, so the band has no visible seam.
    private static func tint(_ depth: CGFloat) -> [Gradient.Stop] {
        [(0, 1), (0.16, 0.66), (0.42, 0.3), (0.71, 0.09), (1, 0)].map { location, weight in
            .init(color: .black.opacity(depth + (1 - depth) * weight), location: location)
        }
    }
}
