import Darwin
import Foundation

/// Grant resolution and protected-path handling adapted from openai/codex rust-v0.157.0 seatbelt.rs (Apache-2.0).
///
/// Allow by default, then deny what protects the user. macOS tools quietly need system services
/// and files that no allow-list anticipates (Spotlight, PDFKit, text layout, temporary items), so
/// the boundary names the risks instead:
///
///     files     contents inside the user's private roots (home, /Volumes, the per-user temp and cache
///               folder) read only from the workspace, grants and listed files; writes only there
///     network   no IP traffic either way and no Unix sockets (DNS, local daemons), unless granted;
///               no system downloader
///     apps      no Apple events, no launching apps or opening URLs, no launchd jobs
///     privacy   no permission service (microphone, camera, screen, accessibility, contacts…),
///               clipboard or keychain
///
/// Protected folders, read-only carve-outs and grant roots are denied last, so they win.
struct SeatbeltProfile: Sendable {
    static let executable = "/usr/bin/sandbox-exec"
    let text: String
    let parameters: [String]

    enum Failure: Error { case invalidPath }

    /// Where the user's own data lives. Reads here need the workspace, a grant or a listed file.
    static let privateRoots: [String] = {
        var roots = ["/Volumes"]
        if let home = try? canonical(FileManager.default.homeDirectoryForCurrentUser.path) { roots.append(home) }
        if let user = userTemporaryDirectory.map({ URL(fileURLWithPath: $0).deletingLastPathComponent().path }) { roots.append(user) }
        return roots
    }()

    /// Cocoa writes files through a replacement folder inside the per-user temp folder.
    static let temporaryItems: String? = userTemporaryDirectory.map { $0 + "/TemporaryItems" }

    private static let userTemporaryDirectory: String? = {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 else { return nil }
        let path = String(cString: buffer)
        return try? canonical(path.hasSuffix("/") ? String(path.dropLast()) : path)
    }()

    /// Services that would hand a command something the boundary withholds.
    private static let deniedServices = [
        // Opening apps, documents and URLs (a URL in the browser is a way out).
        "com.apple.coreservices.launchservicesd", "com.apple.lsd.open", "com.apple.coreservices.quarantine-resolver",
        // Oko's own permissions: microphone, camera, screen, accessibility, contacts, calendars, photos.
        "com.apple.tccd", "com.apple.tccd.system",
        // Clipboard and keychain.
        "com.apple.pasteboard.1", "com.apple.SecurityServer", "com.apple.securityd.xpc",
    ]
    private static let downloaders = ["com.apple.nsurlsessiond", "com.apple.nsurlsessiond.NSURLSessionProxyService"]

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
        // Git stops without the user's global config (name, email); read only, and skipped when absent.
        let readableFiles = policy.readableFiles.flatMap { url -> [String] in
            guard let spellings = try? Self.protectedSpellings(url), FileManager.default.isReadableFile(atPath: url.path) else { return [] }
            return spellings
        }
        let fileGrants = grants.filter { $0.0.kind == .file }

        var parameters: [String] = []
        func parameter(_ path: String) -> String {
            let key = "PATH_\(parameters.count)"
            parameters.append("-D\(key)=\(path)")
            return "(param \"\(key)\")"
        }
        func anyOf(_ filters: [String]) -> String { "(require-any \(filters.joined(separator: " ")))" }
        let temporary = Self.temporaryItems.map { ["(subpath \(parameter($0)))"] } ?? []

        var sections = ["(version 1)", "(allow default)"]
        let writable = Set(writes).sorted().map { "(subpath \(parameter($0)))" } +
            fileGrants.filter { $0.0.access == .write }.map { "(literal \(parameter($0.1)))" } + temporary +
            ["(literal \"/dev/null\")", "(literal \"/dev/tty\")", "(literal \"/dev/dtracehelper\")", "(subpath \"/dev/fd\")"]
        sections.append("(deny file-write* (require-not \(anyOf(writable))))")
        let readable = Set(reads + writes).sorted().map { "(subpath \(parameter($0)))" } +
            (readableFiles + fileGrants.map(\.1)).map { "(literal \(parameter($0)))" } + temporary
        let privateRoots = Self.privateRoots.map { "(subpath \(parameter($0)))" }
        // Contents and folder listings only: metadata stays readable so `cd` and path lookups
        // through the home folder to the workspace keep working.
        sections.append("(deny file-read-data file-read-xattr (require-all \(anyOf(privateRoots)) (require-not \(anyOf(readable)))))")
        for (_, path) in fileGrants.filter({ $0.0.access == .write }) {
            sections.append("(deny file-write-create (require-all (literal \(parameter(path))) (vnode-type DIRECTORY)))")
        }
        if !policy.networkAllowed {
            sections += ["(deny network-outbound (remote ip) (remote unix-socket))", "(deny network-inbound (local ip))",
                         "(deny mach-lookup \(Self.downloaders.map { "(global-name \"\($0)\")" }.joined(separator: " ")))"]
        }
        sections += ["(deny appleevent-send)", "(deny job-creation)",
                     "(deny mach-lookup \(Self.deniedServices.map { "(global-name \"\($0)\")" }.joined(separator: " ")))",
                     // Web content may load remote resources through WebKit's own networking process.
                     "(deny mach-lookup (xpc-service-name \"com.apple.WebKit.Networking\"))"]
        // Late explicit denies override everything above.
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
        // Codex: these fcntls mutate files even through read-only descriptors.
        sections.append("(deny system-fcntl (fcntl-command 80 110))")
        text = sections.joined(separator: "\n")
        self.parameters = parameters
    }

    func arguments(command: [String]) -> [String] { ["-p", text] + parameters + ["--"] + command }

    private static func contains(_ root: String, _ path: String) -> Bool {
        root == "/" || root == path || path.hasPrefix(root + "/")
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

    fileprivate static func canonical(_ path: String) throws -> String {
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
