import AppKit
import CryptoKit
import Darwin

extension ComputerUseConfiguration {
    /// A retained process must not keep using a replaced release, scope or pairing.
    /// The bootstrap remains responsible for validating the complete profile.
    func launchRevision() throws -> Data? {
        try launchSnapshot().revision
    }
    /// Read backend timeout and revision from the same profile bytes. A warm
    /// bridge can switch providers without retaining the previous timeout.
    func launchSnapshot() throws -> (revision: Data?, requestTimeout: Duration) {
        guard let profileURL else { return (nil, requestTimeout) }
        // Frozen dependency inventories are part of this record; the current
        // installed manifest exceeds 4 MiB. Keep the read bounded without
        // rejecting a normal complete runtime inventory.
        var bytes = try Self.privateBytes(profileURL, limit: 16 * 1024 * 1024)
        guard let profile = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw ComputerUseFailure.invalidResponse
        }
        if profile["browserMode"] as? String == "paired" {
            guard let root = profile["browserPairingRoot"] as? String, root.hasPrefix("/") else {
                throw ComputerUseFailure.invalidResponse
            }
            bytes.append(0)
            bytes.append(try Self.privateBytes(URL(fileURLWithPath: root).appendingPathComponent("config.json"), limit: 16 * 1024))
        } else if profile["browserMode"] as? String == "openclaw-api" {
            // Browser readiness is independent of native CuaDriver admission.
            // Missing/unsafe browser files still change the warm revision, but
            // cannot make the native connection unavailable.
            let openClaw = profile["openclaw"] as? [String: Any]
            let path = openClaw?["manifestPath"] as? String
            for (component, limit) in [("manifest", 16 * 1024 * 1024), ("qualification", 16 * 1024)] {
                bytes.append(0)
                if let path, path.hasPrefix("/"), !path.contains("\0"),
                   let value = try? Self.privateBytes(URL(fileURLWithPath: path + (component == "qualification" ? ".qualification.json" : "")), limit: limit) {
                    bytes.append(Data(component.utf8)); bytes.append(0); bytes.append(value)
                } else { bytes.append(Data("openclaw-\(component)-unavailable".utf8)) }
            }
        }
        let timeout = profile["browserMode"] as? String == "openclaw-api" ? max(requestTimeout, .seconds(120)) : requestTimeout
        return (Data(SHA256.hash(data: bytes)), timeout)
    }
    fileprivate static func privateBytes(_ url: URL, limit: Int) throws -> Data {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw ComputerUseFailure.unavailable }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= limit else {
            throw ComputerUseFailure.unavailable
        }
        var bytes = Data()
        while let part = try file.read(upToCount: min(64 * 1024, limit + 1 - bytes.count)), !part.isEmpty {
            bytes.append(part)
            guard bytes.count <= limit else { throw ComputerUseFailure.unavailable }
        }
        return bytes
    }
}

enum ComputerUseBrowserBackend: String, CaseIterable, Identifiable, Sendable {
    case current = "paired", openClaw = "openclaw-api"
    var id: String { rawValue }
    var title: String { self == .current ? "Current" : "OpenClaw" }
}

enum OpenClawAvailability: Sendable { case unavailable, experimental, qualified }

/// A display snapshot, not a second source of backend selection or authority.
struct ComputerUseBrowserSettings: Equatable, Sendable {
    let backend: ComputerUseBrowserBackend
    let openClawAvailability: OpenClawAvailability
    var openClawQualified: Bool { openClawAvailability == .qualified }
    var openClawSelectable: Bool { openClawAvailability != .unavailable }
    var openClawTitle: String { openClawQualified ? "OpenClaw" : openClawSelectable ? "OpenClaw · experimental" : "OpenClaw · unavailable" }
    let configurationAvailable: Bool
    let status: String
    fileprivate let profileRevision: Data?
    static let unavailable = Self(backend: .current, openClawAvailability: .unavailable, configurationAvailable: false,
                                  status: "Browser configuration unavailable.", profileRevision: nil)
}

enum ComputerUseBrowserSettingsFailure: Error, LocalizedError {
    case changed, unqualified, invalidConfiguration
    var errorDescription: String? {
        switch self {
        case .changed: "Computer-use configuration changed. Refresh settings and try again."
        case .unqualified: "OpenClaw is unavailable until this local release passes browser qualification. Native computer use remains available."
        case .invalidConfiguration: "The saved browser configuration is unavailable. Repair it before changing browser backends."
        }
    }
}

/// Submission policy; native permission and application scope belong to the helper.
struct ComputerControlPolicy: Codable, Equatable, Sendable {
    var foregroundAllowed = false
    var visualGroundingEnabled = false
    var enabled = true
}

enum ComputerUseInstallation {
    static var root: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CompanionComputerUse/installed") }
    static var usesUpstream: Bool { UserDefaults.standard.string(forKey: "ComputerUse.nativeProvider") == "upstream" }
    static var profile: URL { (usesUpstream ? root.appendingPathComponent("upstream") : root).appendingPathComponent("connection.json") }
    static var configuration: ComputerUseConfiguration {
        configuration(root: root, upstream: usesUpstream, environment: ProcessInfo.processInfo.environment)
    }
    static func configuration(root: URL, upstream: Bool, environment: [String: String]) -> ComputerUseConfiguration {
        let directory = upstream ? root.appendingPathComponent("upstream") : root
        return .init(executable: URL(fileURLWithPath: "/usr/bin/python3"),
              arguments: [directory.appendingPathComponent("bootstrap.py").path, "--profile", directory.appendingPathComponent("connection.json").path],
              environment: environment.filter { ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG"].contains($0.key) },
              profileURL: directory.appendingPathComponent("connection.json"))
    }
    static func browserSettings(at url: URL = profile) -> ComputerUseBrowserSettings {
        (try? browserSettings(profileBytes: ComputerUseConfiguration.privateBytes(url, limit: 16 * 1024 * 1024))) ?? .unavailable
    }
    private static func browserSettings(profileBytes: Data) throws -> ComputerUseBrowserSettings {
        guard let values = try JSONSerialization.jsonObject(with: profileBytes) as? [String: Any],
              values["version"] as? Int == 1, values["files"] is [String: Any],
              let backend = ComputerUseBrowserBackend(rawValue: values["browserMode"] as? String ?? "paired") else {
            throw ComputerUseBrowserSettingsFailure.invalidConfiguration
        }
        var availability = OpenClawAvailability.unavailable
        if values["provider"] as? String == "upstream",
           let adapterRelease = values["release"] as? String, !adapterRelease.isEmpty,
           let configuration = values["openclaw"] as? [String: Any],
           let manifestPath = configuration["manifestPath"] as? String,
           let root = configuration["serviceRoot"] as? String,
           manifestPath.hasPrefix("/"), root.hasPrefix("/"), !manifestPath.contains("\0"), !root.contains("\0") {
            var info = stat()
            let privateRoot = lstat(root, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid() && info.st_mode & 0o077 == 0
            if privateRoot,
               let manifest = try? ComputerUseConfiguration.privateBytes(URL(fileURLWithPath: manifestPath), limit: 16 * 1024 * 1024),
               let record = try? JSONSerialization.jsonObject(with: manifest) as? [String: Any], record["version"] as? Int == 1,
               let release = record["release"] as? String, !release.isEmpty {
                let digest = SHA256.hash(data: manifest).map { String(format: "%02x", $0) }.joined()
                if let trial = values["openclawTrial"] as? [String: Any],
                   trial["version"] as? Int == 1, trial["status"] as? String == "experimental",
                   trial["manifestSHA256"] as? String == digest, trial["adapterRelease"] as? String == adapterRelease {
                    availability = .experimental
                }
                if let proof = try? ComputerUseConfiguration.privateBytes(URL(fileURLWithPath: manifestPath + ".qualification.json"), limit: 16 * 1024),
                   let gate = try? JSONSerialization.jsonObject(with: proof) as? [String: Any],
                   gate["version"] as? Int == 1, gate["suite"] as? String == "companion-browser-everyday-v1",
                   gate["status"] as? String == "passed", gate["manifestSHA256"] as? String == digest,
                   gate["adapterRelease"] as? String == adapterRelease {
                    availability = .qualified
                }
            }
        }
        let status: String
        if availability == .experimental {
            status = "OpenClaw experimental trial available. Not fully qualified; drag and saved-file downloads unavailable."
        } else if backend == .current {
            status = "Current browser backend."
        } else if availability == .qualified {
            status = "OpenClaw starts on first browser use; native CuaDriver is unchanged."
        } else {
            status = "OpenClaw unavailable · local release qualification required. Native computer use remains available."
        }
        return .init(backend: backend, openClawAvailability: availability, configurationAvailable: true,
                     status: status, profileRevision: Data(SHA256.hash(data: profileBytes)))
    }

    /// Selection changes only after exact retirement. Tests provide a private
    /// fixture profile; model code never supplies the path or disconnect hook.
    @MainActor
    static func changeBrowserBackend(_ backend: ComputerUseBrowserBackend, at url: URL,
                                     disconnect: @MainActor () async throws -> Void,
                                     checkAdmission: @MainActor () throws -> Void) async throws -> ComputerUseBrowserSettings {
        let before = browserSettings(at: url)
        guard before.configurationAvailable else { throw ComputerUseBrowserSettingsFailure.invalidConfiguration }
        if backend == before.backend { return before }
        if backend == .openClaw && !before.openClawSelectable { throw ComputerUseBrowserSettingsFailure.unqualified }
        try Task.checkCancellation(); try checkAdmission()
        try await disconnect()
        try Task.checkCancellation(); try checkAdmission()
        let bytes = try ComputerUseConfiguration.privateBytes(url, limit: 16 * 1024 * 1024)
        guard Data(SHA256.hash(data: bytes)) == before.profileRevision,
              var values = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              values["provider"] as? String == "upstream" else { throw ComputerUseBrowserSettingsFailure.changed }
        if backend == .openClaw {
            guard try browserSettings(profileBytes: bytes).openClawSelectable else {
                throw ComputerUseBrowserSettingsFailure.unqualified
            }
        }
        if backend == .current {
            guard let pairing = values["browserPairingRoot"] as? String, pairing.hasPrefix("/"), !pairing.contains("\0") else {
                throw ComputerUseBrowserSettingsFailure.invalidConfiguration
            }
        }
        values["browserMode"] = backend.rawValue
        values["configurationGeneration"] = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .prettyPrinted])
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".browser-profile-\(UUID().uuidString).json")
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw ComputerUseBrowserSettingsFailure.invalidConfiguration }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close(); try? FileManager.default.removeItem(at: temporary) }
        try file.write(contentsOf: data); try file.synchronize()
        guard try ComputerUseConfiguration.privateBytes(url, limit: 16 * 1024 * 1024) == bytes else {
            throw ComputerUseBrowserSettingsFailure.changed
        }
        try Task.checkCancellation(); try checkAdmission()
        guard Darwin.rename(temporary.path, url.path) == 0 else { throw ComputerUseBrowserSettingsFailure.invalidConfiguration }
        return try browserSettings(profileBytes: data)
    }
    static func selectedApps() -> [String] {
        guard let data = try? Data(contentsOf: profile), let value = try? JSONDecoder().decode(CodexJSON.self, from: data) else { return [] }
        return value["selectedApps"].array.compactMap(\.string)
    }
    static func selectApp(_ identifier: String, remove: Bool = false) throws {
        guard !identifier.isEmpty else { throw ComputerUseFailure.invalidResponse }
        guard var values = try JSONSerialization.jsonObject(with: Data(contentsOf: profile)) as? [String: Any], values["version"] as? Int == 1, values["files"] is [String: String] else { throw ComputerUseFailure.invalidResponse }
        var selected = Set(values["selectedApps"] as? [String] ?? []); if remove { selected.remove(identifier) } else { selected.insert(identifier) }
        values["selectedApps"] = selected.sorted()
        let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .prettyPrinted])
        try data.write(to: profile, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profile.path)
    }
}
