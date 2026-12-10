import Foundation

/// What the `open` tool is allowed to open, decided before anything opens.
enum OpenTarget: Equatable, Sendable {
    /// An http or https page, with an optional chosen app.
    case web(URL, application: URL? = nil)
    /// A System Settings pane.
    case settings(URL)
    /// An app installed in one of the Applications folders.
    case application(URL)
    /// A folder, for Finder or a chosen app.
    case folder(URL, application: URL? = nil)
    /// A document and the app the rules approved to receive it.
    case document(URL, application: URL)

    var url: URL {
        switch self {
        case .web(let url, _), .settings(let url), .application(let url), .folder(let url, _), .document(let url, _): url
        }
    }
}

/// Why an `open` call opened nothing. Diagnostics record this, never the item itself.
enum OpenRefusal: String, Error, Codable, Sendable, Equatable {
    case empty
    /// More than one target, such as a target with a line break in it.
    case severalItems
    /// Something other than one target and its optional app.
    case invalidFormat
    /// The chosen app is not a valid installed app bundle.
    case invalidApplication
    /// Settings links and app launches already have a destination.
    case applicationNotSupported
    /// A link Oko does not open, such as `mailto:`, `shortcuts:` or `vscode:`.
    case unsupportedLink
    /// A path that starts neither at `/` nor at `~`.
    case relativePath
    case notFound
    /// An app outside the Applications folders, such as one just downloaded.
    case applicationOutsideApplications
    /// A program, installer or other file that can run or change settings when opened.
    case runsOrInstalls
    /// Not a document, folder or app, such as a link file or a file of unknown type.
    case notADocument
    /// The file is allowed, but there is no app Oko can hand it to safely.
    case noSafeApplication
    /// The chosen app can run files.
    case unsafeApplication
}

/// Where opening is allowed. Tests supply their own folders.
struct OpenRules: Sendable {
    var home: URL
    /// Apps open only from inside these folders.
    var applicationFolders: [URL]
    /// System apps installed at known paths outside those folders.
    var individualApplications: [URL] = []
    var applications: OpenApplications = .workspace

    static var standard: OpenRules {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return .init(
            home: home,
            applicationFolders: [
                URL(fileURLWithPath: "/Applications"),
                URL(fileURLWithPath: "/System/Applications"),
                URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
                home.appendingPathComponent("Applications"),
            ],
            individualApplications: [
                URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                // On recent macOS, /Applications/Safari.app is a symlink into the system app volume.
                URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Safari.app"),
            ]
        )
    }

    func allowsApplication(at url: URL) -> Bool {
        if individualApplications.contains(where: { $0.resolvingSymlinksInPath().path == url.path }) { return true }
        return applicationFolders.contains { folder in
            let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
            return url.path.hasPrefix(path.hasSuffix("/") ? path : path + "/")
        }
    }

    /// Finds an installed `.app` bundle matching a bare app name (such as `"Notes"` or `"Notes.app"`)
    /// in `individualApplications` or `applicationFolders` (including one level of subfolders such as
    /// `Utilities`). Symlinks are returned unresolved so `OpenFile` judges their real destination.
    func application(named name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return nil }
        let baseName = name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
        guard !baseName.isEmpty else { return nil }
        let targetFileName = baseName + ".app"
        let fileManager = FileManager.default

        for url in individualApplications where matchesAppName(url, baseName: baseName) {
            if isAppBundle(at: url, fileManager: fileManager) { return url }
        }

        for folder in applicationFolders {
            let direct = folder.appendingPathComponent(targetFileName, isDirectory: true)
            if isAppBundle(at: direct, fileManager: fileManager) { return direct }

            guard let children = try? fileManager.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for child in children where matchesAppName(child, baseName: baseName) {
                if isAppBundle(at: child, fileManager: fileManager) { return child }
            }

            for child in children where isSearchableSubfolder(child) {
                let nested = child.appendingPathComponent(targetFileName, isDirectory: true)
                if isAppBundle(at: nested, fileManager: fileManager) { return nested }
                guard let subchildren = try? fileManager.contentsOfDirectory(
                    at: child,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for subchild in subchildren where matchesAppName(subchild, baseName: baseName) {
                    if isAppBundle(at: subchild, fileManager: fileManager) { return subchild }
                }
            }
        }
        return nil
    }

    private func matchesAppName(_ url: URL, baseName: String) -> Bool {
        url.pathExtension.caseInsensitiveCompare("app") == .orderedSame &&
            url.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(baseName) == .orderedSame
    }

    private func isSearchableSubfolder(_ url: URL) -> Bool {
        guard url.pathExtension.caseInsensitiveCompare("app") != .orderedSame else { return false }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    private func isAppBundle(at url: URL, fileManager: FileManager) -> Bool {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: resolved.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        guard let bundle = Bundle(url: resolved),
              bundle.bundleIdentifier?.isEmpty == false,
              let executable = bundle.executableURL,
              fileManager.isExecutableFile(atPath: executable.path) else {
            return false
        }
        return true
    }
}

extension OpenTarget {
    /// Resolves one item, and an optional `with: <app>` second line, before handing either to the opener.
    static func resolve(_ body: String, rules: OpenRules = .standard) -> Result<OpenTarget, OpenRefusal> {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // Single-item blocks have always allowed blank lines around the item.
        let items = lines.filter { !$0.isEmpty }
        guard let item = items.first else { return .failure(.empty) }
        if item.hasPrefix("with:") { return .failure(.invalidFormat) }
        if items.count == 1 { return resolveItem(HostActionItem.unwrapped(item), application: nil, rules: rules) }
        guard lines.count <= 2 else { return .failure(.severalItems) }
        guard lines[1].hasPrefix("with:") else { return .failure(.invalidFormat) }
        let rawApp = HostActionItem.unwrapped(String(lines[1].dropFirst("with:".count)).trimmingCharacters(in: .whitespaces))
        let appPath: String
        if rawApp.hasPrefix("/") {
            appPath = rawApp
        } else if let found = rules.application(named: rawApp) {
            appPath = found.path
        } else {
            return .failure(.invalidApplication)
        }
        return OpenFile.chosenApplication(at: appPath, rules: rules).flatMap {
            resolveItem(HostActionItem.unwrapped(item), application: $0, rules: rules)
        }
    }

    private static func resolveItem(_ text: String, application: URL?, rules: OpenRules) -> Result<OpenTarget, OpenRefusal> {
        guard !text.isEmpty else { return .failure(.empty) }
        if text.hasPrefix("/") { return OpenFile.resolve(text, application: application, rules: rules) }
        if text == "~" || text.hasPrefix("~/") {
            return OpenFile.resolve(rules.home.path + String(text.dropFirst()), application: application, rules: rules)
        }
        switch scheme(of: text) {
        case "http"?, "https"?:
            guard let url = URL(string: text), url.host?.isEmpty == false else { return .failure(.unsupportedLink) }
            return .success(.web(url, application: application))
        case "x-apple.systempreferences"?:
            guard application == nil else { return .failure(.applicationNotSupported) }
            guard let url = URL(string: text) else { return .failure(.unsupportedLink) }
            return .success(.settings(url))
        case "file"?:
            guard let url = URL(string: text), url.isFileURL, url.path.hasPrefix("/") else { return .failure(.unsupportedLink) }
            return OpenFile.resolve(url.path, application: application, rules: rules)
        case nil:
            if let app = rules.application(named: text) {
                return OpenFile.resolve(app.path, application: application, rules: rules)
            }
            return .failure(.relativePath)
        default:
            return .failure(.unsupportedLink)
        }
    }

    /// The lowercased scheme of a link: an ASCII letter, then letters, digits, `+`, `-` or `.`,
    /// up to the first colon.
    private static func scheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = text[..<colon].lowercased()
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789+-.")
        guard let first = scheme.first, first.isASCII, first.isLetter, scheme.allSatisfy(allowed.contains) else { return nil }
        return scheme
    }
}
