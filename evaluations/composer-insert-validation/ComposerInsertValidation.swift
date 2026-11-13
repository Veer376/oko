import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Security

// Scratch measurement executable. Preflight must succeed before any UI access.
// No permission-request APIs, application activation, field reads or input here.

func signingIdentity(_ pid: pid_t) -> [String: Any] {
    var code: SecCode?
    let lookup = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code)
    guard lookup == errSecSuccess, let code else { return ["lookupOSStatus": lookup] }
    var staticCode: SecStaticCode?
    let staticStatus = SecCodeCopyStaticCode(code, [], &staticCode)
    guard staticStatus == errSecSuccess, let staticCode else {
        return ["lookupOSStatus": lookup, "staticCodeOSStatus": staticStatus]
    }
    var raw: CFDictionary?
    let status = SecCodeCopySigningInformation(staticCode, [], &raw)
    guard status == errSecSuccess, let info = raw as? [String: Any] else {
        return ["lookupOSStatus": lookup, "signingInfoOSStatus": status]
    }
    var result: [String: Any] = ["lookupOSStatus": lookup, "signingInfoOSStatus": status]
    for (output, key) in [("identifier", kSecCodeInfoIdentifier), ("teamIdentifier", kSecCodeInfoTeamIdentifier)] {
        if let value = info[key as String] as? String { result[output] = value }
    }
    if let value = info[kSecCodeInfoMainExecutable as String] as? URL { result["executable"] = value.path }
    return result
}

func processLine(_ pid: pid_t) -> (parent: pid_t, executable: String)? {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    // Never collect argv: it can contain unrelated private user data.
    task.arguments = ["-p", String(pid), "-o", "ppid=", "-o", "comm="]
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return nil }
    let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    let parts = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        .split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
    guard task.terminationStatus == 0, parts.count == 2, let parent = pid_t(parts[0]) else { return nil }
    return (parent, String(parts[1]))
}

func processChain() -> [[String: Any]] {
    var pid = getpid(), seen = Set<pid_t>(), result: [[String: Any]] = []
    while pid > 0, result.count < 12, seen.insert(pid).inserted {
        guard let line = processLine(pid) else { break }
        result.append(["pid": pid, "parentPID": line.parent, "executable": line.executable,
                       "signingIdentity": signingIdentity(pid)])
        pid = line.parent
    }
    return result
}

func appMetadata(_ name: String, _ identifier: String, _ fallback: String) -> [String: Any] {
    let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
        ?? (FileManager.default.fileExists(atPath: fallback) ? URL(fileURLWithPath: fallback) : nil)
    guard let resolved, let bundle = Bundle(url: resolved) else {
        return ["name": name, "requestedBundleID": identifier, "installed": false]
    }
    let info = bundle.infoDictionary ?? [:]
    return ["name": name, "installed": true, "path": resolved.path,
            "bundleID": bundle.bundleIdentifier ?? identifier,
            "version": info["CFBundleShortVersionString"] as? String ?? "unknown",
            "build": info["CFBundleVersion"] as? String ?? "unknown"]
}

func writeJSON(_ value: Any, to url: URL) throws {
    var data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    data.append(0x0a)
    try data.write(to: url, options: .atomic)
}

func preflight(output: URL) throws -> Bool {
    // These queries do not show a permission dialog or mutate TCC.
    let ax = AXIsProcessTrusted()
    let screen = CGPreflightScreenCaptureAccess()
    let postEvents = CGPreflightPostEventAccess()
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    let chain = processChain()
    let apps = [
        appMetadata("TextEdit", "com.apple.TextEdit", "/System/Applications/TextEdit.app"),
        appMetadata("Notes", "com.apple.Notes", "/System/Applications/Notes.app"),
        appMetadata("Mail", "com.apple.mail", "/System/Applications/Mail.app"),
        appMetadata("Google Chrome (fixture and Gmail)", "com.google.Chrome", "/Applications/Google Chrome.app"),
        appMetadata("Slack", "com.tinyspeck.slackmacgap", "/Applications/Slack.app"),
        appMetadata("WhatsApp", "net.whatsapp.WhatsApp", "/Applications/WhatsApp.app")
    ]
    let report: [String: Any] = [
        "schemaVersion": 1,
        "stage": "preflight",
        "recordedAt": Date().ISO8601Format(),
        "localTimeZone": "Asia/Kolkata",
        "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
        "architecture": "arm64",
        "harness": ["pid": getpid(), "parentPID": getppid(), "executable": executable,
                    "signingIdentity": signingIdentity(getpid())],
        "permissions": ["accessibilityTrusted": ax, "screenRecordingTrusted": screen,
                        "eventPostingTrusted": postEvents,
                        "queryingProcessID": getpid(),
                        "responsiblePermissionHolder": "unknown: public preflight APIs report effective access, not the TCC responsible identity",
                        "permissionPromptRequested": false, "permissionsChanged": false],
        "processAncestry": chain,
        "apps": apps,
        "status": ax && screen ? "READY_FOR_USER_CONFIRMATION" : "STOPPED_PERMISSION_GATE",
        "stopReasons": ([ax ? nil : "Accessibility is not trusted for the harness execution context.",
                         screen ? nil : "Screen Recording is not trusted for the harness execution context."] as [String?]).compactMap { $0 },
        "uiAccessed": false, "inputPosted": false, "clipboardAccessed": false,
        "limitation": "Effective trust is measured for this scratch process, not the signed Oko app."
    ]
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    try writeJSON(report, to: output.appendingPathComponent("preflight.json"))
    let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: data, as: UTF8.self))
    return ax && screen
}

@main
struct ComposerInsertValidationCLI {
static func main() async {
do {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.first == "serve", args.count == 3, args[1] == "--bundle" {
        try await AXHarness(bundle: args[2], output: URL(fileURLWithPath: "evaluations/composer-insert-validation", isDirectory: true)).serve()
        return
    }
    guard args.first == "preflight", args.count == 1 || (args.count == 3 && args[1] == "--output") else {
        fputs("Usage: composer-insert-validation preflight [--output DIRECTORY] | serve --bundle BUNDLE_ID\n", stderr)
        exit(64)
    }
    let output = URL(fileURLWithPath: args.count == 3 ? args[2] : "evaluations/composer-insert-validation", isDirectory: true)
    exit(try preflight(output: output) ? 0 : 77)
} catch {
    fputs("Preflight failed: \(error)\n", stderr)
    exit(1)
}
}
}
