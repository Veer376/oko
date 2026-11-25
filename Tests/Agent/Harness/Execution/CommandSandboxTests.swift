import Darwin
import AppKit
import Foundation
import XCTest
@testable import Oko

@MainActor
final class CommandSandboxTests: XCTestCase {
    func testInsideWriteSucceedsOutsideWriteAndReadFail() async throws {
        let f = try await CommandTestFixture.make()
        let secret = f.outside.appendingPathComponent("secret")
        try Data("synthetic-secret".utf8).write(to: secret)
        assertSuccess(await f.shell("printf inside > inside; cat inside"))
        assertDenied(await f.shell("printf outside > \"$1\"", [f.outside.appendingPathComponent("new").path]))
        let read = await f.run(["/bin/cat", secret.path])
        assertDenied(read); XCTAssertFalse(read.stdout.text.contains("synthetic-secret"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.outside.appendingPathComponent("new").path))
    }

    func testSystemFrameworkScriptsRunButCannotDriveOtherApps() async throws {
        let f = try await CommandTestFixture.make()
        let script = await f.run(["/usr/bin/osascript", "-l", "JavaScript", "-e",
                                  "ObjC.import('PDFKit'); $.PDFDocument.alloc.init.pageCount"])
        assertSuccess(script); XCTAssertEqual(script.stdout.text.trimmingCharacters(in: .whitespacesAndNewlines), "0")
        let search = await f.run(["/usr/bin/mdfind", "-count", "-onlyin", f.work.path, "kMDItemFSName == '*'"])
        XCTAssertEqual(search.end, .exited(0), search.stderr.text)
        let driving = await f.run(["/usr/bin/osascript", "-e", "tell application \"Finder\" to count windows"])
        XCTAssertNotEqual(driving.end, .exited(0), "Apple events to other apps must stay denied")
    }

    func testEverydayMacToolsWorkInsideTheBoundary() async throws {
        let f = try await CommandTestFixture.make()
        assertSuccess(await f.shell("printf hello > note.txt && /usr/bin/textutil -convert docx -output note.docx note.txt && test -s note.docx"))
        let html = await f.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", """
            ObjC.import('AppKit'); const d = $('<h1>Hi</h1>').dataUsingEncoding(4);
            $.NSAttributedString.alloc.initWithDataOptionsDocumentAttributesError(d, $({DocumentType: 'NSHTML'}), null, null).string.js
            """], timeout: .seconds(20))
        assertSuccess(html); XCTAssertEqual(html.stdout.text.trimmingCharacters(in: .whitespacesAndNewlines), "Hi")
    }

    func testCommandsCannotOpenAppsSubmitJobsOrUseOkosPrivacyAccess() async throws {
        let f = try await CommandTestFixture.make()
        let app = await f.run(["/usr/bin/open", "-g", "-a", "TextEdit"])
        XCTAssertNotEqual(app.end, .exited(0), "launching an app")
        let url = await f.run(["/usr/bin/open", "-g", "https://example.invalid/"])
        XCTAssertNotEqual(url.end, .exited(0), "opening a URL")
        let label = "com.oko.sandbox-test." + UUID().uuidString, escaped = f.outside.appendingPathComponent("job-ran")
        _ = await f.run(["/bin/launchctl", "submit", "-l", label, "--", "/usr/bin/touch", escaped.path])
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path), "a launchd job runs outside the sandbox")
        _ = try? Process.run(URL(fileURLWithPath: "/bin/launchctl"), arguments: ["remove", label])
        let shot = f.work.appendingPathComponent("screen.png")
        _ = await f.run(["/usr/sbin/screencapture", "-x", shot.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: shot.path), "screen capture through Oko's permission")
        let board = NSPasteboard.general, saved = board.string(forType: .string)
        board.clearContents(); board.setString("oko-sandbox-clipboard-probe", forType: .string)
        defer { board.clearContents(); if let saved { board.setString(saved, forType: .string) } }
        let pasted = await f.run(["/usr/bin/pbpaste"])
        XCTAssertFalse(pasted.stdout.text.contains("oko-sandbox-clipboard-probe"), "reading the clipboard")
    }

    func testReadGrantDoesNotAllowWriting() async throws {
        let f = try await CommandTestFixture.make()
        let file = f.outside.appendingPathComponent("readable")
        try Data("granted".utf8).write(to: file)
        var policy = f.policy; policy.readableFolders = [f.outside]
        assertSuccess(await f.run(["/bin/cat", file.path], policy: policy))
        assertDenied(await f.shell("echo overwritten > \"$1\"", [file.path], policy: policy))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "granted")
    }

    func testStandardPolicyReadsUserSkillsWithoutAllowingWritesOrEscapes() async throws {
        let f = try await CommandTestFixture.make()
        let skills = try f.directory("outside/.agents/skills/example")
        let file = skills.appendingPathComponent("SKILL.md")
        try Data("skill instructions\n".utf8).write(to: file)
        let other = f.outside.appendingPathComponent("private.txt")
        try Data("outside the skill root".utf8).write(to: other)
        let escape = skills.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: other)
        let settings = AgentRuntimeSettings(home: f.root.appendingPathComponent("Codex"), scratch: f.work)
        let policy = CommandSandboxPolicy.standard(settings: settings, userHome: f.outside)

        XCTAssertTrue(try policy.missing([.file(file, access: .read)]).isEmpty)
        XCTAssertEqual(try policy.missing([.file(file, access: .write)]).count, 1)
        assertSuccess(await f.run(["/bin/ls", "-l", file.path], policy: policy))
        let read = await f.run(["/usr/bin/sed", "-n", "1,16p", file.path], policy: policy)
        assertSuccess(read); XCTAssertEqual(read.stdout.text, "skill instructions\n")
        assertDenied(await f.shell("printf changed > \"$1\"", [file.path], policy: policy))
        assertDenied(await f.run(["/bin/cat", other.path], policy: policy))
        assertDenied(await f.run(["/bin/cat", escape.path], policy: policy))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "skill instructions\n")
    }

    func testStandardPolicyAllowsCommandsWhenUserSkillDirectoryIsAbsentOrNotADirectory() async throws {
        let f = try await CommandTestFixture.make()
        let settings = AgentRuntimeSettings(home: f.root.appendingPathComponent("Codex"), scratch: f.work)
        let absent = CommandSandboxPolicy.standard(settings: settings, userHome: f.outside)
        XCTAssertTrue(absent.readableFolders.isEmpty)
        assertSuccess(await f.run(["/usr/bin/true"], policy: absent))

        let skills = SkillCatalog.userDirectory(in: f.outside)
        try FileManager.default.createDirectory(at: skills.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a directory".utf8).write(to: skills)
        let invalid = CommandSandboxPolicy.standard(settings: settings, userHome: f.outside)
        XCTAssertTrue(invalid.readableFolders.isEmpty)
        assertSuccess(await f.run(["/usr/bin/true"], policy: invalid))
    }

    func testBroadReadGrantPreservesNarrowerWriteGrant() async throws {
        let f = try await CommandTestFixture.make()
        let file = f.outside.appendingPathComponent("readable")
        try Data("granted".utf8).write(to: file)
        var policy = f.policy; policy.readableFolders = [f.root]
        assertSuccess(await f.shell("printf writable > file; cat file", policy: policy))
        assertSuccess(await f.run(["/bin/cat", file.path], policy: policy))
        assertDenied(await f.shell("echo overwritten > \"$1\"", [file.path], policy: policy))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "granted")
    }

    func testDenyOverridesParentAndExactGrantsAndCannotBeRenamed() async throws {
        let f = try await CommandTestFixture.make()
        let parent = try f.directory("work/parent"), nested = try f.directory("work/parent/nested")
        let protected = try f.directory("work/parent/nested/protected")
        let file = protected.appendingPathComponent("secret")
        try Data("synthetic-secret".utf8).write(to: file)
        var policy = f.policy
        policy.writableFolders += [f.root, protected]; policy.readableFolders = [f.root, protected]; policy.deniedFolders = [protected]
        assertDenied(await f.run(["/bin/cat", file.path], policy: policy))
        assertDenied(await f.shell("echo changed > \"$1\"", [file.path], policy: policy))
        for source in [protected, nested, parent, f.work] {
            assertDenied(await f.run(["/bin/mv", source.path, f.root.appendingPathComponent("moved").path], policy: policy))
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        }
        assertSuccess(await f.shell("mkdir ordinary; touch ordinary/file; rm ordinary/file; rmdir ordinary", policy: policy))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "synthetic-secret")
    }

    func testMissingProtectedFolderCannotBeCreated() async throws {
        let f = try await CommandTestFixture.make()
        var policy = f.policy
        let protected = f.work.appendingPathComponent("absent")
        policy.deniedFolders = [protected]
        assertDenied(await f.run(["/bin/mkdir", protected.path], policy: policy))
        XCTAssertFalse(FileManager.default.fileExists(atPath: protected.path))
    }

    func testSymlinkEscapesAndSymlinkedWritableGrantsFailClosed() async throws {
        let f = try await CommandTestFixture.make()
        let link = f.work.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.outside)
        assertDenied(await f.shell("echo escaped > escape/new"))
        var policy = f.policy; policy.writableFolders.append(link)
        let invalid = await f.shell("touch marker", policy: policy)
        XCTAssertEqual(invalid.end, .couldNotStart(.invalidPolicy))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("marker").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.outside.appendingPathComponent("new").path))
    }

    func testSymlinkedDeniedFolderProtectsTargetAndLogicalAncestors() async throws {
        let f = try await CommandTestFixture.make()
        let parent = try f.directory("work/parent")
        let link = parent.appendingPathComponent("protected")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.outside)
        let file = f.outside.appendingPathComponent("secret"); try Data("secret".utf8).write(to: file)
        var policy = f.policy; policy.writableFolders = [f.root]; policy.deniedFolders = [link]
        assertDenied(await f.run(["/bin/cat", file.path], policy: policy))
        assertDenied(await f.run(["/bin/mv", parent.path, f.work.appendingPathComponent("moved").path], policy: policy))
        assertDenied(await f.run(["/bin/rm", link.path], policy: policy))
    }

    func testWritableRootAndReadOnlySubtreeCannotBeMoved() async throws {
        let f = try await CommandTestFixture.make()
        let readOnly = try f.directory("work/readonly"), destination = try f.directory("destination")
        var policy = f.policy; policy.readableFolders = [readOnly]; policy.writableFolders += [destination]
        assertDenied(await f.run(["/bin/mv", f.work.path, destination.appendingPathComponent("work").path], policy: policy))
        assertDenied(await f.run(["/bin/mv", readOnly.path, f.work.appendingPathComponent("moved").path], policy: policy))
        assertDenied(await f.shell("touch readonly/new", policy: policy))
    }

    func testRebindingWritableAncestorDoesNotGrantItsNewTarget() async throws {
        let f = try await CommandTestFixture.make()
        let parent = try f.directory("parent"), granted = try f.directory("parent/granted")
        let replacement = try f.directory("replacement"), escaped = try f.directory("replacement/granted")
        let ready = f.work.appendingPathComponent("ready"), go = f.work.appendingPathComponent("go")
        var policy = f.policy; policy.writableFolders += [granted]
        let request = f.request(["/bin/sh", "-c",
            "echo ready > \"$1\"; while ! test -f \"$2\"; do sleep 0.01; done; echo escaped > \"$3\"", "fixture",
            ready.path, go.path, granted.appendingPathComponent("file").path], policy: policy)
        let task = Task { await CommandRunner().run(request) }
        defer { task.cancel() }
        _ = try await f.waitForFile(ready)
        // Host-side mutation after sandbox installation models a concurrent external rename.
        try FileManager.default.moveItem(at: parent, to: f.root.appendingPathComponent("old-parent"))
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: replacement)
        try Data("go".utf8).write(to: go)
        assertDenied(await task.value)
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.appendingPathComponent("file").path))
    }

    func testWorkspaceMetadataRemainsReadOnly() async throws {
        let f = try await CommandTestFixture.make()
        for name in [".agents", ".codex", ".aws"] {
            let directory = try f.directory("work/" + name)
            let marker = directory.appendingPathComponent("fixture"); try Data("ok".utf8).write(to: marker)
            assertSuccess(await f.run(["/bin/cat", marker.path]))
            assertDenied(await f.shell("echo altered > \"$1\"", [marker.path]))
            assertDenied(await f.run(["/bin/mv", directory.path, f.work.appendingPathComponent("moved").path]))
        }
    }

    /// Git reads the user's global config, and `.git` is ordinary content of a folder the agent may edit:
    /// commits and a hook the user asks for both work, whether the repository or a parent was granted.
    func testGitWorksInGrantedRepositoriesWithTheUsersGlobalConfig() async throws {
        let f = try await CommandTestFixture.make()
        let home = try f.directory("home")
        _ = try f.directory("home/.config")
        try Data("[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n".utf8).write(to: home.appendingPathComponent(".gitconfig"))
        let settings = AgentRuntimeSettings(home: f.root.appendingPathComponent("Codex"), scratch: f.work)
        var environment = f.environment; environment["HOME"] = home.path
        func repository(_ path: String) throws -> URL {
            let url = try f.directory(path)
            let setup = Process(); setup.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            setup.arguments = ["init", "-q", url.path]; try setup.run(); setup.waitUntilExit()
            XCTAssertEqual(setup.terminationStatus, 0)
            return url
        }
        func run(_ script: String, in folder: URL, _ policy: CommandSandboxPolicy) async -> CommandResult {
            await CommandRunner().run(f.request(["/bin/sh", "-c", "cd \"$1\" && " + script, "fixture", folder.path],
                                                policy: policy, timeout: .seconds(20), environment: environment))
        }
        let nested = try repository("outside/Projects/atlas"), direct = try repository("outside/Direct")
        let scratch = try repository("work/scratch-repo")
        for (folder, grant) in [(nested, f.outside.appendingPathComponent("Projects")), (direct, direct), (scratch, nil)] {
            var policy = CommandSandboxPolicy.standard(settings: settings, userHome: home)
            if let grant { policy.grants = [try .file(grant, access: .write)] }
            let commit = await run("echo hi > notes.txt && git add notes.txt && git commit -qm 'Add notes' && git log --format=%s", in: folder, policy)
            assertSuccess(commit); XCTAssertTrue(commit.stdout.text.contains("Add notes"), commit.stderr.text)
            assertSuccess(await run("printf '#!/bin/sh\\n' > .git/hooks/pre-commit", in: folder, policy))
            assertDenied(await run("echo changed >> \"$HOME/.gitconfig\"", in: folder, policy))
        }
        // Read only, and never more of the home folder than the config itself.
        assertDenied(await run("ls \"$HOME\"", in: scratch, CommandSandboxPolicy.standard(settings: settings, userHome: home)))
    }

    func testPathParametersHandleQuotesSpacesParenthesesAndUnicode() async throws {
        let f = try await CommandTestFixture.make()
        let path = try f.directory("space \"quote\" (नमस्ते) ; (allow default)")
        var policy = f.policy; policy.writableFolders += [path]
        let profile = try SeatbeltProfile(policy: policy)
        XCTAssertFalse(profile.text.contains(path.lastPathComponent))
        XCTAssertTrue(profile.parameters.contains(where: { $0.hasSuffix(path.path) }))
        assertSuccess(await f.shell("echo ok > \"$1\"; cat \"$1\"", [path.appendingPathComponent("value").path], policy: policy))
        assertDenied(await f.shell("touch \"$1\"", [f.outside.appendingPathComponent("escape").path], policy: policy))
    }

    func testTopLevelTemporaryAliasIsCanonical() async throws {
        let f = try await CommandTestFixture.make()
        let root = URL(fileURLWithPath: "/tmp/oko-alias-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var policy = f.policy; policy.writableFolders += [root]
        let profile = try SeatbeltProfile(policy: policy)
        XCTAssertTrue(profile.parameters.contains(where: { $0.hasSuffix(root.resolvingSymlinksInPath().path) }))
        assertSuccess(await f.shell("touch \"$1\"", [root.appendingPathComponent("value").path], policy: policy))
    }

    func testLoopbackRequiresNetworkGrant() async throws {
        let f = try await CommandTestFixture.make()
        let listener = socket(AF_INET, SOCK_STREAM, 0); XCTAssertGreaterThanOrEqual(listener, 0)
        defer { close(listener) }
        var address = sockaddr_in(); address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(bound, 0); XCTAssertEqual(listen(listener, 4), 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &size) }
        }
        XCTAssertEqual(named, 0)
        let args = [f.probe.path, "connect", String(UInt16(bigEndian: address.sin_port))]
        assertDenied(await f.run(args))
        var policy = f.policy; policy.networkAllowed = true
        assertSuccess(await f.run(args, policy: policy))
    }

    func testLeavingGroupDoesNotEscapeSandbox() async throws {
        let f = try await CommandTestFixture.make()
        let escaped = f.outside.appendingPathComponent("escaped")
        assertSuccess(await f.run([f.probe.path, "escape", escaped.path]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path))
    }

    func testUnresolvablePolicyDoesNotRunCommand() async throws {
        let f = try await CommandTestFixture.make()
        var policy = f.policy; policy.readableFolders = [f.root.appendingPathComponent("missing-grant")]
        let result = await f.shell("touch marker", policy: policy)
        XCTAssertEqual(result.end, .couldNotStart(.invalidPolicy))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.work.appendingPathComponent("marker").path))
        let loop = f.work.appendingPathComponent("loop")
        try FileManager.default.createSymbolicLink(at: loop, withDestinationURL: loop)
        policy = f.policy; policy.deniedFolders = [loop]
        let cyclic = await f.shell("touch marker", policy: policy)
        XCTAssertEqual(cyclic.end, .couldNotStart(.invalidPolicy))
    }

    func testOrdinaryToolsStartUnderDefaultBoundary() async throws {
        let f = try await CommandTestFixture.make()
        for args in [["/bin/sh", "-c", "printf sh"], ["/bin/zsh", "-f", "-c", "printf zsh"], ["/usr/bin/env"],
                     ["/bin/ls", "."], ["/bin/cat", "/dev/null"], ["/usr/bin/git", "--version"],
                     ["/usr/bin/python3", "-I", "-c", "print('python')"]] {
            assertSuccess(await f.run(args, timeout: .seconds(15)))
        }
        assertSuccess(await f.shell("p=$(mktemp \"$TMPDIR/test.XXXXXX\") && printf temp > \"$p\" && cat \"$p\" && rm \"$p\""))
    }

    func testRenamedStorageProtectsCurrentAndPreviousPrivateStoresUnderParentGrant() async throws {
        let f = try await CommandTestFixture.make()
        let user = try f.directory("outside/user")
        let support = user.appendingPathComponent("Library/Application Support")
        let root = support.appendingPathComponent("Oko")
        let scratch = root.appendingPathComponent("Scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let settings = AgentRuntimeSettings(home: root.appendingPathComponent("Codex"), scratch: scratch)
        var policy = CommandSandboxPolicy.standard(settings: settings, userHome: user)
        policy.grants = [try .file(f.root, access: .write)]
        for app in ["Oko", "MacVoiceCompanion"] {
            for name in ["Codex", "Harness", "Permissions", "APIConnections", "CLIProxyAPI"] {
                let folder = support.appendingPathComponent(app).appendingPathComponent(name)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent("private.json")
                try Data("private fixture".utf8).write(to: file)
                assertDenied(await f.run(["/bin/cat", file.path], policy: policy))
                assertDenied(await f.shell("printf overwritten > \"$1\"", [file.path], policy: policy))
                XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "private fixture")
            }
        }
        let output = scratch.appendingPathComponent("draft.txt")
        assertSuccess(await f.shell("printf draft > \"$1\"; cat \"$1\"", [output.path], policy: policy))
    }

    func testSharedProtectionMatchesNativeProfileAndEnvironment() async throws {
        let f = try await CommandTestFixture.make()
        let home = f.root.appendingPathComponent("Codex")
        let settings = AgentRuntimeSettings(home: home, scratch: f.work)
        let user = FileManager.default.homeDirectoryForCurrentUser
        // Native Codex and harness must agree on private stores and grant precedence.
        var expected: [String: JSONValue] = [":minimal": .string("read"), ":workspace_roots": .object([
            ".": .string("write"), ".git": .string("read"), ".agents": .string("read"), ".codex": .string("read"), ".aws": .string("read")]),
            f.work.path: .string("write"), user.appendingPathComponent(".agents/skills").standardizedFileURL.path: .string("read")]
        let previous = user.appendingPathComponent("Library/Application Support/MacVoiceCompanion")
        let protected = [home, f.root.appendingPathComponent("Permissions"), f.root.appendingPathComponent("Harness"),
                            f.root.appendingPathComponent("APIConnections"), f.root.appendingPathComponent("CLIProxyAPI"),
                            user.appendingPathComponent(".codex"), user.appendingPathComponent("Library/Application Support/CompanionComputerUse")] +
            ["Codex", "Permissions", "Harness", "APIConnections", "CLIProxyAPI"].map { previous.appendingPathComponent($0) }
        for path in protected {
            expected[path.standardizedFileURL.path] = .string("deny")
            expected[path.resolvingSymlinksInPath().standardizedFileURL.path] = .string("deny")
        }
        XCTAssertEqual(CommandSandboxPolicy.standard(settings: settings).deniedFolders, protected)
        let env = CommandSandboxPolicy.environment(settings: settings)
        XCTAssertEqual(env, settings.environment.filter { ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "TMPPREFIX", "LANG", "LC_ALL"].contains($0.key) })
        XCTAssertEqual(env["TMPPREFIX"], f.work.appendingPathComponent("Temporary/zsh").path)
    }
}
