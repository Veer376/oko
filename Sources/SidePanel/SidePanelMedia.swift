import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import MarkdownUI
import AVKit

struct SidePanelPreview: Identifiable, Sendable {
    let path: String
    let title: String
    let isImage: Bool
    var context: WindowContextPacket? = nil
    var id: String { path }
    var url: URL {
        if let url = URL(string: path), ["https", "http", "file"].contains(url.scheme ?? "") { return url }
        return URL(fileURLWithPath: path)
    }
    var isVideo: Bool { SidePanelVideoData.isVideo(url) }
}

enum SidePanelImageData {
    static let maximumBytes = 32 * 1024 * 1024
    static func load(_ url: URL, pixelLimit: Int = 1400) async throws -> Data {
        let bytes: Data
        if url.isFileURL {
            bytes = try await Task.detached {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
                return try Data(contentsOf: url)
            }.value
        } else if url.scheme == "https" || url.scheme == "http" {
            let (stream, response) = try await URLSession.shared.bytes(from: url)
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  response.expectedContentLength <= Int64(maximumBytes) else {
                throw URLError(.badServerResponse)
            }
            var data = Data()
            for try await byte in stream {
                guard data.count < maximumBytes else { throw CocoaError(.fileReadTooLarge) }
                data.append(byte)
            }
            bytes = data
        } else { throw URLError(.unsupportedURL) }
        try Task.checkCancellation()
        return try await Task.detached {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixelLimit
                  ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw URLError(.cannotDecodeContentData)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw URLError(.cannotDecodeContentData) }
            return data as Data
        }.value
    }
}

struct SidePanelImageView: View {
    let url: URL
    var thumbnail = true
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else if failed {
                Label("Image unavailable", systemImage: "photo.badge.exclamationmark")
                    .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                    .frame(maxWidth: .infinity, minHeight: SidePanelTokens.thumbnailHeight)
            } else {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: SidePanelTokens.thumbnailHeight)
            }
        }
        .task(id: url) {
            image = nil; failed = false
            do {
                let data = try await SidePanelImageData.load(url, pixelLimit: thumbnail ? 800 : 2400)
                guard !Task.isCancelled else { return }
                image = NSImage(data: data)
                failed = image == nil
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct SidePanelAttachmentCard: View {
    let attachment: CodexAttachment
    var onPreview: @MainActor (SidePanelPreview) -> Void
    var onRemove: (() -> Void)?
    var onAccessibility: (() -> Void)? = nil
    @State private var expanded = false
    private var available: Bool { FileManager.default.fileExists(atPath: attachment.path) }
    var body: some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
            HStack(spacing: SidePanelTokens.smallGap) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: SidePanelTokens.smallGap) {
                        if attachment.kind == .image, available {
                            SidePanelImageView(url: URL(fileURLWithPath: attachment.path))
                                .frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize).clipped()
                        } else { Image(systemName: attachment.kind == .image ? "photo" : "doc") }
                        Text(attachment.name).font(SidePanelTokens.label).lineLimit(1)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(SidePanelTokens.caption)
                    }
                }.buttonStyle(CompanionIconButtonStyle()).help("Attachment details").accessibilityLabel("Attachment details: \(attachment.name)")
                if let onRemove {
                    Button(action: onRemove) { Image(systemName: "xmark") }
                        .buttonStyle(CompanionIconButtonStyle()).help("Remove attachment").accessibilityLabel("Remove attachment: \(attachment.name)")
                }
            }
            if expanded {
                Text(!available ? "Preview expired/unavailable" : attachment.context?.summary ?? (attachment.kind == .image ? "Image · attached pixels" : "File · path reference"))
                    .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                if attachment.context?.axStatus == "permissionDenied", let onAccessibility {
                    Button("Accessibility settings…", action: onAccessibility)
                }
                Text(attachment.createdAt.formatted(date: .abbreviated, time: .shortened)).font(SidePanelTokens.caption)
                Button { onPreview(.init(path: attachment.path, title: attachment.name, isImage: attachment.kind == .image, context: attachment.context)) }
                    label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(CompanionIconButtonStyle()).help("Open preview").accessibilityLabel("Open attachment preview").disabled(!available && attachment.context == nil)
            }
        }
        .padding(SidePanelTokens.smallGap)
        .background(Color(nsColor: SidePanelTokens.surface), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius).stroke(Color(nsColor: SidePanelTokens.line)))
    }
}

struct SidePanelSceneCard: View {
    let scene: SceneEvidence
    let onPreview: @MainActor (SidePanelPreview) -> Void
    var onRefresh: (() -> Void)?
    var onRemove: (() -> Void)?
    var onAllow: (() -> Void)?
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
            switch scene {
            case .captured(let snapshot):
                DisclosureGroup(isExpanded: $expanded) {
                    Button {
                        onPreview(.init(path: snapshot.imagePath, title: snapshot.target.title, isImage: true))
                    } label: { HStack(spacing: SidePanelTokens.gap) {
                        SidePanelImageView(url: URL(fileURLWithPath: snapshot.imagePath))
                            .frame(width: SidePanelTokens.thumbnailHeight, height: SidePanelTokens.thumbnailHeight)
                        VStack(alignment: .leading, spacing: SidePanelTokens.smallGap) {
                            Text(snapshot.target.application).font(SidePanelTokens.label)
                            Text(snapshot.target.title).font(SidePanelTokens.caption).lineLimit(2)
                            Text("Captured " + snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                            Text("\(snapshot.imageWidth) × \(snapshot.imageHeight) · snapshot")
                                .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                        }
                        Spacer(minLength: 0)
                    } }.buttonStyle(CompanionIconButtonStyle()).accessibilityLabel("Preview captured window: \(snapshot.target.application), \(snapshot.target.title)")
                } label: {
                    HStack(spacing: SidePanelTokens.smallGap) {
                        SidePanelImageView(url: URL(fileURLWithPath: snapshot.imagePath))
                            .frame(width: SidePanelTokens.controlSize, height: SidePanelTokens.controlSize).clipped()
                        Text(snapshot.target.application).font(SidePanelTokens.label).lineLimit(1)
                    }
                }
            case .unavailable(_, _, _, let reason):
                Label(reason.message, systemImage: "macwindow.badge.plus")
                    .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.secondary))
                if reason == .permissionDenied, let onAllow {
                    Button("Allow Screen Recording…", action: onAllow).font(SidePanelTokens.caption)
                }
            }
            if onRefresh != nil || onRemove != nil {
                HStack(spacing: SidePanelTokens.gap) {
                    if let onRefresh { Button(action: onRefresh) { Image(systemName: "arrow.clockwise") }.buttonStyle(CompanionIconButtonStyle()).help("Refresh window context").accessibilityLabel("Refresh window context") }
                    if let onRemove { Button(action: onRemove) { Image(systemName: "xmark") }.buttonStyle(CompanionIconButtonStyle()).help("Remove window context").accessibilityLabel("Remove window context") }
                }.font(SidePanelTokens.caption).buttonStyle(CompanionIconButtonStyle())
            }
        }
        .padding(SidePanelTokens.smallGap)
        .background(Color(nsColor: SidePanelTokens.tint), in: RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: SidePanelTokens.cardRadius).stroke(Color(nsColor: SidePanelTokens.line)))
    }
}

struct SidePanelPreviewView: View {
    let preview: SidePanelPreview
    let onClose: () -> Void
    private var available: Bool { !preview.url.isFileURL || FileManager.default.fileExists(atPath: preview.url.path) }
    private var size: CGSize {
        let screen = NSApp.keyWindow?.screen?.visibleFrame.size ?? NSScreen.main?.visibleFrame.size ?? SidePanelTokens.previewSize
        return CGSize(width: min(SidePanelTokens.previewSize.width, screen.width - SidePanelTokens.screenInset * 2),
                      height: min(SidePanelTokens.previewSize.height, screen.height - SidePanelTokens.screenInset * 2))
    }
    var body: some View {
        VStack(spacing: SidePanelTokens.gap) {
            HStack {
                Text(preview.title).font(SidePanelTokens.label).lineLimit(1)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }.buttonStyle(CompanionIconButtonStyle()).help("Close preview").accessibilityLabel("Close preview")
            }
            if let context = preview.context {
                ScrollView {
                    VStack(alignment: .leading, spacing: SidePanelTokens.gap) {
                        if !available { Text("Saved artifacts are unavailable or expired; the historical context below remains attached.").font(SidePanelTokens.caption) }
                        Text(context.prettyJSON).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if let path = context.screenshotPath, FileManager.default.fileExists(atPath: path) {
                            SidePanelImageView(url: URL(fileURLWithPath: path), thumbnail: false)
                        }
                    }
                }
            } else if preview.isVideo {
                SidePanelVideoView(url: preview.url).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if preview.isImage {
                SidePanelImageView(url: preview.url, thumbnail: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: preview.path))
                Text(available ? "Attached as a file path reference" : "File unavailable · missing or expired")
                    .font(SidePanelTokens.body)
                Text(preview.title).font(SidePanelTokens.caption).textSelection(.enabled)
                Button { NSWorkspace.shared.open(preview.url) } label: { Image(systemName: "arrow.up.forward") }
                    .buttonStyle(CompanionIconButtonStyle()).help("Open file").accessibilityLabel("Open file").disabled(!available)
                Spacer()
            }
            if preview.url.isFileURL {
                Button { NSWorkspace.shared.activateFileViewerSelecting([preview.url]) } label: { Image(systemName: "folder") }
                    .buttonStyle(CompanionIconButtonStyle()).help("Reveal in Finder").accessibilityLabel("Reveal in Finder").disabled(!available)
            }
        }
        .padding(SidePanelTokens.inset)
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: SidePanelTokens.canvas)).foregroundStyle(Color(nsColor: SidePanelTokens.ink))
    }
}

struct SidePanelMarkdownImageProvider: ImageProvider {
    let onPreview: @MainActor (SidePanelPreview) -> Void
    func makeImage(url: URL?) -> some View {
        SidePanelMarkdownBlock { if let url {
            if let formula = MarkdownFormula(url: url) {
                MarkdownEquationView(formula: formula)
            } else if SidePanelVideoData.isVideo(url) {
                SidePanelVideoView(url: url).frame(maxWidth: .infinity)
            } else {
                SidePanelImageView(url: url)
                    .frame(maxWidth: .infinity)
                    .onTapGesture {
                        onPreview(.init(path: url.isFileURL ? url.path : url.absoluteString, title: url.lastPathComponent, isImage: true))
                    }
            }
        } else { Text("Image unavailable").font(SidePanelTokens.caption) } }
    }
}

struct SidePanelInlineImageProvider: InlineImageProvider {
    func image(with url: URL, label: String) async throws -> Image {
        if let formula = MarkdownFormula(url: url) {
            return try await MainActor.run {
                try Task.checkCancellation()
                guard let image = MathRendering.image(for: formula) else { throw URLError(.cannotDecodeContentData) }
                return Image(nsImage: image).renderingMode(.template)
            }
        }
        let data = try await SidePanelImageData.load(url, pixelLimit: 800)
        try Task.checkCancellation()
        return try await MainActor.run {
            guard let image = NSImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            image.accessibilityDescription = label
            return Image(nsImage: image)
        }
    }
}


enum SidePanelVideoData {
    static func isVideo(_ url: URL) -> Bool {
        guard ["file", "https", "http"].contains(url.scheme ?? "") else { return false }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }
}

/// Construct no AVPlayer until the user presses Play. Leaving its view pauses it.
@MainActor
final class SidePanelVideoPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    private var task: Task<Void, Never>?
    private var observation: NSKeyValueObservation?
    private var generation = UUID()
    func play(_ url: URL) {
        stop(); loading = true
        let currentGeneration = generation
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let asset = AVURLAsset(url: url)
                guard try await asset.load(.isPlayable) else { throw URLError(.cannotDecodeContentData) }
                guard !Task.isCancelled, let self, self.generation == currentGeneration else { return }
                let item = AVPlayerItem(asset: asset), player = AVPlayer(playerItem: item)
                self.observation = item.observe(\.status, options: [.initial, .new]) { [weak self] _, change in
                    // KVO may run outside the main actor. Transfer only the status
                    // value; never send the native player item across executors.
                    let failed = change.newValue?.rawValue == AVPlayerItem.Status.failed.rawValue
                    guard failed else { return }
                    Task { @MainActor [weak self] in self?.publishFailure(generation: currentGeneration) }
                }
                self.player = player; self.loading = false; self.task = nil
                player.play()
            } catch {
                guard !Task.isCancelled else { return }
                self?.publishFailure(generation: currentGeneration)
            }
        }
    }
    private func publishFailure(generation: UUID) {
        guard self.generation == generation else { return }
        task = nil; observation?.invalidate(); observation = nil
        player?.pause(); player = nil; loading = false; failed = true
    }
    func stop() {
        generation = UUID()
        task?.cancel(); task = nil; observation?.invalidate(); observation = nil
        player?.pause(); player = nil; loading = false; failed = false
    }
    deinit { task?.cancel() }
}

struct SidePanelVideoView: View {
    let url: URL
    @StateObject private var playback = SidePanelVideoPlayback()
    var body: some View {
        Group {
            if let player = playback.player {
                VideoPlayer(player: player).frame(minHeight: SidePanelTokens.thumbnailHeight * 2)
            } else if playback.loading {
                ProgressView().controlSize(.small).frame(minHeight: SidePanelTokens.thumbnailHeight)
            } else {
                VStack(spacing: SidePanelTokens.smallGap) {
                    if playback.failed {
                        Label("Video playback unavailable", systemImage: "exclamationmark.triangle")
                            .font(SidePanelTokens.caption).foregroundStyle(Color(nsColor: SidePanelTokens.warning))
                    }
                    Button { playback.play(url) } label: { Label(url.lastPathComponent, systemImage: "play.circle") }
                        .buttonStyle(CompanionIconButtonStyle()).font(SidePanelTokens.label).help("Play video").accessibilityLabel("Play video: \(url.lastPathComponent)")
                }.frame(minHeight: SidePanelTokens.thumbnailHeight)
            }
        }
        .onChange(of: url) { _, _ in playback.stop() }
        .onDisappear { playback.stop() }
    }
}
