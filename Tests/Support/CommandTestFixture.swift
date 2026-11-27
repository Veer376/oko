import Darwin
import Foundation
import XCTest
@testable import Oko

final class CommandTestFixture: Sendable {
    let root: URL
    let work: URL
    let outside: URL
    let probe: URL
    let environment: [String: String]

    static func make() async throws -> CommandTestFixture {
        try CommandTestFixture()
    }

    private init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-command-tests-" + UUID().uuidString).resolvingSymlinksInPath()
        work = root.appendingPathComponent("work")
        outside = root.appendingPathComponent("outside")
        probe = work.appendingPathComponent("probe")
        environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": work.path, "USER": "fixture", "LOGNAME": "fixture",
                       "SHELL": "/bin/sh", "TMPDIR": work.appendingPathComponent("Temporary").path, "LANG": "C", "LC_ALL": "C"]
        do {
            for dir in [work, outside, work.appendingPathComponent("Temporary")] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let product = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("OkoCommandProbe")
            try FileManager.default.copyItem(at: product, to: probe)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func request(_ args: [String], timeout: Duration = .seconds(5), cap: Int = 8192,
                 environment: [String: String]? = nil) -> CommandRequest {
        .init(arguments: args, workingDirectory: work, environment: environment ?? self.environment,
              timeout: timeout, outputByteLimit: cap)
    }

    func run(_ args: [String], timeout: Duration = .seconds(5), cap: Int = 8192) async -> CommandResult {
        await CommandRunner().run(request(args, timeout: timeout, cap: cap))
    }

    func shell(_ script: String, _ args: [String] = []) async -> CommandResult {
        await run(["/bin/sh", "-c", script, "fixture"] + args)
    }

    func directory(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func waitForFile(_ url: URL) async throws -> String {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if let value = try? String(contentsOf: url, encoding: .utf8), !value.isEmpty { return value }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "CommandFixtureReadiness", code: 1)
    }
}

func assertSuccess(_ result: CommandResult, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(result.end, .exited(0), result.stderr.text, file: file, line: line)
    XCTAssertTrue(result.issues.isEmpty, "\(result.issues)", file: file, line: line)
}
