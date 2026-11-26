import Foundation

/// The baseline plus the effective resource grants for one command.
struct CommandSandboxPolicy: Sendable {
    var readableFolders: [URL] = []
    var readableFiles: [URL] = []
    var writableFolders: [URL]
    var deniedFolders: [URL] = []
    var networkAllowed = false
    var grants: [ResourcePermissionResource] = []
    var protectedReadOnly: [URL] = []

    func applying(_ snapshot: ResourcePermissionSnapshot) -> Self {
        var policy = self
        policy.networkAllowed = networkAllowed || snapshot.networkAllowed
        policy.deniedFolders += snapshot.protectedDenied.map { URL(fileURLWithPath: $0) }
        policy.protectedReadOnly += snapshot.protectedReadOnly.map { URL(fileURLWithPath: $0) }
        // A no-longer-representable saved grant confers nothing; never broaden it to its parent.
        policy.grants += snapshot.resources.filter { $0.isFileSystem && (try? SeatbeltProfile.grantPath($0)) != nil }
        return policy
    }

    func missing(_ resources: [ResourcePermissionResource]) throws -> [ResourcePermissionResource] {
        func contains(_ root: String, _ path: String) -> Bool { root == "/" || root == path || path.hasPrefix(root + "/") }
        let writes = writableFolders.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        let reads = readableFolders.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        let metadata = (writes + grants.filter { $0.kind == .folder && $0.access == .write }.map(\.resolvedPath)).flatMap { root in
            [".agents", ".codex", ".aws"].map { URL(fileURLWithPath: root).appendingPathComponent($0).path }
        }
        return try resources.filter { resource in
            if resource.kind == .network { return !networkAllowed }
            let path = resource.resolvedPath
            if (deniedFolders + protectedReadOnly).contains(where: { root in
                [root.standardizedFileURL.path, root.resolvingSymlinksInPath().standardizedFileURL.path].contains { contains($0, path) || contains($0, resource.path) }
            }) || (resource.access == .write && metadata.contains { contains($0, path) }) {
                throw ResourcePermissionError.protectedResource
            }
            _ = try SeatbeltProfile.grantPath(resource)
            if writes.contains(where: { contains($0, path) }) || (resource.access == .read && reads.contains { contains($0, path) }) { return false }
            return !grants.contains { grant in
                (grant.access == .write || resource.access == .read) &&
                (grant.kind == .folder ? contains(grant.resolvedPath, path) : grant.resolvedPath == path)
            }
        }
    }

    static let environmentNames = ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "TMPPREFIX", "LANG", "LC_ALL"]

    /// Shared by the permission store and harness. Keep app-owned and legacy stores protected.
    static func protectedFolders(agentHome: URL, userHome: URL) -> [URL] {
        let support = agentHome.deletingLastPathComponent()
        // The old stores are not loaded or migrated, but must remain private under a broad parent grant.
        let previousOkoSupport = userHome.appendingPathComponent("Library/Application Support/Oko")
        let previousSupport = userHome.appendingPathComponent("Library/Application Support/MacVoiceCompanion")
        let codexLegacy = support.appendingPathComponent("Codex")
        let primary = agentHome.standardizedFileURL == codexLegacy.standardizedFileURL ? [agentHome] : [agentHome, codexLegacy]
        return primary + [
                support.appendingPathComponent("permissions"),
                support.appendingPathComponent("harness"),
                support.appendingPathComponent("voice-models"),
                support.appendingPathComponent("Permissions"),
                support.appendingPathComponent("Harness"),
                support.appendingPathComponent("APIConnections"),
                support.appendingPathComponent("CLIProxyAPI"),
                userHome.appendingPathComponent(".codex"),
                userHome.appendingPathComponent("Library/Application Support/CompanionComputerUse"),
            ] +
            ["Codex", "Permissions", "Harness", "APIConnections", "CLIProxyAPI"].map { previousOkoSupport.appendingPathComponent($0) } +
            ["Codex", "Permissions", "Harness", "APIConnections", "CLIProxyAPI"].map { previousSupport.appendingPathComponent($0) }
    }

    static func standard(settings: AgentRuntimeSettings,
                         userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self {
        let skills = SkillCatalog.userDirectories(in: userHome)
        // A fresh installation may not have user skills. An absent optional root must not break all commands.
        let git = userHome.appendingPathComponent(".config/git")
        let reads = (skills + [git]).filter { (try? SeatbeltProfile.directory($0)) != nil }
        // Git reads the global config (name, email) on every command and stops if it is unreadable.
        return .init(readableFolders: reads, readableFiles: [userHome.appendingPathComponent(".gitconfig")],
                     writableFolders: [settings.scratch], deniedFolders: protectedFolders(agentHome: settings.home, userHome: userHome))
    }

    static func environment(settings: AgentRuntimeSettings) -> [String: String] {
        settings.environment.filter { environmentNames.contains($0.key) }
    }
}
