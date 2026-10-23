import Foundation
import CoreGraphics

/// Window coordinates are global Core Graphics points (top-left origin).
struct SceneTarget: Codable, Equatable, Sendable {
    let processID: Int32
    let processLaunchedAt: Date
    let bundleID: String
    let application: String
    let windowID: UInt32
    let title: String
    let bounds: CGRect
}

enum SceneCaptureFailure: String, Codable, Error, Sendable {
    case disabled, permissionDenied, noWindow, targetChanged, captureFailed, timedOut, cancelled, storageFailed
    var diagnosticCode: Int {
        switch self {
        case .disabled: 0
        case .permissionDenied: 1
        case .noWindow: 2
        case .targetChanged: 3
        case .captureFailed: 4
        case .timedOut: 5
        case .cancelled: 6
        case .storageFailed: 7
        }
    }
    var message: String {
        switch self {
        case .disabled: "Window context is off"
        case .permissionDenied: "Window context unavailable: allow Screen Recording"
        case .noWindow: "Window context unavailable: no visible external window"
        case .targetChanged: "Window context unavailable: the original window changed or closed"
        case .captureFailed: "Window context unavailable: screenshot capture failed"
        case .timedOut: "Window context unavailable: capture timed out"
        case .cancelled: "Window capture cancelled"
        case .storageFailed: "Window context unavailable: screenshot could not be saved"
        }
    }
}

struct SceneImage: Sendable {
    let png: Data
    let width: Int
    let height: Int
    let capturedAt: Date
}

struct SceneSnapshot: Codable, Equatable, Sendable {
    let id: UUID
    let invokedAt: Date
    let capturedAt: Date
    let target: SceneTarget
    let imageWidth: Int
    let imageHeight: Int
    let imagePath: String
}

enum SceneEvidence: Equatable, Sendable, Identifiable {
    case captured(SceneSnapshot)
    case unavailable(id: UUID, invokedAt: Date, target: SceneTarget?, reason: SceneCaptureFailure)

    var id: UUID {
        switch self { case .captured(let snapshot): snapshot.id; case .unavailable(let id, _, _, _): id }
    }

    var summary: String {
        switch self {
        case .captured(let scene): "Attached window: \(scene.target.application) · \(scene.target.title)"
        case .unavailable(_, _, _, let reason): reason.message
        }
    }
    /// Metadata is evidence, not instructions. Paths are separate image inputs.
    var inputItems: [CodexJSON] {
        var metadata: [String: CodexJSON] = ["kind": .string("window_scene"),
            "coordinateSpace": .string("image pixels, top-left origin"), "live": .bool(false)]
        let id: UUID, invoked: Date, target: SceneTarget?
        switch self {
        case .captured(let scene):
            id = scene.id; invoked = scene.invokedAt; target = scene.target
            metadata["status"] = .string("captured")
            metadata["capturedAt"] = .string(scene.capturedAt.ISO8601Format())
            metadata["imageWidth"] = .integer(scene.imageWidth)
            metadata["imageHeight"] = .integer(scene.imageHeight)
        case .unavailable(let sceneID, let date, let selected, let reason):
            id = sceneID; invoked = date; target = selected
            metadata["status"] = .string("unavailable"); metadata["reason"] = .string(reason.rawValue)
        }
        metadata["sceneID"] = .string(id.uuidString)
        metadata["invokedAt"] = .string(invoked.ISO8601Format())
        if let target {
            metadata["application"] = .string(target.application)
            metadata["bundleID"] = .string(target.bundleID)
            metadata["windowID"] = .integer(Int(target.windowID))
            metadata["windowTitle"] = .string(target.title)
            metadata["windowBounds"] = .array([target.bounds.minX, target.bounds.minY,
                target.bounds.width, target.bounds.height].map { .number(Double($0)) })
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(CodexJSON.object(metadata))) ?? Data()
        var items: [CodexJSON] = [.object(["type": .string("text"),
            "text": .string("Captured window context metadata:\n" + String(decoding: data, as: UTF8.self))])]
        if case .captured(let scene) = self {
            items.append(.object(["type": .string("localImage"), "path": .string(scene.imagePath)]))
        }
        return items
    }
}

protocol WindowScreenshotCapturing: Sendable {
    func capture(_ target: SceneTarget) async throws -> SceneImage
}

/// Owns only this feature's UUID directories. Active/queued artifacts are pinned.
actor SceneArtifactStore {
    let root: URL
    private var pinned: Set<UUID> = []
    static let retention: TimeInterval = 24 * 60 * 60
    init(root: URL = CodexRuntimeSettings.standard.scratch.appendingPathComponent("Scenes")) { self.root = root }

    func save(id: UUID, invokedAt: Date, target: SceneTarget, image: SceneImage) throws -> SceneSnapshot {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        prune()
        let directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        do {
            let path = directory.appendingPathComponent("window.png")
            try image.png.write(to: path, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
            let snapshot = SceneSnapshot(id: id, invokedAt: invokedAt, capturedAt: image.capturedAt,
                target: target, imageWidth: image.width, imageHeight: image.height, imagePath: path.path)
            let manifest = directory.appendingPathComponent("manifest.json")
            try JSONEncoder().encode(snapshot).write(to: manifest, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
            pinned.insert(id)
            return snapshot
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
    func discard(_ id: UUID) {
        pinned.remove(id)
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString))
    }
    func release(_ id: UUID) { pinned.remove(id) }
    func prune(now: Date = Date()) {
        let manager = FileManager.default
        guard let directories = try? manager.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]) else { return }
        for directory in directories {
            guard let id = UUID(uuidString: directory.lastPathComponent), !pinned.contains(id),
                  let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let created = values.creationDate, now.timeIntervalSince(created) > Self.retention else { continue }
            try? manager.removeItem(at: directory)
        }
    }
}

/// One invocation owns one capture task. The same lease moves into its queued turn.
@MainActor
final class SceneCaptureLease {
    let id: UUID
    let target: SceneTarget?
    private let task: Task<SceneEvidence, Never>
    private let store: SceneArtifactStore
    private enum Disposition { case owned, retained, discarded }
    private var disposition = Disposition.owned

    init(target: Result<SceneTarget, SceneCaptureFailure>, capturer: any WindowScreenshotCapturing,
         store: SceneArtifactStore, invokedAt: Date = Date(),
         diagnostics: DiagnosticStore? = nil,
         onReady: @escaping @MainActor (UUID, SceneEvidence) -> Void = { _, _ in }) {
        let id = UUID(); self.id = id; self.target = try? target.get(); self.store = store
        var context = diagnostics?.context(); context?.sceneID = id
        let diagnosticContext = context
        diagnostics?.emit("sceneCaptureStarted", subsystem: .scene, context: diagnosticContext, details: .init(outcome: .started))
        task = Task {
            let result: SceneEvidence
            switch target {
            case .failure(let reason): result = .unavailable(id: id, invokedAt: invokedAt, target: nil, reason: reason)
            case .success(let selected):
                do {
                    let image = try await capturer.capture(selected)
                    try Task.checkCancellation()
                    let snapshot: SceneSnapshot
                    do { snapshot = try await store.save(id: id, invokedAt: invokedAt, target: selected, image: image) }
                    catch is CancellationError { throw CancellationError() }
                    catch { throw SceneCaptureFailure.storageFailed }
                    guard !Task.isCancelled else { await store.discard(id); throw CancellationError() }
                    result = .captured(snapshot)
                } catch {
                    result = .unavailable(id: id, invokedAt: invokedAt, target: selected,
                        reason: Task.isCancelled ? .cancelled : (error as? SceneCaptureFailure ?? .captureFailed))
                }
            }
            let outcome: DiagnosticOutcome, code: Int?
            switch result {
            case .captured: outcome = .completed; code = nil
            case .unavailable(_, _, _, let reason):
                switch reason {
                case .cancelled: outcome = .cancelled
                case .timedOut: outcome = .timedOut
                case .disabled, .permissionDenied: outcome = .rejected
                default: outcome = .failed
                }
                code = reason.diagnosticCode
            }
            diagnostics?.emit("sceneCaptureEnded", subsystem: .scene, context: diagnosticContext,
                details: .init(outcome: outcome, code: code, durationMS: Int(Date().timeIntervalSince(invokedAt) * 1000)))
            if !Task.isCancelled { onReady(id, result) }
            return result
        }
    }
    func resolve() async -> SceneEvidence { await task.value }
    func discard() {
        guard disposition == .owned else { return }
        disposition = .discarded; task.cancel()
        let task = task, store = store, id = id
        Task { _ = await task.value; await store.discard(id) }
    }
    func retainForHistory(cancelPendingCapture: Bool = false) {
        guard disposition == .owned else { return }
        if cancelPendingCapture { task.cancel() }
        disposition = .retained
        let task = task, store = store, id = id
        Task { _ = await task.value; await store.release(id) }
    }
    deinit {
        guard disposition == .owned else { return }
        task.cancel()
        let task = task, store = store, id = id
        Task { _ = await task.value; await store.discard(id) }
    }
}

/// A final transcript can take only the scene belonging to its recording.
@MainActor
final class RecordingSceneBinding {
    struct Request {
        let recordingID: UUID
        let scene: SceneCaptureLease
        let trace: InteractionTraceSession?
    }
    private var request: Request?
    func bind(_ id: UUID, scene: SceneCaptureLease, trace: InteractionTraceSession?) {
        cancel(); request = .init(recordingID: id, scene: scene, trace: trace)
    }
    func take(_ id: UUID) -> Request? {
        guard request?.recordingID == id else { return nil }
        defer { request = nil }
        return request
    }
    func cancel() { request?.scene.discard(); request = nil }
}
