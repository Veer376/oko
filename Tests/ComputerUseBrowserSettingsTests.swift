import CryptoKit
import Foundation
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class ComputerUseBrowserSettingsTests: XCTestCase {
    private struct Fixture {
        let root: URL, profile: URL, manifest: URL, qualification: URL, service: URL, pairing: URL
    }
    private func write(_ value: [String: Any], to url: URL, mode: Int = 0o600) throws {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }
    private func json(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func fixture(qualified: Bool = true, backend: ComputerUseBrowserBackend = .current) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-settings-\(UUID())")
        let service = root.appendingPathComponent("service"), pairing = root.appendingPathComponent("paired")
        try FileManager.default.createDirectory(at: service, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: pairing, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let manifest = root.appendingPathComponent("release.json"), profile = root.appendingPathComponent("connection.json")
        let qualification = URL(fileURLWithPath: manifest.path + ".qualification.json")
        let f = Fixture(root: root, profile: profile, manifest: manifest, qualification: qualification, service: service, pairing: pairing)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try write(["version": 1, "release": "fixture-release"], to: manifest)
        try write(["extensionId": "fixture", "pairedProfileId": "profile-A"], to: pairing.appendingPathComponent("config.json"))
        try write(["version": 1, "provider": "upstream", "release": "fixture-adapter", "files": ["dist/server.js": String(repeating: "a", count: 64)],
                   "browserMode": backend.rawValue, "configurationGeneration": UUID().uuidString,
                   "browserPairingRoot": pairing.path, "selectedApps": ["com.example.fixture"],
                   "openclaw": ["manifestPath": manifest.path, "serviceRoot": service.path]], to: profile)
        if qualified { try qualify(f) }
        return f
    }
    private func qualify(_ f: Fixture) throws {
        let digest = SHA256.hash(data: try Data(contentsOf: f.manifest)).map { String(format: "%02x", $0) }.joined()
        try write(["version": 1, "suite": "companion-browser-everyday-v1", "status": "passed", "manifestSHA256": digest,
                   "adapterRelease": try XCTUnwrap(try json(f.profile)["release"] as? String)], to: f.qualification)
    }
    private func configuration(_ f: Fixture) -> ComputerUseConfiguration {
        .init(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [], environment: [:], profileURL: f.profile)
    }

    private func enableTrial(_ f: Fixture) throws {
        var value = try json(f.profile)
        let digest = SHA256.hash(data: try Data(contentsOf: f.manifest)).map { String(format: "%02x", $0) }.joined()
        value["openclawTrial"] = ["version": 1, "status": "experimental", "manifestSHA256": digest,
                                  "adapterRelease": value["release"] as! String]
        try write(value, to: f.profile)
    }
    func testExperimentalTrialSelectsAndRollsBackWithoutClaimingQualification() async throws {
        let f = try fixture(qualified: false)
        try enableTrial(f)
        let before = ComputerUseInstallation.browserSettings(at: f.profile)
        XCTAssertTrue(before.openClawSelectable); XCTAssertFalse(before.openClawQualified)
        XCTAssertTrue(before.openClawTitle.contains("experimental"))
        let selected = try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: {}, checkAdmission: {})
        XCTAssertEqual(selected.backend, .openClaw); XCTAssertFalse(selected.openClawQualified)
        let restored = try await ComputerUseInstallation.changeBrowserBackend(.current, at: f.profile, disconnect: {}, checkAdmission: {})
        XCTAssertEqual(restored.backend, .current)
    }
    func testExperimentalTrialExpiresWhenEitherReleaseChanges() throws {
        let f = try fixture(qualified: false)
        try enableTrial(f)
        var value = try json(f.profile); value["release"] = "different"; try write(value, to: f.profile)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawSelectable)
        try enableTrial(f)
        try write(["version": 1, "release": "different-browser"], to: f.manifest)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawSelectable)
    }
    func testTrialRevokedDuringRetirementCannotSelect() async throws {
        let f = try fixture(qualified: false)
        try enableTrial(f)
        do {
            _ = try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: {
                var value = try self.json(f.profile); value.removeValue(forKey: "openclawTrial"); try self.write(value, to: f.profile)
            }, checkAdmission: {})
            XCTFail("Revoked trial selected")
        } catch { XCTAssertEqual(ComputerUseInstallation.browserSettings(at: f.profile).backend, .current) }
    }

    func testQualificationIsUnavailableByDefaultAndCannotDisconnectOrChangeSelection() async throws {
        let f = try fixture(qualified: false), before = try Data(contentsOf: f.profile)
        let state = ComputerUseInstallation.browserSettings(at: f.profile)
        XCTAssertEqual(state.backend, .current); XCTAssertTrue(state.configurationAvailable); XCTAssertFalse(state.openClawQualified)
        var disconnected = false
        do {
            _ = try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: { disconnected = true }, checkAdmission: {})
            XCTFail("An unqualified backend was selected")
        } catch { XCTAssertTrue(error is ComputerUseBrowserSettingsFailure) }
        XCTAssertFalse(disconnected); XCTAssertEqual(try Data(contentsOf: f.profile), before)
    }

    func testQualificationDoesNotSurviveAdapterReplacementOrAnUnboundGate() throws {
        let f = try fixture()
        XCTAssertTrue(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        var profile = try json(f.profile)
        profile["release"] = "replacement-adapter"; try write(profile, to: f.profile)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        try qualify(f)
        XCTAssertTrue(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        var gate = try json(f.qualification); gate.removeValue(forKey: "adapterRelease")
        try write(gate, to: f.qualification)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
    }

    func testQualificationRequiresExactPrivateManifestGateAndServiceRoot() throws {
        let f = try fixture()
        XCTAssertTrue(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        try write(["version": 1, "release": "changed-release"], to: f.manifest)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        try qualify(f)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.qualification.path)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        try qualify(f)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.service.path)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.service.path)
        var gate = try json(f.qualification); gate["suite"] = "partial-smoke"; try write(gate, to: f.qualification)
        XCTAssertFalse(ComputerUseInstallation.browserSettings(at: f.profile).openClawQualified)
    }

    func testSwitchWaitsForExactDisconnectAndPreservesBothConfigurations() async throws {
        let f = try fixture(), original = try json(f.profile), before = try Data(contentsOf: f.profile)
        let entered = expectation(description: "disconnect entered")
        var release: CheckedContinuation<Void, Never>?
        let task = Task {
            try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: {
                await withCheckedContinuation { continuation in release = continuation; entered.fulfill() }
            }, checkAdmission: {})
        }
        await fulfillment(of: [entered], timeout: 2)
        XCTAssertEqual(try Data(contentsOf: f.profile), before)
        release?.resume(); let selected = try await task.value
        XCTAssertEqual(selected.backend, .openClaw); XCTAssertTrue(selected.openClawQualified)
        let updated = try json(f.profile)
        XCTAssertNotEqual(updated["configurationGeneration"] as? String, original["configurationGeneration"] as? String)
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(updated["configurationGeneration"] as? String)))
        XCTAssertEqual(updated["browserPairingRoot"] as? String, original["browserPairingRoot"] as? String)
        XCTAssertEqual(updated["openclaw"] as? [String: String], original["openclaw"] as? [String: String])
        XCTAssertEqual(updated["selectedApps"] as? [String], ["com.example.fixture"])
        let permissions = try FileManager.default.attributesOfItem(atPath: f.profile.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        let rolledBack = try await ComputerUseInstallation.changeBrowserBackend(.current, at: f.profile, disconnect: {}, checkAdmission: {})
        XCTAssertEqual(rolledBack.backend, .current)
        XCTAssertNotEqual(try json(f.profile)["configurationGeneration"] as? String, updated["configurationGeneration"] as? String)
        XCTAssertEqual(try json(f.profile)["openclaw"] as? [String: String], original["openclaw"] as? [String: String])
    }

    func testFailedCleanupLeavesSelectionAndGenerationUnchanged() async throws {
        let f = try fixture(), before = try Data(contentsOf: f.profile)
        do {
            _ = try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile,
                disconnect: { throw ComputerUseFailure.cleanupUnconfirmed }, checkAdmission: {})
            XCTFail("Failed cleanup changed the browser")
        } catch { XCTAssertEqual(error as? ComputerUseFailure, .cleanupUnconfirmed) }
        XCTAssertEqual(try Data(contentsOf: f.profile), before)
    }

    func testCancelledSwitchDoesNotCommitAfterLateDisconnectCompletion() async throws {
        let f = try fixture(), before = try Data(contentsOf: f.profile), entered = expectation(description: "disconnect entered")
        var release: CheckedContinuation<Void, Never>?
        let task = Task {
            try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: {
                await withCheckedContinuation { continuation in release = continuation; entered.fulfill() }
            }, checkAdmission: {})
        }
        await fulfillment(of: [entered], timeout: 2)
        task.cancel(); release?.resume()
        do { _ = try await task.value; XCTFail("Cancelled switch committed") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: f.profile), before)
    }

    func testLateOperationCannotCommitAfterAdmissionGenerationChanges() async throws {
        let f = try fixture(), before = try Data(contentsOf: f.profile), entered = expectation(description: "disconnect entered")
        var release: CheckedContinuation<Void, Never>?, admitted = true
        let task = Task {
            try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: {
                await withCheckedContinuation { continuation in release = continuation; entered.fulfill() }
            }, checkAdmission: { if !admitted { throw ComputerUseFailure.retired } })
        }
        await fulfillment(of: [entered], timeout: 2)
        admitted = false; release?.resume()
        do { _ = try await task.value; XCTFail("Retired operation committed") } catch { XCTAssertEqual(error as? ComputerUseFailure, .retired) }
        XCTAssertEqual(try Data(contentsOf: f.profile), before)
    }

    func testProfileChangeDuringRetirementIsPreservedRatherThanOverwritten() async throws {
        let f = try fixture()
        do {
            _ = try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile, disconnect: {
                var changed = try self.json(f.profile); changed["selectedApps"] = ["com.example.changed"]; try self.write(changed, to: f.profile)
            }, checkAdmission: {})
            XCTFail("Overwrote a changed profile")
        } catch { XCTAssertTrue(error is ComputerUseBrowserSettingsFailure) }
        let after = try json(f.profile)
        XCTAssertEqual(after["browserMode"] as? String, "paired"); XCTAssertEqual(after["selectedApps"] as? [String], ["com.example.changed"])
    }

    func testQualificationRemovedDuringRetirementPreventsCommit() async throws {
        let f = try fixture(), before = try Data(contentsOf: f.profile)
        do {
            _ = try await ComputerUseInstallation.changeBrowserBackend(.openClaw, at: f.profile,
                disconnect: { try FileManager.default.removeItem(at: f.qualification) }, checkAdmission: {})
            XCTFail("Qualification disappeared before commit")
        } catch { XCTAssertTrue(error is ComputerUseBrowserSettingsFailure) }
        XCTAssertEqual(try Data(contentsOf: f.profile), before)
    }

    func testAlreadySelectedUnavailableOpenClawDoesNotFallBackToCurrent() throws {
        let f = try fixture(qualified: false, backend: .openClaw)
        try FileManager.default.removeItem(at: f.manifest)
        let state = ComputerUseInstallation.browserSettings(at: f.profile)
        XCTAssertEqual(state.backend, .openClaw); XCTAssertFalse(state.openClawQualified)
        XCTAssertTrue(state.status.contains("Native computer use remains available"))
        XCTAssertNoThrow(try configuration(f).launchRevision())
    }

    func testLaunchRevisionIncludesStableManifestAndGateButExcludesEphemeralServiceFiles() throws {
        let f = try fixture(backend: .openClaw), config = configuration(f), first = try config.launchRevision()
        try write(["url": "http://127.0.0.1:12345", "token": "fixture-only"], to: f.service.appendingPathComponent("connection.json"))
        XCTAssertEqual(try config.launchRevision(), first)
        try write(["version": 1, "release": "next-release"], to: f.manifest)
        let changed = try config.launchRevision(); XCTAssertNotEqual(changed, first)
        try qualify(f); XCTAssertNotEqual(try config.launchRevision(), changed)
        try FileManager.default.removeItem(at: f.manifest)
        let unavailable = try config.launchRevision(); XCTAssertNotEqual(unavailable, first); XCTAssertEqual(try config.launchRevision(), unavailable)
        try FileManager.default.createSymbolicLink(at: f.manifest, withDestinationURL: f.profile)
        XCTAssertEqual(try config.launchRevision(), unavailable)
    }

    func testLaunchTimeoutFollowsTheSameProfileSnapshotAcrossBackendChanges() throws {
        let f = try fixture(), config = configuration(f)
        let current = try config.launchSnapshot()
        XCTAssertEqual(current.requestTimeout, .seconds(40))
        XCTAssertEqual(current.revision, try config.launchRevision())
        var value = try json(f.profile)
        value["browserMode"] = "openclaw-api"
        try write(value, to: f.profile)
        let openClaw = try config.launchSnapshot()
        XCTAssertEqual(openClaw.requestTimeout, .seconds(120))
        XCTAssertNotEqual(openClaw.revision, current.revision)
        XCTAssertEqual(openClaw.revision, try config.launchRevision())
        value["browserMode"] = "paired"
        try write(value, to: f.profile)
        XCTAssertEqual(try config.launchSnapshot().requestTimeout, .seconds(40))
        XCTAssertEqual(try config.launchSnapshot().revision, current.revision)
    }

    func testBackendTimeoutPreservesExplicitLargerTransportBudgetAndNativeConfiguration() throws {
        let f = try fixture(backend: .openClaw)
        var config = configuration(f)
        config.requestTimeout = .seconds(150)
        XCTAssertEqual(try config.launchSnapshot().requestTimeout, .seconds(150))
        config.profileURL = nil
        config.requestTimeout = .seconds(3)
        XCTAssertEqual(try config.launchSnapshot().requestTimeout, .seconds(3))
        XCTAssertNil(try config.launchSnapshot().revision)
    }

    func testMissingOpenClawReleaseDoesNotPreventActualHostNativeAdmission() async throws {
        let f = try fixture(qualified: false, backend: .openClaw)
        try FileManager.default.removeItem(at: f.manifest)
        let server = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/computer_use_server.py")
        let config = ComputerUseConfiguration(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [server.path],
            environment: ["COMPUTER_USE_FIXTURE_ROOT": f.root.path], requestTimeout: .seconds(3), profileURL: f.profile)
        let bridge = ComputerUseBridge(configuration: config), run = ComputerUseRun(id: UUID())
        try await bridge.begin(run, policy: .init())
        let result = try await bridge.execute("js", arguments: .object(["code": .string("echo")]),
            context: .init(runID: run.id, threadID: "fixture", turnID: "fixture"))
        XCTAssertFalse(result.array.isEmpty)
        try await bridge.end(run); try await bridge.shutdown()
    }
}
