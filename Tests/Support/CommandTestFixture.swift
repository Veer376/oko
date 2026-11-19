import Darwin
import Foundation
import XCTest
@testable import Oko

/// Probe once per test host. A nested Seatbelt failure is a skip, never a successful boundary test.
private actor CommandSandboxProbe {
    static let shared = CommandSandboxProbe()
    private var task: Task<CommandResult, Never>?
    func verify() async throws {
        if task == nil {
            task = Task {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-seatbelt-probe-" + UUID().uuidString)
                do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
                catch { return .empty(.couldNotStart(.invalidRequest)) }
                defer { try? FileManager.default.removeItem(at: root) }
                return await CommandRunner().run(.init(arguments: ["/usr/bin/true"], workingDirectory: root,
                    environment: [:], timeout: .seconds(5), outputByteLimit: 4096, policy: .init(writableFolders: [root])))
            }
        }
        let result = await task!.value
        if result.stderr.text.contains("sandbox-exec: sandbox_apply: Operation not permitted") {
            throw XCTSkip("Nested Seatbelt sandbox: run CommandRunnerTests and CommandSandboxTests outside the agent sandbox. No sandbox boundary was tested.")
        }
        guard result.end == .exited(0) else {
            XCTFail("Real Seatbelt startup probe failed: \(result.end), \(result.stderr.text)")
            throw NSError(domain: "SeatbeltProbe", code: 1)
        }
    }
}

final class CommandTestFixture: Sendable {
    let root: URL
    let work: URL
    let outside: URL
    let probe: URL
    let environment: [String: String]
    var policy: CommandSandboxPolicy { .init(writableFolders: [work]) }

    static func make() async throws -> CommandTestFixture {
        try await CommandSandboxProbe.shared.verify()
        return try CommandTestFixture()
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

    func request(_ args: [String], policy: CommandSandboxPolicy? = nil, timeout: Duration = .seconds(5), cap: Int = 8192,
                 environment: [String: String]? = nil) -> CommandRequest {
        .init(arguments: args, workingDirectory: work, environment: environment ?? self.environment,
              timeout: timeout, outputByteLimit: cap, policy: policy ?? self.policy)
    }

    func run(_ args: [String], policy: CommandSandboxPolicy? = nil, timeout: Duration = .seconds(5), cap: Int = 8192) async -> CommandResult {
        await CommandRunner().run(request(args, policy: policy, timeout: timeout, cap: cap))
    }

    func shell(_ script: String, _ args: [String] = [], policy: CommandSandboxPolicy? = nil) async -> CommandResult {
        await run(["/bin/sh", "-c", script, "fixture"] + args, policy: policy)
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

func assertDenied(_ result: CommandResult, file: StaticString = #filePath, line: UInt = #line) {
    guard case .exited(let status) = result.end else {
        XCTFail("Expected a real sandboxed program exit, got \(result.end)", file: file, line: line); return
    }
    XCTAssertNotEqual(status, 0, result.stdout.text, file: file, line: line)
    XCTAssertFalse(result.stderr.text.contains("sandbox-exec:"), "A launch/profile error is not evidence of a denied operation: \(result.stderr.text)", file: file, line: line)
}
