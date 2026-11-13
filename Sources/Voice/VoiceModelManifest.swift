import Foundation

enum VoiceModel: String, Codable, CaseIterable, Sendable {
    case parakeet, phonon

    var helper: String { self == .parakeet ? "ParakeetWorker" : "PhononWorker" }
    var purpose: String { self == .parakeet ? "dictation" : "speech" }
}

struct VoiceModelManifest: Codable, Sendable {
    struct Asset: Codable, Equatable, Sendable {
        let path: String
        let bytes: Int64
        let sha256: String

        func file(in directory: URL) -> URL { directory.appendingPathComponent(path) }

        func hasExpectedSize(in directory: URL) -> Bool {
            let values = try? file(in: directory).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            return values?.isRegularFile == true && values?.fileSize.map(Int64.init) == bytes
        }
    }

    struct Pack: Codable, Equatable, Sendable {
        let id: VoiceModel
        let repository: String
        let revision: String
        let subdirectory: String?
        let voice: String?
        let files: [Asset]

        var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
        var cacheKey: String { revision + (voice.map { "-" + $0 } ?? "") }

        func remoteURL(for asset: Asset) -> URL {
            let root = URL(string: "https://huggingface.co")!
                .appendingPathComponent(repository).appendingPathComponent("resolve").appendingPathComponent(revision)
            return (subdirectory.map { root.appendingPathComponent($0) } ?? root)
                .appendingPathComponent(asset.path)
        }
    }

    let version: Int
    let packs: [Pack]

    var bytes: Int64 { packs.reduce(0) { $0 + $1.bytes } }

    static func read(from url: URL) throws -> Self {
        guard let manifest = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url)),
              manifest.version == 1,
              manifest.packs.map(\.id) == VoiceModel.allCases,
              manifest.packs.allSatisfy(valid) else { throw VoiceModelError.invalidManifest }
        return manifest
    }

    private static func valid(_ pack: Pack) -> Bool {
        guard isPath(pack.repository), pack.repository.split(separator: "/").count == 2,
              isHex(pack.revision, count: 40),
              pack.subdirectory.map(isPath) ?? true,
              (pack.id == .phonon) == (pack.voice != nil),
              pack.voice.map(isComponent) ?? true,
              !pack.files.isEmpty, pack.files.count <= 256,
              Set(pack.files.map(\.path)).count == pack.files.count else { return false }
        return pack.files.allSatisfy {
            isPath($0.path) && $0.bytes > 0 && $0.bytes <= 2_000_000_000 && isHex($0.sha256, count: 64)
        }
    }

    private static func isPath(_ value: String) -> Bool {
        !value.isEmpty &&
            value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { isComponent(String($0)) }
    }

    private static func isComponent(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix(".") &&
            value.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || [45, 46, 95].contains($0) }
    }

    private static func isHex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

enum VoiceModelError: LocalizedError, Equatable {
    case invalidManifest, helperMissing, notInstalled, busy
    case storage, notEnoughSpace(Int64), download, integrity, couldNotLoad(VoiceModel)

    var errorDescription: String? {
        switch self {
        case .invalidManifest, .helperMissing:
            "This build is missing required voice files. Reinstall the app."
        case .notInstalled: "Open setup to enable voice."
        case .busy: "Voice setup is already running."
        case .storage: "Could not save the voice models. Check free space and retry."
        case .notEnoughSpace(let bytes):
            "Free up \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) and retry."
        case .download: "Could not download the voice models. Check your connection and retry."
        case .integrity: "A model file did not pass verification. Try downloading again."
        case .couldNotLoad(let model): "The model for \(model.purpose) could not start. Retry voice setup."
        }
    }
}

struct VoiceWorkerInvocation: Sendable {
    let executable: URL
    let arguments: [String]
}

struct VoiceModelPaths: Sendable {
    let manifestURL: URL
    let helpers: URL
    let models: URL

    static let bundled = Self(
        manifestURL: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/VoiceModels.json"),
        helpers: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true),
        models: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Oko/VoiceModels", isDirectory: true)
    )

    func manifest() throws -> VoiceModelManifest { try .read(from: manifestURL) }

    func directory(for pack: VoiceModelManifest.Pack) -> URL {
        models.appendingPathComponent(pack.id.rawValue, isDirectory: true)
            .appendingPathComponent(pack.cacheKey, isDirectory: true)
    }

    func receipt(for pack: VoiceModelManifest.Pack) -> URL {
        directory(for: pack).appendingPathComponent(".oko-verified.json")
    }

    func isInstalled(_ pack: VoiceModelManifest.Pack) -> Bool {
        guard let data = try? Data(contentsOf: receipt(for: pack)),
              (try? JSONDecoder().decode(VoiceModelManifest.Pack.self, from: data)) == pack else { return false }
        let directory = directory(for: pack)
        return pack.files.allSatisfy { $0.hasExpectedSize(in: directory) }
    }

    func invocation(for model: VoiceModel) throws -> VoiceWorkerInvocation {
        guard let pack = try manifest().packs.first(where: { $0.id == model }) else { throw VoiceModelError.invalidManifest }
        let command = try invocation(for: pack)
        guard isInstalled(pack) else { throw VoiceModelError.notInstalled }
        return command
    }

    func invocation(for pack: VoiceModelManifest.Pack, checking: Bool = false) throws -> VoiceWorkerInvocation {
        let helper = pack.id.helper
        let executable = helpers.appendingPathComponent("\(helper).app/Contents/MacOS/\(helper)")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw VoiceModelError.helperMissing }
        var arguments = [directory(for: pack).path]
        if let voice = pack.voice { arguments.append(voice) }
        if checking { arguments.append("--check") }
        return .init(executable: executable, arguments: arguments)
    }
}
