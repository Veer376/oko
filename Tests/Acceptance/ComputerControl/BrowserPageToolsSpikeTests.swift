import AppKit
import ApplicationServices
import Foundation
import XCTest
@testable import Oko

/// Microscopic Step 2 spike: tests `cua-driver`'s built-in browser page tools
/// (`--grant existing-profile`) inside the signed Oko app host to answer:
/// 1. Can signed Oko (and its posix_spawn child `cua-driver`) read Chrome's `DevToolsActivePort`?
/// 2. What does `get_browser_state` + `browser_prepare` return on live Chrome, and how fast is it?
@MainActor
final class BrowserPageToolsSpikeTests: XCTestCase {
    /// `evaluations/browser-benchmark/results` in this checkout, four folders up from this file.
    private static let results = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        .appendingPathComponent("evaluations/browser-benchmark/results").path

    func testPageToolsExistingProfileSpike() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_PAGE_TOOLS_SPIKE"] == "1" else {
            throw XCTSkip("Opt-in Step 2 spike; set OKO_RUN_PAGE_TOOLS_SPIKE=1")
        }

        let outputURL = URL(fileURLWithPath: env["OKO_PAGE_TOOLS_SPIKE_OUT"]
            ?? Self.results + "/page-tools-spike.json")
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var report: [String: JSONValue] = [
            "axTrusted": .bool(AXIsProcessTrusted()),
            "screenCapture": .bool(CGPreflightScreenCaptureAccess())
        ]

        // 1. Direct read probe on Chrome's DevToolsActivePort from inside signed Oko.app.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let activePortURL = home.appendingPathComponent("Library/Application Support/Google/Chrome/DevToolsActivePort")
        let chromeDirURL = home.appendingPathComponent("Library/Application Support/Google/Chrome")
        do {
            let entries = try FileManager.default.contentsOfDirectory(atPath: chromeDirURL.path)
            report["chromeDirReadable"] = .bool(true)
            report["chromeDirContainsDevToolsActivePort"] = .bool(entries.contains("DevToolsActivePort"))
        } catch let error as NSError {
            report["chromeDirReadable"] = .bool(false)
            report["chromeDirError"] = .string("\(error.domain) code=\(error.code): \(error.localizedDescription)")
        }
        do {
            let data = try Data(contentsOf: activePortURL)
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            report["devToolsActivePortReadable"] = .bool(true)
            report["devToolsActivePortLineCount"] = .integer(lines.count)
            report["devToolsActivePortHasPort"] = .bool(Int(lines.first ?? "") != nil)
        } catch let error as NSError {
            report["devToolsActivePortReadable"] = .bool(false)
            report["devToolsActivePortError"] = .string("\(error.domain) code=\(error.code): \(error.localizedDescription)")
        }

        // 2. Locate running Google Chrome process.
        guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first else {
            report["chromeRunning"] = .bool(false)
            try write(report, to: outputURL)
            XCTFail("Google Chrome is not running")
            return
        }
        report["chromeRunning"] = .bool(true)
        report["chromePID"] = .integer(Int(chrome.processIdentifier))

        // 3. Spawn bundled cua-driver with `--grant existing-profile`.
        var config = try NativeDriverConfiguration.bundled()
        config.arguments = ["mcp", "--direct", "--grant", "existing-profile"]
        config.requestTimeout = .seconds(35)
        let driver = NativeDriverClient(configuration: config)
        defer { Task { try? await driver.shutdown() } }

        let session = try await driver.session()

        func callDriver(_ name: String, _ args: [String: NativeDriverValue]) async -> (ms: Int, value: NativeDriverValue?, error: String?) {
            let started = ContinuousClock.now
            do {
                let res = try await driver.call(name, arguments: args, session: session, admission: nil)
                let dur = started.duration(to: .now).components
                let ms = max(0, Int(dur.seconds) * 1000 + Int(dur.attoseconds / 1_000_000_000_000_000))
                return (ms, res, nil)
            } catch {
                let dur = started.duration(to: .now).components
                let ms = max(0, Int(dur.seconds) * 1000 + Int(dur.attoseconds / 1_000_000_000_000_000))
                return (ms, nil, String(describing: error))
            }
        }

        let windowsRes = await callDriver("list_windows", ["pid": .integer(Int(chrome.processIdentifier))])
        report["listWindowsMS"] = .integer(windowsRes.ms)
        report["listWindowsError"] = windowsRes.error.map(JSONValue.string) ?? .null
        let windows = windowsRes.value?.toolData["windows"].array ?? []
        report["chromeWindowCount"] = .integer(windows.count)
        guard let firstWindowID = windows.first?["window_id"].int else {
            report["error"] = .string("No Chrome window returned by list_windows")
            try write(report, to: outputURL)
            return
        }
        report["chromeWindowID"] = .integer(firstWindowID)

        // 4. Read-only bind attempt: get_browser_state(pid, window_id).
        let bind1 = await callDriver("get_browser_state", [
            "pid": .integer(Int(chrome.processIdentifier)),
            "window_id": .integer(firstWindowID)
        ])
        report["initialBindMS"] = .integer(bind1.ms)
        report["initialBindIsError"] = .bool(bind1.value?["isError"] == .bool(true))
        report["initialBindData"] = (bind1.value?.toolData).map { toJSON($0) } ?? .null
        report["initialBindError"] = bind1.error.map(JSONValue.string) ?? .null

        // 5. If caller opted into prepare, run browser_prepare.
        let shouldPrepare = env["OKO_PAGE_TOOLS_PREPARE"] == "1"
        if shouldPrepare {
            let prep = await callDriver("browser_prepare", [
                "pid": .integer(Int(chrome.processIdentifier)),
                "window_id": .integer(firstWindowID),
                "strategy": .object(["kind": .string("existing_profile")]),
                "delivery_mode": .string("foreground")
            ])
            report["prepareMS"] = .integer(prep.ms)
            report["prepareIsError"] = .bool(prep.value?["isError"] == .bool(true))
            report["prepareData"] = (prep.value?.toolData).map { toJSON($0) } ?? .null
            report["prepareError"] = prep.error.map(JSONValue.string) ?? .null

            let bind2 = await callDriver("get_browser_state", [
                "pid": .integer(Int(chrome.processIdentifier)),
                "window_id": .integer(firstWindowID)
            ])
            report["postPrepareBindMS"] = .integer(bind2.ms)
            report["postPrepareBindIsError"] = .bool(bind2.value?["isError"] == .bool(true))
            report["postPrepareBindData"] = (bind2.value?.toolData).map { toJSON($0) } ?? .null

            if let targetID = bind2.value?.toolData["target_id"].string,
               let tabID = bind2.value?.toolData["tabs"].array.first(where: { $0["active"] == .bool(true) })?["tab_id"].string
                    ?? bind2.value?.toolData["tabs"].array.first?["tab_id"].string {
                let snap = await callDriver("get_browser_state", [
                    "target_id": .string(targetID),
                    "tab_id": .string(tabID),
                    "snapshot_format": .string("semantic_v2")
                ])
                report["snapshotMS"] = .integer(snap.ms)
                report["snapshotIsError"] = .bool(snap.value?["isError"] == .bool(true))
                report["snapshotRefCount"] = .integer(snap.value?.toolData["refs"].array.count ?? 0)
                report["snapshotComplete"] = .bool(snap.value?.toolData["snapshot"]["complete"] == .bool(true))
            }
        }

        try await driver.shutdown()
        try write(report, to: outputURL)
    }

    private func write(_ dict: [String: JSONValue], to url: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(JSONValue.object(dict)).write(to: url)
    }

    private func toJSON(_ v: NativeDriverValue) -> JSONValue {
        switch v {
        case .object(let d): return .object(d.mapValues(toJSON))
        case .array(let a): return .array(a.map(toJSON))
        case .string(let s): return .string(s)
        case .integer(let i): return .integer(i)
        case .number(let n): return .number(n)
        case .bool(let b): return .bool(b)
        case .null: return .null
        }
    }
}
