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
    private var available: Bool { FileManager.default.fileExists(atPath: attachment.path) }
    private var metadata: String {
        if attachment.context?.axStatus == "permissionDenied" { return "Access required" }
        if !available { return "Unavailable" }
        if attachment.context != nil { return "Context" }
        let extensionName = URL(fileURLWithPath: attachment.path).pathExtension.uppercased()
        return extensionName.isEmpty ? (attachment.kind == .image ? "Image" : "File") : extensionName
    }
    private var detail: String {
        let status = !available ? "Preview expired/unavailable" : attachment.context?.summary ?? (attachment.kind == .image ? "Image · attached pixels" : "File · path reference")
        return attachment.name + "\n" + status + "\n" + attachment.createdAt.formatted(date: .abbreviated, time: .shortened)
    }
    var body: some View {
        SidePanelCapsule(title: attachment.name, metadata: metadata,
            icon: attachment.context != nil ? "macwindow" : attachment.kind == .image ? "photo" : "doc.text",
            imageURL: attachment.kind == .image && available ? URL(fileURLWithPath: attachment.path) : nil,
            onOpen: available || attachment.context != nil ? {
                onPreview(.init(path: attachment.path, title: attachment.name, isImage: attachment.kind == .image, context: attachment.context))
            } : nil,
            onRemove: onRemove, detail: detail)
        .contextMenu {
            if attachment.context?.axStatus == "permissionDenied", let onAccessibility {
                Button("Accessibility settings…", systemImage: "hand.raised", action: onAccessibility)
            }
        }
    }
}

struct SidePanelSceneCard: View {
    let scene: SceneEvidence
    let onPreview: @MainActor (SidePanelPreview) -> Void
    var onRefresh: (() -> Void)?
    var onRemove: (() -> Void)?
    var onAllow: (() -> Void)?
    var body: some View {
        Group {
            switch scene {
            case .captured(let snapshot):
                SidePanelCapsule(title: snapshot.target.application, metadata: "Context", icon: "macwindow",
                    imageURL: URL(fileURLWithPath: snapshot.imagePath),
                    onOpen: { onPreview(.init(path: snapshot.imagePath, title: snapshot.target.title, isImage: true)) },
                    onRemove: onRemove,
                    detail: snapshot.target.application + " · " + snapshot.target.title + "\nCaptured " + snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened) + "\n\(snapshot.imageWidth) × \(snapshot.imageHeight) · snapshot",
                    openLabel: "Preview captured window: \(snapshot.target.application), \(snapshot.target.title)")
            case .unavailable(_, _, let target, let reason):
                SidePanelCapsule(title: target?.application ?? "Window context",
                    metadata: reason == .permissionDenied ? "Access required" : "Unavailable", icon: "macwindow",
                    onOpen: reason == .permissionDenied ? onAllow : nil,
                    onRemove: onRemove, detail: reason.message,
                    openLabel: reason == .permissionDenied ? "Allow Screen Recording for window context" : nil)
            }
        }
        .contextMenu {
            if case .unavailable(_, _, _, .permissionDenied) = scene, let onAllow {
                Button("Allow Screen Recording…", systemImage: "hand.raised", action: onAllow)
            }
            if let onRefresh { Button("Refresh window context", systemImage: "arrow.clockwise", action: onRefresh) }
        }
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
