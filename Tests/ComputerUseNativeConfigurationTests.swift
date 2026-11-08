import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Verifies native launch configuration and rejects obsolete extension profiles.
@MainActor
final class ComputerUseNativeConfigurationTests: XCTestCase {
    private func setupProfile(_ fields: [String: Any] = [:]) throws -> (URL, ComputerUseConfiguration) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("native-profile-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let profile = directory.appendingPathComponent("connection.json")
        var values: [String: Any] = ["version": 1, "provider": "upstream", "release": "native-test"]
        fields.forEach { values[$0.key] = $0.value }
        try JSONSerialization.data(withJSONObject: values).write(to: profile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profile.path)
        return (directory, ComputerUseConfiguration(executable: URL(fileURLWithPath: "/usr/bin/python3"),
            arguments: [], environment: [:], requestTimeout: .seconds(23), profileURL: profile))
    }

    func testNativeProfileRevisionChangesWithScopeAndKeepsTimeout() throws {
        let (directory, configuration) = try setupProfile(["selectedApps": ["com.example.one"]])
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = try configuration.launchSnapshot()
        XCTAssertEqual(initial.requestTimeout, .seconds(23))
        let profile = directory.appendingPathComponent("connection.json")
        let updated: [String: Any] = ["version": 1, "provider": "upstream", "release": "native-test",
                                      "selectedApps": ["com.example.two"]]
        try JSONSerialization.data(withJSONObject: updated).write(to: profile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profile.path)
        XCTAssertNotEqual(initial.revision, try configuration.launchRevision())
    }

    func testObsoleteBrowserConfigurationIsRejectedBeforeNativeLaunch() throws {
        for key in ["browserMode", "browserPairingRoot", "openclaw", "openclawTrial", "chromeExecutable"] {
            let (directory, configuration) = try setupProfile([key: "obsolete"])
            defer { try? FileManager.default.removeItem(at: directory) }
            XCTAssertThrowsError(try configuration.launchSnapshot(), "Should reject: \(key)")
        }
    }

    func testSymlinkNativeProfileIsRejected() throws {
        let (directory, configuration) = try setupProfile()
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = directory.appendingPathComponent("connection.json")
        let other = directory.appendingPathComponent("other.json")
        try FileManager.default.moveItem(at: profile, to: other)
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: other)
        XCTAssertThrowsError(try configuration.launchSnapshot())
    }
}
