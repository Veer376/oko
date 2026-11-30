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
    private var safeAreaInset: CGFloat { dynamicNotch.expandedContentInset }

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

    /// Matches the non-notch pill's vertical drop: hidden sits tucked above the top edge
    /// so opening slides straight down behind the physical notch with no horizontal sweep.
    private var yOffset: CGFloat {
        dynamicNotch.state == .hidden ? -dynamicNotch.notchSize.height : 0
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
                WindowGlass(tint: .black, depth: dynamicNotch.glassDepth,
                    opaqueTop: dynamicNotch.notchSize.height + 4, appearance: .darkAqua,
                    revealed: dynamicNotch.state == .expanded, overshoot: 50,
                    settleSeconds: dynamicNotch.transitionConfiguration.scaledDuration(0.6))
            }
            .overlay { dynamicNotch.surfaceOverlay?(topCornerRadius) }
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
            .offset(x: xOffset, y: yOffset)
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
        .padding(.bottom, dynamicNotch.state == .compact ? dynamicNotch.compactBottomInset : 0)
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
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 3) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 3) }
                    .frame(width: visibleLeadingWidth, height: dynamicNotch.notchSize.height, alignment: .leading)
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
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 3) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 3) }
                    .frame(width: visibleTrailingWidth, height: dynamicNotch.notchSize.height, alignment: .trailing)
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
