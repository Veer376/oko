import Foundation
import UniformTypeIdentifiers

/// What an `open` block asks Oko to open, decided before anything opens. Every rule about what
/// may be opened lives here, and nothing here opens anything.
enum OpenTarget: Equatable, Sendable {
    /// An http or https page, for the default browser.
    case web(URL)
    /// A System Settings pane.
    case settings(URL)
    /// An app installed in one of the Applications folders.
    case application(URL)
    /// A folder, for Finder.
    case folder(URL)
    /// A document, for the default app of its type.
    case document(URL)

    var url: URL {
        switch self {
        case .web(let url), .settings(let url), .application(let url), .folder(let url), .document(let url): url
        }
    }
}

/// Why an `open` block opened nothing. Diagnostics record this, never the item itself.
enum OpenRefusal: String, Error, Codable, Sendable, Equatable {
    case empty
    /// More than one line. One block names one item.
    case severalItems
    /// A link Oko does not open, such as `mailto:`, `shortcuts:` or `vscode:`.
    case unsupportedLink
    /// A path that starts neither at `/` nor at `~`.
    case relativePath
    case notFound
    /// An app outside the Applications folders, such as one just downloaded.
    case applicationOutsideApplications
    /// Something that runs, installs or unpacks when opened: a script, an installer, a disk
    /// image, an archive, a configuration profile or a shortcut.
    case runsOrInstalls
    /// Not a document, folder or app, such as a link file or a file of unknown type.
    case notADocument
}

/// Where opening is allowed. Tests supply their own folders.
struct OpenRules: Sendable {
    var home: URL
    /// Apps open only from inside these folders.
    var applicationFolders: [URL]

    static var standard: OpenRules {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return .init(home: home, applicationFolders: [URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"), home.appendingPathComponent("Applications")])
    }
}

extension OpenTarget {
    /// Decides what `body`, the text of an `open` block, may open. Checked in order: one item,
    /// then links, then paths. For a file, refusal wins over every allow.
    static func resolve(_ body: String, rules: OpenRules = .standard) -> Result<OpenTarget, OpenRefusal> {
        let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let line = lines.first else { return .failure(.empty) }
        guard lines.count == 1 else { return .failure(.severalItems) }
        let text = unwrapped(line)
        if text.hasPrefix("/") { return file(text, rules: rules) }
        if text == "~" || text.hasPrefix("~/") { return file(rules.home.path + String(text.dropFirst()), rules: rules) }
        switch scheme(of: text) {
        case "http"?, "https"?:
            guard let url = URL(string: text), url.host?.isEmpty == false else { return .failure(.unsupportedLink) }
            return .success(.web(url))
        case "x-apple.systempreferences"?:
            guard let url = URL(string: text) else { return .failure(.unsupportedLink) }
            return .success(.settings(url))
        case "file"?:
            guard let url = URL(string: text), url.isFileURL, url.path.hasPrefix("/") else { return .failure(.unsupportedLink) }
            return file(url.path, rules: rules)
        case nil:
            return .failure(.relativePath)
        default:
            return .failure(.unsupportedLink)
        }
    }

    /// One pair of quotes, backticks or angle brackets around the item is not part of it.
    private static func unwrapped(_ text: String) -> String {
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("`", "`"), ("<", ">"), ("“", "”"), ("‘", "’")]
        guard text.count > 1, let first = text.first, let last = text.last,
              pairs.contains(where: { $0.0 == first && $0.1 == last }) else { return text }
        return String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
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

    /// Types that run, install, unpack or change settings when opened. They are refused even
    /// where macOS also calls them text, as it does for scripts and configuration profiles.
    private static let runsOrInstalls: [UTType] = [.executable, .script, .diskImage, .archive] +
        ["com.apple.mobileconfig", "com.apple.shortcut", "com.apple.installer-package-archive",
         "com.apple.terminal.settings", "com.apple.automator-workflow"].compactMap { UTType($0) }

    private static func file(_ path: String, rules: OpenRules) -> Result<OpenTarget, OpenRefusal> {
        let given = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: given.path) else { return .failure(.notFound) }
        // A link is judged by what it leads to: a "paper.pdf" that points at a script is a script.
        let url = given.resolvingSymlinksInPath()
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey, .isApplicationKey])
        let type = values?.contentType
        if values?.isApplication == true || type?.conforms(to: .application) == true {
            let folders = rules.applicationFolders.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
            let inside = folders.contains { url.path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
            return inside ? .success(.application(url)) : .failure(.applicationOutsideApplications)
        }
        if let type, runsOrInstalls.contains(where: { type.conforms(to: $0) }) { return .failure(.runsOrInstalls) }
        if values?.isDirectory == true, values?.isPackage != true { return .success(.folder(url)) }
        if let type, type.conforms(to: .content) { return .success(.document(url)) }
        return .failure(.notADocument)
    }
}
