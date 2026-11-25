import Darwin
import Foundation

/// Adapted from openai/codex rust-v0.157.0 seatbelt.rs (Apache-2.0).
/// Match files literally, folders recursively, and protected paths last.
struct SeatbeltProfile: Sendable {
    static let executable = "/usr/bin/sandbox-exec"
    let text: String
    let parameters: [String]

    enum Failure: Error { case invalidPath, unavailableResource }

    init(policy: CommandSandboxPolicy) throws {
        let grants = try policy.grants.map { ($0, try Self.grantPath($0)) }
        let writes = try policy.writableFolders.map { try Self.directory($0, writable: true) } +
            grants.compactMap { $0.0.kind == .folder && $0.0.access == .write ? $0.1 : nil }
        let baselineReads = try policy.readableFolders.map { try Self.directory($0) }
        let reads = baselineReads + grants.compactMap { $0.0.kind == .folder && $0.0.access == .read ? $0.1 : nil }
        let denied = try policy.deniedFolders.flatMap(Self.protectedSpellings)
        // Native workspace metadata is readable but cannot be rewritten by a command. `.git` is ordinary
        // project content in a folder the user lets the agent edit (see docs/execution/README.md).
        let metadata = try writes.flatMap { root in
            try [".agents", ".codex", ".aws"].flatMap {
                try Self.protectedSpellings(URL(fileURLWithPath: root).appendingPathComponent($0))
            }
        }
        // A broad read grant must not erase a narrower write grant. Explicit reads inside
        // a broader write root are carveouts, as in Codex's split filesystem policy.
        let readOnly = Array(Set(baselineReads.filter { read in
            !writes.contains(read) && writes.contains { Self.contains($0, read) }
        } + metadata + (try policy.protectedReadOnly.flatMap(Self.protectedSpellings)))).sorted()
        var sections = try [Self.resource("seatbelt_base_policy"), Self.resource("seatbelt_read_only_platform_defaults")]
        // Codex's process profile adds this separately from :minimal for bundled developer tools.
        sections.append("(allow file-read* (subpath \"/Applications\"))")
        // Spotlight answers file searches (names, kinds, dates, sources; reading a result still needs a grant).
        // The OSA components, system appearance and fonts let osascript use macOS frameworks such as PDFKit and
        // text layout. All are read-only system files; Apple events to other apps stay denied below.
        sections.append("(allow mach-lookup (global-name \"com.apple.metadata.mds\"))")
        sections.append("(allow file-read* (subpath \"/System/Library/Components\") (subpath \"/System/Library/CoreServices/SystemAppearance.bundle\") (subpath \"/System/Library/Fonts\") (subpath \"/Library/Fonts\"))")
        var parameters: [String] = []
        func parameter(_ path: String) -> String {
            let key = "PATH_\(parameters.count)"
            parameters.append("-D\(key)=\(path)")
            return "(param \"\(key)\")"
        }
        for path in Set(reads + writes).sorted() {
            sections.append("(allow file-read* (subpath \(parameter(path))))")
        }
        for path in Set(writes).sorted() {
            sections.append("(allow file-write* (subpath \(parameter(path))))")
        }
        // Git stops without the user's global config (name, email); read only, and skipped when absent.
        for url in policy.readableFiles {
            guard let spellings = try? Self.protectedSpellings(url), FileManager.default.isReadableFile(atPath: url.path) else { continue }
            for path in spellings { sections.append("(allow file-read* (literal \(parameter(path))))") }
        }
        for (resource, path) in grants where resource.kind == .file {
            let p = parameter(path)
            sections.append("(allow file-read* (literal \(p)))")
            if resource.access == .write {
                sections.append("(allow file-write* (literal \(p)))")
                sections.append("(deny file-write-create (require-all (literal \(p)) (vnode-type DIRECTORY)))")
            }
        }
        if policy.networkAllowed {
            sections += ["(allow network-outbound)\n(allow network-inbound)", try Self.resource("seatbelt_network_policy")]
        }
        // Late explicit denies also override allowances in the platform-default resource.
        // Both literal and subpath are needed to prevent first-time creation at a boundary.
        for path in readOnly {
            let p = parameter(path)
            sections.append("(deny file-write* (literal \(p)) (subpath \(p)))")
        }
        for path in Set(denied).sorted() {
            let p = parameter(path)
            sections.append("(deny file-read* file-write* (literal \(p)) (subpath \(p)))")
        }
        var anchors = Set(writes)
        for path in denied + readOnly + writes {
            var ancestor = URL(fileURLWithPath: path).deletingLastPathComponent()
            while ancestor.path != "/" {
                // Pin ancestors inside grants, including a root granted by a broader root.
                if writes.contains(where: { Self.contains($0, ancestor.path) }) {
                    anchors.insert(ancestor.path)
                }
                ancestor.deleteLastPathComponent()
            }
        }
        for path in anchors.sorted() {
            sections.append("(deny file-write-unlink (require-all (vnode-type DIRECTORY) (literal \(parameter(path)))))")
        }
        sections += ["(deny mach-lookup (xpc-service-name-prefix \"\"))",
                     "(deny appleevent-send)",
                     // Codex: these fcntls mutate files even through read-only descriptors.
                     "(deny system-fcntl (fcntl-command 80 110))"]
        text = sections.joined(separator: "\n")
        self.parameters = parameters
    }

    func arguments(command: [String]) -> [String] { ["-p", text] + parameters + ["--"] + command }

    private static func contains(_ root: String, _ path: String) -> Bool {
        root == "/" || root == path || path.hasPrefix(root + "/")
    }

    private static func resource(_ name: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "sbpl", subdirectory: "HarnessSandbox"),
              let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else {
            throw Failure.unavailableResource
        }
        return text
    }

    static func directory(_ url: URL, writable: Bool = false) throws -> String {
        try validate(url)
        if writable {
            // Like Codex, only trust root-level macOS aliases (/tmp, /var), not mutable symlink grants.
            var part = url.standardizedFileURL
            while part.deletingLastPathComponent().path != "/" && part.path != "/" {
                var info = stat()
                guard lstat(part.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { throw Failure.invalidPath }
                part.deleteLastPathComponent()
            }
        }
        let path = try canonical(url.path)
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw Failure.invalidPath }
        return path
    }

    /// Check the identity observed by the card again while compiling the child's profile.
    static func grantPath(_ resource: ResourcePermissionResource) throws -> String {
        let url = URL(fileURLWithPath: resource.path)
        guard resource.isFileSystem, try ResourcePermissionResource.file(url, access: resource.access) == resource else {
            throw Failure.invalidPath
        }
        if resource.kind == .folder {
            return try directory(url, writable: resource.access == .write)
        } else {
            if resource.access == .write {
                _ = try directory(url.deletingLastPathComponent(), writable: true)
                var leaf = stat()
                if lstat(url.path, &leaf) == 0 {
                    guard leaf.st_mode & S_IFMT == S_IFREG else { throw Failure.invalidPath }
                } else if errno != ENOENT { throw Failure.invalidPath }
            } else if !FileManager.default.fileExists(atPath: resource.resolvedPath) { throw Failure.invalidPath }
        }
        if FileManager.default.fileExists(atPath: url.path) { return try canonical(url.path) }
        return try URL(fileURLWithPath: canonical(url.deletingLastPathComponent().path)).appendingPathComponent(url.lastPathComponent).path
    }

    private static func validate(_ url: URL) throws {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else { throw Failure.invalidPath }
    }

    private static func canonical(_ path: String) throws -> String {
        guard let pointer = realpath(path, nil) else { throw Failure.invalidPath }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    private static func protectedSpellings(_ url: URL) throws -> [String] {
        try validate(url)
        var ancestor = url.standardizedFileURL
        var suffix: [String] = []
        var info = stat()
        while lstat(ancestor.path, &info) != 0 {
            guard errno == ENOENT, ancestor.path != "/" else { throw Failure.invalidPath }
            suffix.insert(ancestor.lastPathComponent, at: 0)
            ancestor.deleteLastPathComponent()
        }
        // realpath rejects dangling links/loops rather than silently dropping a denial.
        var physical = URL(fileURLWithPath: try canonical(ancestor.path))
        for component in suffix { physical.appendPathComponent(component) }
        // Preserve a symlink's entry as well as its target so the link cannot be replaced.
        var logical = url.standardizedFileURL.path
        for alias in ["/tmp", "/var", "/etc"] where logical == alias || logical.hasPrefix(alias + "/") {
            logical = try canonical(alias) + logical.dropFirst(alias.count)
        }
        return Array(Set([physical.path, logical])).sorted()
    }
}
