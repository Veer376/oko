import Darwin
import Foundation

/// What a `copy_to_clipboard` block puts on the clipboard, decided before anything is written.
enum ClipboardContent: Equatable, Sendable {
    /// The block's body, exactly.
    case text(String)
    /// Files or folders at their real locations. Pasting one attaches or copies it.
    case files([URL])
}

/// Why a `copy_to_clipboard` block copied nothing. Diagnostics record this, never the content.
enum ClipboardRefusal: String, Error, Codable, Sendable, Equatable {
    case empty
    /// An option other than `files` on the opening line.
    case invalidFormat
    case tooManyFiles
    /// A web or other link where a file or folder path belongs.
    case notAPath
    /// A path that starts neither at `/` nor at `~`.
    case relativePath
    case notFound
    /// Oko's own data or the ChatGPT login, which commands cannot reach either.
    case protected
}

/// What may be copied as a file. Tests supply their own home and protected folders.
struct ClipboardRules: Sendable {
    var home: URL
    /// Never copied, nor anything inside them.
    var protectedFolders: [URL]

    @MainActor static var standard: ClipboardRules {
        .init(home: FileManager.default.homeDirectoryForCurrentUser,
              protectedFolders: ResourcePermissionStore.defaultProtectedPaths)
    }
}

extension ClipboardContent {
    /// Files per block. A paste rarely needs more, and a runaway answer cannot fill the clipboard.
    static let fileLimit = 5

    /// The block's body as text, or with `files` as one path per line.
    static func resolve(_ body: String, files: Bool, rules: ClipboardRules) -> Result<ClipboardContent, ClipboardRefusal> {
        guard files else {
            return body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .failure(.empty) : .success(.text(body))
        }
        let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return .failure(.empty) }
        guard lines.count <= fileLimit else { return .failure(.tooManyFiles) }
        var urls: [URL] = []
        for line in lines {
            switch file(HostActionItem.unwrapped(line), rules: rules) {
            case .failure(let refusal): return .failure(refusal)
            case .success(let url): if !urls.contains(url) { urls.append(url) }
            }
        }
        return .success(.files(urls))
    }

    private static func file(_ text: String, rules: ClipboardRules) -> Result<URL, ClipboardRefusal> {
        let path: String
        if text.hasPrefix("/") {
            path = text
        } else if text == "~" || text.hasPrefix("~/") {
            path = rules.home.path + text.dropFirst()
        } else if let url = URL(string: text), let scheme = url.scheme {
            guard scheme.lowercased() == "file", url.path.hasPrefix("/") else { return .failure(.notAPath) }
            path = url.path
        } else {
            return .failure(.relativePath)
        }
        // The real path, with links resolved and letter case as stored, so a protected folder
        // cannot be reached through another spelling.
        guard let real = canonical(path) else { return .failure(.notFound) }
        let isProtected = rules.protectedFolders.contains { folder in
            guard let root = canonical(folder.path) else { return false }
            return real == root || real.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
        return isProtected ? .failure(.protected) : .success(URL(fileURLWithPath: real))
    }

    private static func canonical(_ path: String) -> String? {
        guard let pointer = realpath(path, nil) else { return nil }
        defer { free(pointer) }
        return String(cString: pointer)
    }
}
