import CryptoKit
import Foundation
import OSLog

enum VoiceModelProgress: Equatable, Sendable {
    case checking(VoiceModel)
    case downloading(VoiceModel, bytes: Int64, total: Int64)
    case preparing(VoiceModel)
    case ready

    /// Byte counts cover both packs. Worker readiness occupies the final tenth.
    var fraction: Double? {
        switch self {
        case .checking: nil
        case .downloading(_, let bytes, let total): total > 0 ? 0.9 * min(1, max(0, Double(bytes) / Double(total))) : 0
        case .preparing(.parakeet): 0.9
        case .preparing(.phonon): 0.95
        case .ready: 1
        }
    }

    var message: String {
        switch self {
        case .checking(let model): "Checking files for \(model.purpose)…"
        case .downloading(let model, _, _): "Downloading files for \(model.purpose)…"
        case .preparing(let model): "Preparing \(model.purpose)…"
        case .ready: "Voice is ready."
        }
    }
}

/// The setup flow is the only writer of model data. Inference opens a pack
/// only after its checked worker has exited and a receipt has been committed.
actor VoiceModelInstaller {
    typealias Fetch = @Sendable (URL, @escaping @Sendable (Int64) -> Void) async throws -> URL
    private let paths: VoiceModelPaths
    private let fetch: Fetch?
    private var installing = false
    private static let log = Logger(subsystem: "app.oko", category: "VoiceModelSetup")

    init(paths: VoiceModelPaths = .bundled, fetch: Fetch? = nil) {
        self.paths = paths
        self.fetch = fetch
    }

    func prepare(progress: @escaping @Sendable (VoiceModelProgress) -> Void) async throws {
        guard !installing else { throw VoiceModelError.busy }
        installing = true
        defer { installing = false }
        let packs = try paths.manifest().packs
        let commands = try packs.map { try paths.invocation(for: $0, checking: true) }
        do {
            try await installFiles(packs, progress: progress)
            // Download every pack before warming either worker. Presentation
            // can now truthfully show one download followed by preparation.
            for (pack, command) in zip(packs, commands) {
                try Task.checkCancellation()
                progress(.preparing(pack.id))
                do { try await Self.checkWorker(command, model: pack.id) }
                catch {
                    try? FileManager.default.removeItem(at: paths.receipt(for: pack))
                    throw error
                }
                try Task.checkCancellation()
                try JSONEncoder().encode(pack).write(to: paths.receipt(for: pack), options: .atomic)
            }
            progress(.ready)
        } catch is CancellationError { throw CancellationError() }
        catch let error as VoiceModelError { throw error }
        catch { throw VoiceModelError.storage }
    }

    private struct Plan {
        let pack: VoiceModelManifest.Pack
        let staging: URL
        let downloads: [VoiceModelManifest.Asset]
    }

    private func installFiles(_ packs: [VoiceModelManifest.Pack],
                              progress: @escaping @Sendable (VoiceModelProgress) -> Void) async throws {
        let files = FileManager.default
        let total = packs.reduce(Int64(0)) { $0 + $1.bytes }
        var plans: [Plan] = []
        for pack in packs {
            try Task.checkCancellation()
            progress(.checking(pack.id))
            let directory = paths.directory(for: pack)
            let verifiedPaths = try Set(pack.files.filter { try verified($0, in: directory) }.map(\.path))
            guard verifiedPaths.count != pack.files.count else { continue }
            try? files.removeItem(at: paths.receipt(for: pack))
            let staging = directory.appendingPathExtension("partial")
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            var downloads: [VoiceModelManifest.Asset] = []
            for asset in pack.files {
                try Task.checkCancellation()
                if try verified(asset, in: staging) { continue }
                let destination = asset.file(in: staging)
                if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
                if verifiedPaths.contains(asset.path) {
                    try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try files.moveItem(at: asset.file(in: directory), to: destination)
                } else {
                    downloads.append(asset)
                }
            }
            plans.append(.init(pack: pack, staging: staging, downloads: downloads))
        }
        let needed = plans.reduce(Int64(0)) { sum, plan in
            sum + plan.downloads.reduce(Int64(0)) { $0 + $1.bytes - VoiceModelDownload.savedBytes(at: $1.file(in: plan.staging).appendingPathExtension("download"), expected: $1.bytes) }
        }
        if let staging = plans.first?.staging, needed > 0,
           let available = try staging.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           Int64(available) < needed { throw VoiceModelError.notEnoughSpace(needed - Int64(available)) }
        var completed = total - plans.reduce(Int64(0)) { $0 + $1.downloads.reduce(Int64(0)) { $0 + $1.bytes } }
        for plan in plans {
            for asset in plan.downloads {
                try Task.checkCancellation()
                let destination = asset.file(in: plan.staging)
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let prior = completed
                let model = plan.pack.id
                let report: @Sendable (Int64) -> Void = { count in
                    progress(.downloading(model, bytes: prior + min(max(0, count), asset.bytes), total: total))
                }
                let temp: URL
                do {
                    let url = plan.pack.remoteURL(for: asset)
                    if let fetch { temp = try await fetch(url, report) }
                    else {
                        temp = try await VoiceModelDownload.download(url, to: destination.appendingPathExtension("download"),
                                                                     bytes: asset.bytes, progress: report)
                    }
                } catch let error as VoiceModelError {
                    try Task.checkCancellation()
                    throw error
                } catch let error as URLError where [.cannotCreateFile, .cannotWriteToFile].contains(error.code) {
                    try Task.checkCancellation()
                    throw VoiceModelError.storage
                } catch {
                    try Task.checkCancellation()
                    throw VoiceModelError.download
                }
                // Production prefixes survive cancellation. Injected test
                // fetches retain the old temporary-file ownership contract.
                defer { if fetch != nil { try? files.removeItem(at: temp) } }
                try Task.checkCancellation()
                try files.moveItem(at: temp, to: destination)
                guard try verified(asset, in: plan.staging) else {
                    try files.removeItem(at: destination)
                    throw VoiceModelError.integrity
                }
                completed += asset.bytes
            }
            try Task.checkCancellation()
            let directory = paths.directory(for: plan.pack)
            if files.fileExists(atPath: directory.path) { try files.removeItem(at: directory) }
            try files.moveItem(at: plan.staging, to: directory)
        }
    }

    private func verified(_ asset: VoiceModelManifest.Asset, in directory: URL) throws -> Bool {
        guard asset.hasExpectedSize(in: directory) else { return false }
        let input = try FileHandle(forReadingFrom: asset.file(in: directory))
        defer { try? input.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == asset.sha256
    }

    static func checkWorker(_ command: VoiceWorkerInvocation, model: VoiceModel) async throws {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        do { try process.run() } catch {
            let failure = error as NSError
            log.error("\(model.rawValue, privacy: .public) helper launch failed (\(failure.domain, privacy: .public) \(failure.code)).")
            throw VoiceModelError.couldNotLoad(model)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(180))
        do {
            while process.isRunning {
                try await Task.sleep(for: .milliseconds(100))
                guard ContinuousClock.now < deadline else {
                    log.error("\(model.rawValue, privacy: .public) helper readiness timed out.")
                    throw VoiceModelError.couldNotLoad(model)
                }
            }
            try Task.checkCancellation()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                log.error("\(model.rawValue, privacy: .public) helper readiness failed (status \(process.terminationStatus)).")
                throw VoiceModelError.couldNotLoad(model)
            }
        } catch {
            if process.isRunning {
                process.terminate()
                // Join the helper before a retry can open the same pack.
                await Task.detached { process.waitUntilExit() }.value
            }
            throw error
        }
    }
}
