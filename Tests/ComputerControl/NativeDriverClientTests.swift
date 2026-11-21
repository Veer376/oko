import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import Oko

@MainActor
final class NativeDriverClientTests: XCTestCase {
    private func fixture(mode: String = "normal", timeout: Duration = .seconds(3), trackShutdown: Bool = true) throws -> (NativeDriverClient, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-direct-driver-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let script = TestPaths.fixture("native_driver_server.py")
        var config = NativeDriverConfiguration(executable: URL(fileURLWithPath: "/usr/bin/python3"),
                                              environment: ["HOME": root.path, "PATH": "/usr/bin:/bin", "PRIVATE_TOKEN": "excluded"])
        config.arguments = [script.path, root.path, mode] + config.arguments
        config.requestTimeout = timeout
        let client = NativeDriverClient(configuration: config)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        if trackShutdown { addTeardownBlock { try? await client.shutdown() } }
        return (client, root)
    }
    private func calls(_ root: URL) -> [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    private func waitFor(_ name: String, in root: URL) async throws {
        for _ in 0..<300 {
            if calls(root).contains(name) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Fixture did not admit \(name)")
        throw NativeDriverFailure(reason: .timedOut, delivery: .notDispatched)
    }
    private func assertReaped(_ root: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let pids = try String(contentsOf: root.appendingPathComponent("pids"), encoding: .utf8).split(separator: "\n").compactMap { Int32($0) }
        for pid in pids { XCTAssertEqual(kill(pid, 0), -1, "Child is still alive", file: file, line: line) }
    }

    func testConcurrentStartupUsesOneSessionAndShutdownReapsItsChild() async throws {
        let (client, root) = try fixture(mode: "fragmented")
        async let a = client.session()
        async let b = client.session()
        let (first, second) = try await (a, b)
        XCTAssertEqual(first, second)
        XCTAssertEqual(calls(root).filter { $0 == "initialize" }.count, 1)
        XCTAssertEqual(calls(root).filter { $0 == "start_session" }.count, 1)
        let result = try await client.call("environment", session: first).toolData
        XCTAssertEqual(result["HOME"], .string(root.path))
        XCTAssertEqual(result["DO_NOT_TRACK"], .string("1"))
        XCTAssertEqual(result["CUA_DRIVER_RS_TELEMETRY_ENABLED"], .string("0"))
        XCTAssertEqual(result["CUA_DRIVER_RS_UPDATE_CHECK"], .string("false"))
        XCTAssertEqual(result["PRIVATE_TOKEN"], .null)
        async let closeA: Void = client.shutdown()
        async let closeB: Void = client.shutdown()
        _ = try await (closeA, closeB)
        XCTAssertEqual(calls(root).filter { $0 == "end_session" }.count, 1)
        try assertReaped(root)
        do { _ = try await client.session(); XCTFail("Shutdown was not terminal") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .notDispatched) }
    }

    func testOutOfOrderResponsesAndNotificationsKeepTheirRequestOwners() async throws {
        let (client, _) = try fixture()
        let session = try await client.session()
        async let a = client.call("first", session: session)
        async let b = client.call("second", session: session)
        let (first, second) = try await (a, b)
        XCTAssertEqual(first.toolData["name"], .string("first"))
        XCTAssertEqual(second.toolData["name"], .string("second"))
        let refused = try await client.call("click", session: session)
        XCTAssertEqual(refused["isError"], .bool(true))
        XCTAssertEqual(refused.toolData["effect"], .string("refused"))
        XCTAssertEqual(refused.toolData["delivery"]["mode"], .string("background"))
        let discarded = try await client.call("stderr", session: session)
        XCTAssertEqual(discarded.toolData["ok"], .bool(true))
    }

    func testRevokedGrantOrStoppedCallRefusesAtPipeBeforeAnyInputFrame() async throws {
        for revoke in [true, false] {
            let (client, root) = try fixture()
            let session = try await client.session()
            let grant = ResourcePermissionLease(), admission = NativeDriverAdmission()
            admission.authorize(grant)
            if revoke { grant.invalidate() } else { admission.fence() }
            do { _ = try await client.call("click", session: session, admission: admission); XCTFail("Driver accepted fenced input") }
            catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .notDispatched) }
            XCTAssertFalse(admission.wasSent); XCTAssertFalse(calls(root).contains("click"))
        }
    }

    func testRevocationAfterPartialPipeWriteKeepsUnknownDelivery() async throws {
        let (client, root) = try fixture(mode: "blocked-input")
        let session = try await client.session()
        let grant = ResourcePermissionLease(), admission = NativeDriverAdmission()
        admission.authorize(grant)
        // Larger than the pipe; this fixture stops reading after startup.
        let call = Task { try await client.call("click", arguments: ["payload": .string(String(repeating: "x", count: 1024 * 1024))],
                                              session: session, admission: admission) }
        for _ in 0..<300 {
            if admission.wasSent { break }; try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(admission.wasSent)
        grant.invalidate()
        do { _ = try await call.value; XCTFail("Partially sent input survived revocation") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .unknown) }
        XCTAssertFalse(calls(root).contains("click"), "The fixture never read the partial frame; the client must still report uncertainty")
    }

    func testCrashAndMalformedReplyNeverReplayAndRequireFreshSession() async throws {
        for tool in ["die", "malformed"] {
            let (client, root) = try fixture()
            let prior = try await client.session()
            do { _ = try await client.call(tool, session: prior); XCTFail("Expected lost response") }
            catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .unknown) }
            let next = try await client.session()
            XCTAssertNotEqual(prior, next)
            do { _ = try await client.call("click", session: prior); XCTFail("Stale capture session was accepted") }
            catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .notDispatched) }
            XCTAssertEqual(calls(root).filter { $0 == tool }.count, 1)
            XCTAssertFalse(calls(root).contains("click"))
            try await client.shutdown()
            try assertReaped(root)
        }
    }

    func testTimeoutRetiresBlockedChildBeforeReconnection() async throws {
        // The fixture blocks the request for 60 seconds. Allow normal Python
        // startup and reconnection time so only the blocked request expires.
        let (client, root) = try fixture()
        let session = try await client.session()
        do { _ = try await client.call("blocked", session: session); XCTFail("Expected timeout") }
        catch { XCTAssertEqual(error as? NativeDriverFailure, .init(reason: .timedOut, delivery: .unknown)) }
        let next = try await client.session()
        XCTAssertNotEqual(session, next)
        XCTAssertEqual(calls(root).filter { $0 == "blocked" }.count, 1)
        try await client.shutdown()
        try assertReaped(root)
    }

    func testCancellationFencesFurtherCallsAndReapsBeforeRecovery() async throws {
        let (client, root) = try fixture()
        let session = try await client.session()
        let running = Task { try await client.call("blocked", session: session) }
        try await waitFor("blocked", in: root)
        running.cancel()
        do { _ = try await client.call("click", session: session); XCTFail("Input after cancellation") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .notDispatched) }
        do { _ = try await running.value; XCTFail("Cancelled call returned output") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .unknown) }
        _ = try await client.session()
        XCTAssertFalse(calls(root).contains("click"))
        try await client.shutdown()
        try assertReaped(root)
    }

    func testStartupCancellationAndIdentityFailuresNeverStartInput() async throws {
        for mode in ["stalled-start", "foreign", "missing-fork-tool"] {
            let (client, root) = try fixture(mode: mode)
            let opening = Task { try await client.session() }
            if mode == "stalled-start" {
                try await waitFor("initialize", in: root)
                opening.cancel()
            }
            do { _ = try await opening.value; XCTFail("Invalid startup succeeded") } catch { }
            try? await client.shutdown()
            XCTAssertFalse(calls(root).contains("start_session"))
            try assertReaped(root)
        }
    }

    func testBadCleanupReceiptIsReportedEvenWhenChildExited() async throws {
        let (client, root) = try fixture(mode: "bad-cleanup")
        _ = try await client.session()
        do { try await client.shutdown(); XCTFail("Expected unconfirmed cleanup") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.reason, .cleanupUnconfirmed) }
        try assertReaped(root)
    }

    func testShutdownDuringAnAdmittedCallFencesInputAndWaitsForReaping() async throws {
        let (client, root) = try fixture()
        let session = try await client.session()
        let running = Task { try await client.call("blocked", session: session) }
        try await waitFor("blocked", in: root)
        let shutdown = Task { try await client.shutdown() }
        do { _ = try await running.value; XCTFail("Retired call returned output") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .unknown) }
        do { _ = try await client.call("click", session: session); XCTFail("Shutdown admitted input") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.delivery, .notDispatched) }
        do { try await shutdown.value; XCTFail("Forced cleanup was reported as graceful") }
        catch { XCTAssertEqual((error as? NativeDriverFailure)?.reason, .cleanupUnconfirmed) }
        XCTAssertFalse(calls(root).contains("click"))
        try assertReaped(root)
    }

    func testSessionFieldsAndLifecycleToolsCannotBeOverridden() async throws {
        let (client, root) = try fixture()
        let session = try await client.session()
        for (tool, fields): (String, [String: NativeDriverValue]) in [
            ("end_session", [:]), ("start_session", [:]),
            ("click", ["session": .string("foreign")]), ("click", ["_session_id": .string("foreign")])
        ] {
            do { _ = try await client.call(tool, arguments: fields, session: session); XCTFail("Reserved identity accepted") }
            catch { XCTAssertEqual(error as? NativeDriverFailure, .init(reason: .invalidRequest, delivery: .notDispatched)) }
        }
        XCTAssertFalse(calls(root).contains("click"))
        XCTAssertFalse(calls(root).contains("end_session"))
    }

    func testBundledResolutionRequiresMatchingAttestationAndExactHelper() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-driver-bundle-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = root.appendingPathComponent("Contents/Helpers/cua-driver")
        let record = root.appendingPathComponent("Contents/Resources/CuaDriver/manifest.json")
        XCTAssertThrowsError(try NativeDriverConfiguration.bundled(in: root))
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data("fixture binary".utf8)
        try bytes.write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let manifest = NativeDriverValue.object([
            "source": .object(["repository": .string("https://github.com/Veer376/cua")]),
            "bundled_binary_sha256": .string(hash)
        ])
        try JSONEncoder().encode(manifest).write(to: record)
        XCTAssertEqual(try NativeDriverConfiguration.bundled(in: root).arguments, ["mcp", "--direct"])
        try Data("modified".utf8).write(to: helper)
        XCTAssertThrowsError(try NativeDriverConfiguration.bundled(in: root))
        try FileManager.default.removeItem(at: helper)
        try FileManager.default.createSymbolicLink(at: helper, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        XCTAssertThrowsError(try NativeDriverConfiguration.bundled(in: root))
    }

    func testReleasingIdleOwnerClosesAndReapsItsChild() async throws {
        var client: NativeDriverClient?
        let root: URL
        (client, root) = try fixture(trackShutdown: false)
        _ = try await client?.session()
        let pid = try XCTUnwrap(Int32(String(contentsOf: root.appendingPathComponent("pids"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        client = nil
        for _ in 0..<500 {
            if kill(pid, 0) == -1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try assertReaped(root)
    }
}
