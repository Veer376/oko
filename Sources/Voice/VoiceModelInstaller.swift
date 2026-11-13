import CryptoKit
import Foundation
import OSLog

enum VoiceModelProgress: Equatable, Sendable {
    case checking(VoiceModel)
    case downloading(VoiceModel, bytes: Int64, total: Int64)
    case preparing(VoiceModel)

    var message: String {
        switch self {
        case .checking(let model): "Checking files for \(model.purpose)…"
        case .downloading(let model, _, _): "Downloading files for \(model.purpose)…"
        case .preparing(let model): "Preparing \(model.purpose)…"
        }
    }
}

/// The setup flow is the only writer of model data. Inference opens a pack
/// only after its checked worker has exited and a receipt has been committed.
actor VoiceModelInstaller {
    typealias Fetch = @Sendable (URL, @escaping @Sendable (Int64) -> Void) async throws -> URL
    private let paths: VoiceModelPaths
    private let fetch: Fetch
    private var installing = false
    private static let log = Logger(subsystem: "app.oko", category: "VoiceModelSetup")

    init(paths: VoiceModelPaths = .bundled, fetch: @escaping Fetch = VoiceModelInstaller.download) {
        self.paths = paths
        self.fetch = fetch
    }

    func prepare(progress: @escaping @Sendable (VoiceModelProgress) -> Void) async throws {
        guard !installing else { throw VoiceModelError.busy }
        installing = true
        defer { installing = false }
        let packs = try paths.manifest().packs
        let commands = try packs.map { try paths.invocation(for: $0, checking: true) }
        for (pack, command) in zip(packs, commands) {
            try Task.checkCancellation()
            do { try await prepare(pack, command: command, progress: progress) }
            catch is CancellationError { throw CancellationError() }
            catch let error as VoiceModelError { throw error }
            catch { throw VoiceModelError.storage }
        }
    }

    private func prepare(_ pack: VoiceModelManifest.Pack, command: VoiceWorkerInvocation,
                         progress: @escaping @Sendable (VoiceModelProgress) -> Void) async throws {
        progress(.checking(pack.id))
        let files = FileManager.default
        let directory = paths.directory(for: pack)
        let receipt = paths.receipt(for: pack)
        let verifiedPaths = try Set(pack.files.filter { try verified($0, in: directory) }.map(\.path))
        if verifiedPaths.count != pack.files.count {
            // Preserve verified staged files on cancel and retry. The current
            // transfer is disposable; the worker cannot see the partial pack.
            if files.fileExists(atPath: receipt.path) { try files.removeItem(at: receipt) }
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
            let needed = downloads.reduce(Int64(0)) { $0 + $1.bytes }
            if needed > 0, let available = try staging.resourceValues(forKeys: [.volumeAvailableCapacityKey])
                .volumeAvailableCapacity, Int64(available) < needed {
                throw VoiceModelError.notEnoughSpace(needed - Int64(available))
            }
            var completed = pack.bytes - needed
            for asset in downloads {
                try Task.checkCancellation()
                let destination = asset.file(in: staging)
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let prior = completed
                progress(.downloading(pack.id, bytes: prior, total: pack.bytes))
                let temp: URL
                do {
                    temp = try await fetch(pack.remoteURL(for: asset)) { count in
                        progress(.downloading(pack.id, bytes: prior + min(max(0, count), asset.bytes), total: pack.bytes))
                    }
                } catch let error as URLError where [.cannotCreateFile, .cannotWriteToFile].contains(error.code) {
                    try Task.checkCancellation()
                    throw VoiceModelError.storage
                } catch {
                    try Task.checkCancellation()
                    throw VoiceModelError.download
                }
                defer { try? files.removeItem(at: temp) }
                try Task.checkCancellation()
                try files.moveItem(at: temp, to: destination)
                guard try verified(asset, in: staging) else {
                    try files.removeItem(at: destination)
                    throw VoiceModelError.integrity
                }
                completed += asset.bytes
            }
            try Task.checkCancellation()
            if files.fileExists(atPath: directory.path) { try files.removeItem(at: directory) }
            try files.moveItem(at: staging, to: directory)
        }
        // Probe the final path so Core ML can prepare its caches there. Files
        // survive cancellation, but a new pack is not usable until this passes.
        progress(.preparing(pack.id))
        do { try await Self.checkWorker(command, model: pack.id) }
        catch {
            try Task.checkCancellation()
            if files.fileExists(atPath: receipt.path) { try files.removeItem(at: receipt) }
            throw error
        }
        try Task.checkCancellation()
        try JSONEncoder().encode(pack).write(to: receipt, options: .atomic)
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

    static func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(for: URLRequest(url: url), delegate: DownloadProgress(report: progress))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https" else {
            try? FileManager.default.removeItem(at: file)
            throw VoiceModelError.download
        }
        return file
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

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, Sendable {
    let report: @Sendable (Int64) -> Void
    init(report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let step: Int64 = 1_048_576
        if totalBytesWritten == totalBytesExpectedToWrite ||
            totalBytesWritten / step > (totalBytesWritten - bytesWritten) / step { report(totalBytesWritten) }
    }
}
