import Foundation
import ImageIO
import UniformTypeIdentifiers

enum AttachmentFailure: Error, LocalizedError, Sendable, Equatable {
    case unavailable, directory, unreadable, invalidImage, storage
    var errorDescription: String? {
        switch self {
        case .unavailable: "The attachment is no longer available."
        case .directory: "Choose a file rather than a folder."
        case .unreadable: "The attachment could not be read."
        case .invalidImage: "The pasted image could not be decoded."
        case .storage: "The attachment could not be saved."
        }
    }
}

protocol AttachmentStoring: Sendable {
    func stageFile(_ source: URL, createdAt: Date) async throws -> AgentAttachment
    func stageImage(_ data: Data, createdAt: Date) async throws -> AgentAttachment
    func stageImage(_ data: Data, name: String, createdAt: Date) async throws -> AgentAttachment
    func stageContext(_ source: WindowContextSource?, invokedAt: Date, capturer: any WindowContextCapturing) async throws -> AgentAttachment
    func discard(_ id: UUID) async
    func release(_ id: UUID) async
}

extension AttachmentStoring {
    func stageImage(_ data: Data, name: String, createdAt: Date) async throws -> AgentAttachment {
        try await stageImage(data, createdAt: createdAt)
    }
    func stageContext(_ source: WindowContextSource?, invokedAt: Date, capturer: any WindowContextCapturing) async throws -> AgentAttachment {
        throw AttachmentFailure.unavailable
    }
}

/// Owns immutable copies; draft and queued leases pin their UUID directories.
actor AttachmentStore: AttachmentStoring {
    let root: URL
    static let retention: TimeInterval = 24 * 60 * 60
    private var pins: Set<UUID> = []

    init(root: URL = AgentRuntimeSettings.standard.scratch.appendingPathComponent("Attachments")) {
        self.root = root
    }

    func stageFile(_ source: URL, createdAt: Date = Date()) throws -> AgentAttachment {
        try Task.checkCancellation()
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default, resolved = source.resolvingSymlinksInPath()
        guard manager.fileExists(atPath: resolved.path) else { throw AttachmentFailure.unavailable }
        guard let attributes = try? manager.attributesOfItem(atPath: resolved.path) else { throw AttachmentFailure.unreadable }
        guard attributes[.type] as? FileAttributeType != .typeDirectory else { throw AttachmentFailure.directory }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              manager.isReadableFile(atPath: resolved.path) else { throw AttachmentFailure.unreadable }
        // Decode recognized image formats to a single PNG. The preview and localImage
        // use this exact copy; unsupported content remains an explicit file reference.
        if let imageSource = CGImageSourceCreateWithURL(resolved as CFURL, nil),
           CGImageSourceGetCount(imageSource) > 0 {
            guard let image = orientedImage(imageSource) else { throw AttachmentFailure.invalidImage }
            return try saveImage(image, name: source.lastPathComponent, createdAt: createdAt)
        }
        return try save(name: source.lastPathComponent, kind: .file, createdAt: createdAt) { destination in
            do { try manager.copyItem(at: resolved, to: destination) }
            catch { throw AttachmentFailure.storage }
        }
    }

    func stageImage(_ data: Data, createdAt: Date = Date()) throws -> AgentAttachment {
        try stageImage(data, name: "Pasted image.png", createdAt: createdAt)
    }

    func stageImage(_ data: Data, name: String, createdAt: Date = Date()) throws -> AgentAttachment {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = orientedImage(source) else { throw AttachmentFailure.invalidImage }
        return try saveImage(image, name: name, createdAt: createdAt)
    }

    func stageContext(_ source: WindowContextSource?, invokedAt: Date, capturer: any WindowContextCapturing) async throws -> AgentAttachment {
        let capture: WindowContextCapture
        do { capture = try await capturer.capture(source, invokedAt: invokedAt) }
        catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            var packet = WindowContextPacket(source: source, invokedAt: invokedAt)
            packet.axStatus = "captureFailed"; packet.screenshotStatus = "captureFailed"
            packet.warnings = ["Context acquisition failed; no prior observation substituted."]
            capture = .init(packet: packet)
        }
        try Task.checkCancellation()
        guard capture.packet.source == source else { throw AttachmentFailure.unavailable }
        return try saveBundle(name: "Context · " + (source?.application ?? "unavailable"), kind: .file,
                              createdAt: invokedAt, filename: "snapshot.json") { path in
            var packet = capture.packet
            packet.snapshotPath = path.path
            packet.nodesPath = path.deletingLastPathComponent().appendingPathComponent("nodes.json").path
            packet.screenshotPath = nil
            if let image = capture.image {
                let imageURL = path.deletingLastPathComponent().appendingPathComponent("window.png")
                try image.png.write(to: imageURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: imageURL.path)
                packet.screenshotPath = imageURL.path
                packet.screenshotStatus = "captured"; packet.imageWidth = image.width; packet.imageHeight = image.height
                packet.imageCapturedAt = WindowContextPacket.timestamp(image.capturedAt)
            }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(packet.json).write(to: path, options: .atomic)
            let diagnostics = path.deletingLastPathComponent().appendingPathComponent("diagnostics.json")
            try encoder.encode(packet).write(to: diagnostics, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: diagnostics.path)
            let nodes = path.deletingLastPathComponent().appendingPathComponent("nodes.json")
            try encoder.encode(capture.nodes).write(to: nodes, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: nodes.path)
            return packet
        }
    }

    private func orientedImage(_ source: CGImageSource) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width.intValue, height.intValue)
        ] as CFDictionary)
    }

    private func saveImage(_ image: CGImage, name: String, createdAt: Date) throws -> AgentAttachment {
        try save(name: name, kind: .image, createdAt: createdAt) { destination in
            guard let encoder = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw AttachmentFailure.storage
            }
            CGImageDestinationAddImage(encoder, image, nil)
            guard CGImageDestinationFinalize(encoder) else { throw AttachmentFailure.storage }
        }
    }

    private func save(name: String, kind: AgentAttachment.Kind, createdAt: Date,
                      write: (URL) throws -> Void) throws -> AgentAttachment {
        let suffix = (name as NSString).pathExtension
        let filename = kind == .image ? "image.png" : "file" + (suffix.isEmpty || suffix.utf8.count > 32 ? "" : "." + suffix)
        return try saveBundle(name: name, kind: kind, createdAt: createdAt, filename: filename) { path in
            try write(path); return nil
        }
    }

    private func saveBundle(name: String, kind: AgentAttachment.Kind, createdAt: Date, filename: String,
                            write: (URL) throws -> WindowContextPacket?) throws -> AgentAttachment {
        try Task.checkCancellation()
        let manager = FileManager.default, id = UUID()
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        prune(now: createdAt)
        let directory = root.appendingPathComponent(id.uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let path = directory.appendingPathComponent(filename)
            let packet = try write(path)
            try Task.checkCancellation()
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
            let attachment = AgentAttachment(id: id, name: name, path: path.path, kind: kind, createdAt: createdAt, context: packet)
            let manifest = directory.appendingPathComponent("manifest.json")
            try JSONEncoder().encode(attachment).write(to: manifest, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
            pins.insert(id)
            if let packet {
                let byteCount = AgentAttachment.inputItems([attachment]).compactMap { $0["text"].string }.reduce(0) { $0 + $1.utf8.count }
                var context = DiagnosticStore.shared.context(); context.sceneID = id
                DiagnosticStore.shared.emit("contextAttachmentStored", subsystem: .scene, context: context,
                                            details: .init(durationMS: packet.durationMS, byteCount: byteCount))
            }
            return attachment
        } catch { try? manager.removeItem(at: directory); throw error }
    }

    func discard(_ id: UUID) {
        pins.remove(id)
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString))
    }
    func release(_ id: UUID) { pins.remove(id) }
    func prune(now: Date = Date()) {
        let manager = FileManager.default
        guard let directories = try? manager.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return }
        for directory in directories {
            guard let id = UUID(uuidString: directory.lastPathComponent), !pins.contains(id),
                  let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
                  let attachment = try? JSONDecoder().decode(AgentAttachment.self, from: data), attachment.id == id,
                  now.timeIntervalSince(attachment.createdAt) > Self.retention else { continue }
            try? manager.removeItem(at: directory)
        }
    }
}

/// A single draft/submission owns this resource until discarded or retained.
@MainActor
final class AttachmentLease {
    let attachment: AgentAttachment
    private let store: any AttachmentStoring
    private enum Disposition { case owned, discarded, retained }
    private var disposition = Disposition.owned
    init(attachment: AgentAttachment, store: any AttachmentStoring) {
        self.attachment = attachment; self.store = store
    }
    func discard() {
        guard disposition == .owned else { return }
        disposition = .discarded
        let store = store, id = attachment.id
        Task { await store.discard(id) }
    }
    func retainForHistory() {
        guard disposition == .owned else { return }
        disposition = .retained
        let store = store, id = attachment.id
        Task { await store.release(id) }
    }
    deinit {
        guard disposition == .owned else { return }
        let store = store, id = attachment.id
        Task { await store.discard(id) }
    }
}
