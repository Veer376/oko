import Foundation
import UniformTypeIdentifiers

/// Classifies local items and checks the app that would receive a document.
enum OpenFile {
    private static let refusedTypes: [UTType] = [
        "com.sun.java-archive", "com.apple.installer-package", "com.apple.installer-package-archive",
        "com.apple.mobileconfig", "com.apple.shortcut", "com.apple.automator-workflow", "com.apple.terminal.settings",
        "com.apple.systempreference.prefpane", "com.apple.systempreference.screen-saver", "com.apple.plugin",
        "public.x509-certificate", "com.rsa.pkcs-12", "com.rsa.pkcs-7",
    ].compactMap { UTType($0) }
    // Some of these types have no registered UTI on a Mac without their associated app.
    private static let refusedExtensions: Set<String> = [
        "jar", "pkg", "mpkg", "mobileconfig", "shortcut", "workflow", "terminal",
        "prefpane", "saver", "plugin", "bundle", "appex", "xpc", "kext", "component", "qlgenerator",
        "cer", "crt", "der", "pem", "p12", "pfx", "p7b", "p7c", "p7s", "certsigningrequest",
    ]
    private static let linkExtensions: Set<String> = ["webloc", "fileloc", "inetloc", "url"]
    private static let linkTypes: [UTType] = [.aliasFile] +
        ["com.apple.internet-location", "com.microsoft.internet-shortcut"].compactMap { UTType($0) }
    // Some apps execute or forward files even though their declared role is Viewer or Editor.
    private static let fileLaunchers: Set<String> = [
        "com.apple.terminal", "org.python.pythonlauncher", "com.apple.javalauncher",
        "com.apple.finder", "com.apple.installer", "com.apple.keychainaccess",
    ]

    static func chosenApplication(at path: String, rules: OpenRules) -> Result<URL, OpenRefusal> {
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isApplicationKey, .contentTypeKey]),
              isApplication(values), let bundle = Bundle(url: url), bundle.bundleIdentifier?.isEmpty == false,
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path) else {
            return .failure(.invalidApplication)
        }
        return rules.allowsApplication(at: url) ? .success(url) : .failure(.applicationOutsideApplications)
    }

    static func resolve(_ path: String, application: URL?, rules: OpenRules) -> Result<OpenTarget, OpenRefusal> {
        // A link is judged by its destination, including the destination app's location.
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: url.path) else { return .failure(.notFound) }
        guard let values = try? url.resourceValues(forKeys: [
            .contentTypeKey, .isDirectoryKey, .isPackageKey, .isApplicationKey, .isRegularFileKey,
        ]) else { return .failure(.notADocument) }
        let type = values.contentType
        let ext = url.pathExtension.lowercased()
        let scriptBundle = type?.identifier == "com.apple.applescript.script-bundle"
        let script = scriptBundle || type?.conforms(to: .script) == true
        if isApplication(values) {
            guard application == nil else { return .failure(.applicationNotSupported) }
            return rules.allowsApplication(at: url) ? .success(.application(url)) : .failure(.applicationOutsideApplications)
        }
        if refusedExtensions.contains(ext) ||
            refusedTypes.contains(where: { type?.conforms(to: $0) == true }) ||
            (type?.conforms(to: .executable) == true && !script) {
            return .failure(.runsOrInstalls)
        }
        if linkExtensions.contains(ext) || linkTypes.contains(where: { type?.conforms(to: $0) == true }) {
            return .failure(.notADocument)
        }
        if values.isDirectory == true, values.isPackage != true { return .success(.folder(url, application: application)) }
        guard values.isRegularFile == true || values.isPackage == true else { return .failure(.notADocument) }

        let text: Bool
        if type == nil || type == .data || type?.isDynamic == true {
            guard values.isRegularFile == true, isTextFile(url) else { return .failure(.notADocument) }
            text = true
        } else {
            text = script || type?.conforms(to: .text) == true
            guard text || type == .propertyList || type?.conforms(to: .content) == true ||
                type?.conforms(to: .archive) == true || type?.conforms(to: .diskImage) == true else {
                return .failure(.notADocument)
            }
        }
        if let application {
            guard let app = safeFileHandler(application) else { return .failure(.unsafeApplication) }
            return .success(.document(url, application: app))
        }
        // Pass the checked app to the opener. Letting Launch Services choose again could pick
        // a different handler and bypass the check.
        if let app = safeFileHandler(rules.applications.defaultForFile(url)) {
            return .success(.document(url, application: app))
        }
        if text, let app = safeFileHandler(rules.applications.defaultForPlainText()) {
            return .success(.document(url, application: app))
        }
        return .failure(.noSafeApplication)
    }

    private static func isApplication(_ values: URLResourceValues) -> Bool {
        values.isDirectory == true &&
            (values.isApplication == true || values.contentType?.conforms(to: .applicationBundle) == true)
    }

    private static func safeFileHandler(_ candidate: URL?) -> URL? {
        guard let app = candidate?.resolvingSymlinksInPath() else { return nil }
        guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier?.lowercased(),
              !fileLaunchers.contains(id) else { return nil }
        let types = bundle.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        guard !types.contains(where: { ($0["CFBundleTypeRole"] as? String)?.lowercased() == "shell" }) else { return nil }
        return app
    }

    private static func isTextFile(_ url: URL) -> Bool {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        let encoding: String.Encoding
        if bytes.starts(with: [0x00, 0x00, 0xfe, 0xff]) || bytes.starts(with: [0xff, 0xfe, 0x00, 0x00]) {
            encoding = .utf32
        } else if bytes.starts(with: [0xfe, 0xff]) || bytes.starts(with: [0xff, 0xfe]) {
            encoding = .utf16
        } else {
            encoding = .utf8
        }
        guard let text = String(data: bytes, encoding: encoding) else { return false }
        return text.unicodeScalars.allSatisfy {
            switch $0.value {
            case 0x09...0x0d: true
            case 0...0x1f, 0x7f...0x9f: false
            default: true
            }
        }
    }
}
