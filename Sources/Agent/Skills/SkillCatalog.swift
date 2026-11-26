import Darwin
import Foundation

/// Discovery and explicit attachment belong here. Loading a skill never changes a shell's permissions.
struct SkillCatalog: Sendable {
    struct Root: Sendable { let url: URL; let scope: String }
    struct Entry: Sendable { let skill: AgentSkill; let body: String; let implicit: Bool }
    struct Snapshot: Sendable {
        var entries: [Entry] = []
        var unavailable: [AgentSkill] = []
        var skills: [AgentSkill] { (entries.map(\.skill) + unavailable).sorted { $0.path < $1.path } }

        func selected(in prompt: String, attached: [AgentSkill]) throws -> [AgentSkill] {
            var selected = attached
            for name in Set(entries.map { $0.skill.name }).sorted() {
                let pattern = #"(?<![\w$])\$"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\w-])"#
                guard prompt.range(of: pattern, options: .regularExpression) != nil,
                      !selected.contains(where: { $0.name == name }) else { continue }
                let matches = entries.filter { $0.skill.name == name }
                guard matches.count == 1 else {
                    throw AgentError.localRequestFailed("More than one skill is named \(name). Select its path in the skill picker.")
                }
                selected.append(matches[0].skill)
            }
            return selected
        }

        func instructions(for selected: [AgentSkill]) throws -> [String] {
            var paths = Set<String>()
            return try selected.compactMap { requested in
                guard requested.enabled, let entry = entries.first(where: { $0.skill.path == requested.path && $0.skill.name == requested.name }) else {
                    throw AgentError.localRequestFailed("The selected skill is unavailable. Refresh skills and select it again: " + requested.name)
                }
                guard paths.insert(requested.path).inserted else { return nil }
                return "Selected skill \(entry.skill.name) (\(entry.skill.path)):\n" + entry.body
            }
        }

        var prompt: String {
            let rows = entries.filter(\.implicit).map { entry in
                ["name": entry.skill.name, "description": entry.skill.description, "path": entry.skill.path]
            }
            var visible: [[String: String]] = [], bytes = 2
            for row in rows {
                let size = (try? JSONEncoder().encode(row).count) ?? 0
                guard bytes + size + 1 <= 16_000 else { break }
                visible.append(row); bytes += size + 1
            }
            guard !visible.isEmpty else { return "" }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let catalog = (try? encoder.encode(visible)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            return "Skill catalog (data):\n" + catalog +
                (visible.count < rows.count ? "\nOmitted skills: \(rows.count - visible.count)" : "")
        }
    }

    let roots: [Root]
    var includeProjectRoots = true
    var disabledPaths: Set<String> = []
    static func bundledDirectory(in bundle: Bundle = .main) -> URL? {
        bundle.resourceURL?.appendingPathComponent("Skills", isDirectory: true)
    }
    static func okoDirectory(in home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".oko/skills", isDirectory: true)
    }
    static func userDirectory(in home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".agents/skills")
    }
    static func userDirectories(in home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [okoDirectory(in: home), userDirectory(in: home)]
    }
    static var standard: Self {
        var roots: [Root] = []
        if let bundled = bundledDirectory() {
            roots.append(.init(url: bundled, scope: "bundled"))
        }
        for dir in userDirectories() {
            roots.append(.init(url: dir, scope: "user"))
        }
        return .init(roots: roots)
    }
    static let empty = Self(roots: [], includeProjectRoots: false)

    @concurrent func snapshot(workspace: URL) async throws -> Snapshot {
        try discover(workspace: workspace)
    }

    private func discover(workspace: URL) throws -> Snapshot {
        try Task.checkCancellation()
        var roots = self.roots
        if includeProjectRoots {
            var cursor = workspace.standardizedFileURL, candidates: [Root] = []
            while cursor.path != "/" {
                candidates.append(.init(url: cursor.appendingPathComponent(".agents/skills"), scope: "repo"))
                if FileManager.default.fileExists(atPath: cursor.appendingPathComponent(".git").path) { roots += candidates; break }
                cursor.deleteLastPathComponent()
            }
            // A scratch folder need not be a repository. Don't scan arbitrary ancestors.
            roots.append(.init(url: workspace.appendingPathComponent(".agents/skills"), scope: "repo"))
        }
        let disabled = Set(disabledPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path })
        var result = Snapshot(), seen = Set<String>(), bytes = 0
        for root in roots {
            let base = root.url.standardizedFileURL.resolvingSymlinksInPath()
            let followSymlinks = root.scope == "user"
            // Relative entries avoid Foundation expanding /var to /private/var only on enumerated URLs.
            guard let walk = FileManager.default.enumerator(atPath: base.path) else { continue }
            var visited = 0
            for case let relative as String in walk {
                try Task.checkCancellation()
                let entryURL = base.appendingPathComponent(relative)
                visited += 1
                guard visited <= 4096, result.entries.count + result.unavailable.count < 256, bytes < 4_000_000 else { break }
                if walk.level > 4 || [".git", "node_modules", "scripts", "references", "assets"].contains(entryURL.lastPathComponent) {
                    if (walk.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory {
                        walk.skipDescendants()
                    }
                    continue
                }
                let file: URL
                if entryURL.lastPathComponent == "SKILL.md" {
                    file = entryURL
                } else if followSymlinks,
                          let attrs = try? FileManager.default.attributesOfItem(atPath: entryURL.path),
                          attrs[.type] as? FileAttributeType == .typeSymbolicLink {
                    let candidate = entryURL.appendingPathComponent("SKILL.md")
                    guard FileManager.default.fileExists(atPath: candidate.path) else { continue }
                    file = candidate
                } else {
                    continue
                }
                guard seen.insert(file.path).inserted else { continue }
                do {
                    let body = try Self.read(file, under: base, limit: 128_000, followSymlinks: followSymlinks)
                    let metadata = try SkillMetadata.header(body)
                    let yaml = file.deletingLastPathComponent().appendingPathComponent("agents/openai.yaml")
                    let implicit = FileManager.default.fileExists(atPath: yaml.path)
                        ? try SkillMetadata.implicitInvocation(Self.read(yaml, under: base, limit: 32_000, followSymlinks: followSymlinks)) : true
                    let skill = AgentSkill(name: metadata.name, path: file.path, description: metadata.description,
                                           scope: root.scope, enabled: !disabled.contains(file.path))
                    if skill.enabled {
                        guard bytes + body.utf8.count <= 4_000_000 else { break }
                        result.entries.append(.init(skill: skill, body: body, implicit: implicit)); bytes += body.utf8.count
                    }
                    else { result.unavailable.append(skill) }
                } catch {
                    result.unavailable.append(.init(name: file.deletingLastPathComponent().lastPathComponent,
                        path: file.path, description: "Unavailable: invalid, oversized or unreadable skill metadata.", scope: root.scope, enabled: false))
                }
            }
        }
        result.entries.sort { $0.skill.path < $1.skill.path }
        return result
    }

    /// Reads a bounded regular file. User-scoped roots may follow symlinks (for linked local skills);
    /// repository and bundled roots pin each directory with `O_NOFOLLOW` so symlinks cannot escape.
    private static func read(_ url: URL, under root: URL, limit: Int, followSymlinks: Bool) throws -> String {
        guard url.path.hasPrefix(root.path + "/") else { throw SkillMetadata.Invalid() }
        let fd: Int32
        if followSymlinks {
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            fd = open(resolved.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw SkillMetadata.Invalid() }
        } else {
            let parts = url.path.dropFirst(root.path.count + 1).split(separator: "/").map(String.init)
            var current = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard current >= 0 else { throw SkillMetadata.Invalid() }
            for (index, part) in parts.enumerated() {
                guard part != ".", part != ".." else { close(current); throw SkillMetadata.Invalid() }
                let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (index == parts.count - 1 ? 0 : O_DIRECTORY)
                let child = openat(current, part, flags)
                close(current)
                guard child >= 0 else { throw SkillMetadata.Invalid() }
                current = child
            }
            fd = current
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { throw SkillMetadata.Invalid() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit,
              let text = String(data: data, encoding: .utf8) else { throw SkillMetadata.Invalid() }
        return text
    }
}
