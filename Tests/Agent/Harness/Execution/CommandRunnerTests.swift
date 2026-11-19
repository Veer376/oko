import Darwin
import Foundation
import XCTest
@testable import Oko

@MainActor
final class CommandRunnerTests: XCTestCase {
    func testExitCodeAndSignalRemainDistinct() async throws {
        let f = try await CommandTestFixture.make()
        let exited = await f.shell("printf output; printf error >&2; exit 37")
        XCTAssertEqual(exited.end, .exited(37)); XCTAssertEqual(exited.stdout.text, "output"); XCTAssertEqual(exited.stderr.text, "error")
        let signalled = await f.shell("kill -TERM $$")
        XCTAssertEqual(signalled.end, .signalled(SIGTERM))
        try assertReaped(exited); try assertReaped(signalled)
    }

    func testTimeoutEscalatesPastIgnoredTERMAndPreservesOutput() async throws {
        let f = try await CommandTestFixture.make()
        // A cold executable launch can exceed 300 ms under build/test load before reaching main().
        let result = await f.run([f.probe.path, "ignore-term"], timeout: .seconds(1))
        XCTAssertEqual(result.end, .timedOut)
        XCTAssertTrue(result.stdout.text.contains("before-timeout"))
        XCTAssertGreaterThanOrEqual(result.duration, .milliseconds(1200))
        XCTAssertLessThan(result.duration, .seconds(5))
        try assertReaped(result)
    }

    func testStopKillsParentChildAndGrandchildWithPartialOutput() async throws {
        let f = try await CommandTestFixture.make()
        let ready = f.work.appendingPathComponent("ready")
        let runner = CommandRunner()
        let task = Task { await runner.run(f.request([f.probe.path, "tree", ready.path], timeout: .seconds(10))) }
        defer { task.cancel() }
        let pids = try await f.waitForFile(ready).split(separator: " ").compactMap { Int32($0) }
        XCTAssertEqual(pids.count, 3)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.end, .stopped); XCTAssertTrue(result.stdout.text.contains("ready-output"))
        XCTAssertLessThan(result.duration, .seconds(5)); XCTAssertTrue(result.issues.isEmpty, "\(result.issues)")
        for pid in pids { XCTAssertEqual(kill(pid, 0), -1); XCTAssertEqual(errno, ESRCH) }
        try assertReaped(result)
        assertSuccess(await runner.run(f.request(["/usr/bin/true"])))
    }

    func testBackgroundPipeHolderReturnsPromptlyAndIsKilled() async throws {
        let f = try await CommandTestFixture.make()
        let result = await f.shell("sleep 60 & echo $!")
        XCTAssertEqual(result.end, .exited(0)); XCTAssertLessThan(result.duration, .seconds(3))
        let pid = try XCTUnwrap(Int32(result.stdout.text.trimmingCharacters(in: .whitespacesAndNewlines)))
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while kill(pid, 0) == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(kill(pid, 0), -1); XCTAssertEqual(errno, ESRCH)
        XCTAssertTrue(result.issues.isEmpty || result.issues == [.outputDrainExpired])
        try assertReaped(result)
    }

    func testSimultaneousFloodKeepsExactHeadTailAndByteCounts() async throws {
        let f = try await CommandTestFixture.make()
        let count = 2 * 1024 * 1024, cap = 1024
        let result = await f.run([f.probe.path, "flood", String(count)], timeout: .seconds(15), cap: cap)
        assertSuccess(result)
        for (output, byte) in [(result.stdout, UInt8(ascii: "o")), (result.stderr, UInt8(ascii: "e"))] {
            XCTAssertEqual(output.head, Data("HEAD".utf8) + Data(repeating: byte, count: cap / 2 - 4))
            XCTAssertEqual(output.tail, Data(repeating: byte, count: cap / 2 - 4) + Data("TAIL".utf8))
            XCTAssertEqual(output.totalBytes, UInt64(count + 8))
            XCTAssertEqual(output.droppedBytes, UInt64(count + 8 - cap))
        }
        XCTAssertEqual(result.combined.totalBytes, UInt64(2 * (count + 8)))
        XCTAssertEqual(result.combined.head.count + result.combined.tail.count, cap)
    }

    func testInvalidUTF8AndZeroAndOddCapsKeepAllFollowingBytes() async throws {
        let f = try await CommandTestFixture.make()
        let result = await f.run([f.probe.path, "invalid-utf8"])
        assertSuccess(result); XCTAssertEqual(result.stdout.text, "a�bé\n"); XCTAssertEqual(result.stdout.totalBytes, 6)
        let zero = await f.run(["/bin/echo", "hello"], cap: 0)
        assertSuccess(zero); XCTAssertEqual(zero.stdout.droppedBytes, 6)
        let odd = await f.run(["/bin/echo", "hello"], cap: 3)
        assertSuccess(odd); XCTAssertEqual(odd.stdout.head, Data("he".utf8)); XCTAssertEqual(odd.stdout.tail, Data("\n".utf8))
    }

    func testInfiniteFloodCannotStarveTimeoutOrExceedCaptureBudget() async throws {
        let f = try await CommandTestFixture.make()
        let result = await f.run(["/usr/bin/yes", "flood"], timeout: .milliseconds(200), cap: 128)
        XCTAssertEqual(result.end, .timedOut); XCTAssertLessThan(result.duration, .seconds(5))
        XCTAssertGreaterThan(result.stdout.totalBytes, 128)
        XCTAssertEqual(result.stdout.head.count + result.stdout.tail.count, 128)
        try assertReaped(result)
    }

    func testNullStdinMakesCatReturnImmediately() async throws {
        let f = try await CommandTestFixture.make()
        let result = await f.run(["/bin/cat"])
        assertSuccess(result); XCTAssertTrue(result.stdout.text.isEmpty); XCTAssertLessThan(result.duration, .seconds(2))
    }

    func testOnlyAllowlistedEnvironmentAndStandardDescriptorsReachChild() async throws {
        let f = try await CommandTestFixture.make()
        // Intentionally inheritable FD models an app socket/credential lock without opening real credentials.
        let inherited = open(f.work.appendingPathComponent("app-held-fixture").path, O_CREAT | O_RDWR, 0600)
        XCTAssertGreaterThanOrEqual(inherited, 3); defer { close(inherited) }
        var environment = f.environment
        environment["OPENAI_API_KEY"] = "synthetic-must-not-inherit"
        environment["DYLD_INSERT_LIBRARIES"] = "synthetic-must-not-inherit"
        environment["CODEX_HOME"] = "synthetic-must-not-inherit"
        let result = await CommandRunner().run(f.request([f.probe.path, "inspect"], environment: environment))
        assertSuccess(result)
        let lines = result.stdout.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(Set(lines.filter { $0.hasPrefix("env:") }), Set(f.environment.map { "env:\($0.key)=\($0.value)" }))
        XCTAssertEqual(lines.filter { $0.hasPrefix("fd:") }, ["fd:0", "fd:1", "fd:2"])
    }

    func testRepeatedRunsDoNotLeakDescriptorsOrZombies() async throws {
        let f = try await CommandTestFixture.make()
        let runner = CommandRunner()
        assertSuccess(await runner.run(f.request(["/usr/bin/true"]))) // warm up libdispatch before counting
        let before = openDescriptors()
        for _ in 0..<30 {
            let result = await runner.run(f.request(["/usr/bin/true"]))
            assertSuccess(result); try assertReaped(result)
        }
        XCTAssertEqual(openDescriptors(), before)
    }

    func testMissingAndNonExecutableProgramsAreStartFailures() async throws {
        let f = try await CommandTestFixture.make()
        let missing = await f.run([f.work.appendingPathComponent("missing").path])
        XCTAssertEqual(missing.end, .couldNotStart(.programUnavailable)); XCTAssertNil(missing.processID)
        let file = f.work.appendingPathComponent("not-executable")
        try Data("exit 0".utf8).write(to: file)
        let denied = await f.run([file.path])
        XCTAssertEqual(denied.end, .couldNotStart(.programUnavailable)); XCTAssertNil(denied.processID)
        let exited = await f.shell("exit 127")
        XCTAssertEqual(exited.end, .exited(127))
    }

    func testCancellationBeforeStartAndAfterCompletionDoesNotAffectNextRun() async throws {
        let f = try await CommandTestFixture.make()
        let runner = CommandRunner()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await runner.run(f.request(["/usr/bin/touch", "must-not-exist"]))
        }
        let cancelled = await task.value
        XCTAssertEqual(cancelled.end, .stopped); XCTAssertNil(cancelled.processID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("must-not-exist").path))
        let completed = Task { await runner.run(f.request(["/usr/bin/true"])) }
        assertSuccess(await completed.value); completed.cancel()
        assertSuccess(await runner.run(f.request(["/usr/bin/true"])))
    }

    func testConcurrentAdmissionIsRefusedAndShutdownWaitsForCleanup() async throws {
        let f = try await CommandTestFixture.make()
        let runner = CommandRunner(), ready = f.work.appendingPathComponent("ready")
        let task = Task { await runner.run(f.request([f.probe.path, "tree", ready.path], timeout: .seconds(10))) }
        defer { task.cancel() }
        _ = try await f.waitForFile(ready)
        let busy = await runner.run(f.request(["/usr/bin/true"]))
        XCTAssertEqual(busy.end, .couldNotStart(.busy))
        await runner.shutdown()
        let stopped = await task.value
        XCTAssertEqual(stopped.end, .stopped); try assertReaped(stopped)
        let closed = await runner.run(f.request(["/usr/bin/true"]))
        XCTAssertEqual(closed.end, .couldNotStart(.shutDown))
        await runner.shutdown()
    }

    private func assertReaped(_ result: CommandResult, file: StaticString = #filePath, line: UInt = #line) throws {
        let pid = try XCTUnwrap(result.processID, file: file, line: line)
        var status: Int32 = 0
        XCTAssertEqual(waitpid(pid, &status, WNOHANG), -1, file: file, line: line)
        XCTAssertEqual(errno, ECHILD, file: file, line: line)
    }

    private func openDescriptors() -> Set<Int32> {
        Set((0..<getdtablesize()).filter { fcntl($0, F_GETFD) >= 0 })
    }
}
