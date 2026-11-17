import AppKit
import CryptoKit
import Darwin

extension ComputerUseConfiguration {
    /// A retained process must not keep using a replaced native release or app scope.
    /// The bootstrap remains responsible for validating the complete profile.
    func launchRevision() throws -> Data? {
        try launchSnapshot().revision
    }
    /// Read the native profile revision; bootstrap validates the entire inventory.
    func launchSnapshot() throws -> (revision: Data?, requestTimeout: Duration) {
        guard let profileURL else { return (nil, requestTimeout) }
        // Frozen dependency inventories are part of this record; the current
        // installed manifest exceeds 4 MiB. Keep the read bounded without
        // rejecting a normal complete runtime inventory.
        let bytes = try Self.privateBytes(profileURL, limit: 16 * 1024 * 1024)
        guard let profile = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw ComputerUseFailure.invalidResponse
        }
        // Browser profiles are intentionally unsupported by the native-only runtime.
        // Reject before launching rather than silently accepting obsolete UI settings.
        let browserKeys = ["chromeExecutable", "chromeTokenFile", "chromeProfileDirName",
                           "browserMode", "browserPairingRoot", "openclaw", "openclawTrial"]
        guard !browserKeys.contains(where: { profile[$0] != nil }) else {
            throw ComputerUseFailure.invalidResponse
        }
        let timeout = requestTimeout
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

/// Submission policy; native permission and application scope belong to the helper.
struct ComputerControlPolicy: Codable, Equatable, Sendable {
    var foregroundAllowed = false
    var visualGroundingEnabled = false
    var enabled = true
}

enum ComputerUseInstallation {
    static var root: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CompanionComputerUse/installed") }
    // Native-only release: legacy helper selection is intentionally unavailable.
    static var profile: URL { root.appendingPathComponent("upstream/connection.json") }
    static var configuration: ComputerUseConfiguration {
        configuration(root: root, environment: ProcessInfo.processInfo.environment)
    }
    static func configuration(root: URL, environment: [String: String]) -> ComputerUseConfiguration {
        let directory = root.appendingPathComponent("upstream")
        return .init(executable: URL(fileURLWithPath: "/usr/bin/python3"),
              arguments: [directory.appendingPathComponent("bootstrap.py").path, "--profile", directory.appendingPathComponent("connection.json").path],
              environment: environment.filter {
                  ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG"].contains($0.key)
                      || ($0.key == "COMPANION_CUA_DIAGNOSTIC_CHECKPOINT" && $0.value == "1")
              },
              profileURL: directory.appendingPathComponent("connection.json"))
    }
    static func selectedApps() -> [String] {
        guard let data = try? Data(contentsOf: profile), let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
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
