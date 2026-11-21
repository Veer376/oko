import AppKit
import ApplicationServices
import XCTest
@testable import Oko

@MainActor
final class ComputerUseAppPermissionAcceptanceTests: XCTestCase {
    func testSignedAppAsksOnceForEachNativeOwner() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_APP_PERMISSION_ACCEPTANCE"] == "1" else { throw XCTSkip("Opt-in signed app permission acceptance") }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { throw XCTSkip("Requires Oko’s existing macOS grants") }
        let executable = try XCTUnwrap(env["OKO_CUA_PERMISSION_FIXTURE"])
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_CUA_SCRIPT_RESULT"]))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-permission-windows-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let consent = ComputerUseConsentPanel(); defer { consent.close() }
        var apps: [NSRunningApplication] = []
        var session: ComputerUseScriptSession?
        do {
            var targets: [SceneTarget] = []
            for name in ["One", "Two"] {
                let id = "dev.oko.permission.\(UUID().uuidString)"
                let app = try await launchFixture(name: name, id: id, executable: URL(fileURLWithPath: executable), root: root)
                apps.append(app)
                targets.append(try await target(of: app, bundleID: id))
            }
            var selected = targets[0]
            let live = try ComputerUseScriptDebug.session(access: consent.access) { .success(selected) }
            session = live
            let code = "const image = await cua.screenshot(); return [image.width, image.height];"
            for target in targets {
                selected = target
                let first = Task { await live.evaluate(code) }
                try await consent.allowFixtureApp(target.bundleID)
                try checkImage(await first.value)
                try checkImage(await live.evaluate(code))
            }
            selected = targets[0]
            try checkImage(await live.evaluate(code))
            XCTAssertEqual(consent.cards.count, 2)
            XCTAssertEqual(consent.store.grants.map(\.resource.bundleID), targets.map(\.bundleID))
            XCTAssertTrue(consent.store.grants.allSatisfy { $0.scope == .chat(consent.context.conversationID) })
            XCTAssertTrue(consent.store.pending.isEmpty)
            try await live.shutdown()
            await close(apps)
            try ComputerUseScriptDebug.write(.init(value: .object(["apps": .number(2), "cards": .number(Double(consent.cards.count)),
                "verifiedCaptures": .number(5), "inputToFixtureApps": .number(0)])), to: output)
        } catch {
            try? await session?.shutdown()
            await close(apps); throw error
        }
    }
    private func checkImage(_ result: ScriptCellResult) throws {
        guard result.failure == nil, case .array(let size) = result.value,
              size.count == 2, size.allSatisfy({ ($0.number ?? 0) > 0 }), result.actions.isEmpty else {
            XCTFail("Expected a verified fixture capture without an input action"); throw ComputerUseProcessFailure.unavailable
        }
    }
    private func launchFixture(name: String, id: String, executable: URL, root: URL) async throws -> NSRunningApplication {
        let contents = root.appendingPathComponent("Fixture \(name).app/Contents"), macOS = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let child = macOS.appendingPathComponent("PermissionWindow")
        try FileManager.default.copyItem(at: executable, to: child)
        let info: [String: Any] = ["CFBundleExecutable": child.lastPathComponent, "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": id, "CFBundleName": "Fixture \(name)", "CFBundleVersion": "1", "LSUIElement": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        // Raw posix/Process launch has no NSRunningApplication.launchDate.
        // Use LaunchServices so the same native process-generation check applies.
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false; options.addsToRecentItems = false; options.createsNewApplicationInstance = true
        options.arguments = [String(ProcessInfo.processInfo.processIdentifier)]
        return try await NSWorkspace.shared.openApplication(at: contents.deletingLastPathComponent(), configuration: options)
    }
    private func close(_ apps: [NSRunningApplication]) async {
        for app in apps where !app.isTerminated { app.terminate() }
        for _ in 0..<100 {
            if apps.allSatisfy(\.isTerminated) { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        for app in apps where !app.isTerminated { app.forceTerminate() }
        for _ in 0..<100 {
            if apps.allSatisfy(\.isTerminated) { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(apps.allSatisfy(\.isTerminated), "Owned permission fixtures must exit")
    }
    private func target(of child: NSRunningApplication, bundleID: String) async throws -> SceneTarget {
        for _ in 0..<125 {
            guard !child.isTerminated else { throw ComputerUseProcessFailure.unavailable }
            let pid = child.processIdentifier
            if let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == bundleID, let launch = app.launchDate,
               let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
               let row = NativeWindowCapture.selectWindow(processID: pid, rows: rows), let bounds = NativeWindowCapture.bounds(row),
               let id = row[kCGWindowNumber as String] as? UInt32 {
                return .init(processID: pid, processLaunchedAt: launch, bundleID: bundleID, application: app.localizedName ?? bundleID,
                             windowID: id, title: "Oko disposable permission window", bounds: bounds)
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        let app = NSRunningApplication(processIdentifier: child.processIdentifier)
        let owned = (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { $0[kCGWindowOwnerPID as String] as? Int32 == child.processIdentifier }
        XCTFail("Fixture owner: bundle=\(app?.bundleIdentifier ?? "nil"), launch=\(app?.launchDate != nil), layers=\(owned.compactMap { $0[kCGWindowLayer as String] as? Int }), visible=\(owned.compactMap { $0[kCGWindowIsOnscreen as String] as? Bool })")
        throw ComputerUseProcessFailure.timedOut
    }
}
