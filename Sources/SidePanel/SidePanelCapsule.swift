import AppKit
import SwiftUI

/// One compact attachment identity, shared by draft, transcript and context.
/// Preview and removal are separate controls; opening never mutates the draft.
struct SidePanelCapsule: View {
    let title: String
    let metadata: String
    let icon: String
    var imageURL: URL? = nil
    var nativeImage: NSImage? = nil
    var onOpen: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    var detail: String? = nil
    var openLabel: String? = nil
    var iconColor: NSColor? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false
    @State private var removingHovered = false

    var body: some View {
        HStack(spacing: 0) {
            if let onOpen {
                Button(action: onOpen) { identity }
                    .buttonStyle(.plain)
                    .help(detail ?? title)
                    .accessibilityLabel(openLabel ?? "Preview " + title)
            } else {
                identity.help(detail ?? title)
                    .accessibilityElement(children: .combine)
            }
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .frame(width: 25, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SidePanelCapsuleRemoveStyle())
                .background(removingHovered ? Color(nsColor: SidePanelTokens.control) : .clear)
                .onHover { removingHovered = $0 }
                .help("Remove " + title)
                .accessibilityLabel("Remove " + title)
            }
        }
        .frame(height: 30)
        .background(Color(nsColor: SidePanelTokens.surface), in: Capsule())
        .overlay(Capsule().strokeBorder(hovering ? Color(nsColor: SidePanelTokens.accent).opacity(0.4) : Color(nsColor: SidePanelTokens.border), lineWidth: 1))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.08 : 0.025), radius: hovering ? 3 : 1, y: hovering ? 2 : 1)
        .offset(y: hovering && !reduceMotion ? -1 : 0)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: SidePanelTokens.entranceDuration), value: hovering)
    }

    private var identity: some View {
        HStack(spacing: 6) {
            SidePanelCapsuleThumbnail(url: imageURL, nativeImage: nativeImage, icon: icon, color: iconColor)
                .frame(width: 18, height: 18)
            Text(title).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 148, alignment: .leading)
            if !metadata.isEmpty {
                Text(metadata).foregroundStyle(Color(nsColor: SidePanelTokens.faint))
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(Color(nsColor: SidePanelTokens.ink))
        .padding(.horizontal, 9)
        .frame(height: 28)
        .contentShape(Capsule())
    }
}

private struct SidePanelCapsuleRemoveStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
            .background(configuration.isPressed ? Color(nsColor: SidePanelTokens.control) : .clear)
    }
}

private struct SidePanelCapsuleThumbnail: View {
    let url: URL?
    let nativeImage: NSImage?
    let icon: String
    let color: NSColor?
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let resolvedImage = nativeImage ?? image {
                Image(nsImage: resolvedImage).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: icon).font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: color ?? SidePanelTokens.secondary))
            }
        }
        .frame(width: 18, height: 18)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url else { return }
            do {
                let data = try await SidePanelImageData.load(url, pixelLimit: 72)
                guard !Task.isCancelled else { return }
                image = NSImage(data: data)
            } catch { /* The identity icon remains usable when a preview expires. */ }
        }
    }
}

/// Intrinsic capsule sizes wrap as a group and stay within the panel width.
struct SidePanelPillLayout: Layout {
    var spacing: CGFloat = 6
    var trailing = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangement(width: bounds.width, subviews: subviews)
        let rowEnds = Dictionary(grouping: result.frames, by: \.minY)
            .mapValues { $0.map(\.maxX).max() ?? 0 }
        for (view, frame) in zip(subviews, result.frames) {
            let offset = trailing ? max(0, bounds.width - (rowEnds[frame.minY] ?? 0)) : 0
            view.place(at: CGPoint(x: bounds.minX + offset + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let limit = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .greatestFiniteMagnitude
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, measuredWidth: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let size = view.sizeThatFits(ProposedViewSize(width: min(ideal.width, limit), height: nil))
            if x > 0, x + size.width > limit {
                y += rowHeight + spacing; x = 0; rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            measuredWidth = max(measuredWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return (CGSize(width: measuredWidth, height: y + rowHeight), frames)
    }
}
