import AppKit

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
              environment: environment.filter { ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG"].contains($0.key) })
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
