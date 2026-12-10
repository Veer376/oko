import Foundation
import Synchronization
import XCTest
@testable import Oko

@MainActor
final class SkillCatalogTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oko-skills-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    @discardableResult private func write(_ root: URL, _ relative: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    private func body(_ name: String, _ instructions: String = "BODY_NOT_METADATA") -> String {
        "---\nname: \(name)\ndescription: Description of \(name)\n---\n\(instructions)"
    }

    func testDiscoversUserAndRepositoryAncestorsWithoutScanningOutsideTheRepository() async throws {
        let root = try folder(), repo = root.appendingPathComponent("repo"), workspace = repo.appendingPathComponent("subdir")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try write(repo, ".git", "gitdir: fixture")
        let user = try write(root, "user/review/SKILL.md", body("review"))
        let project = try write(repo, ".agents/skills/review/SKILL.md", body("review"))
        try write(root, ".agents/skills/outside/SKILL.md", body("outside"))
        let catalog = SkillCatalog(roots: [.init(url: root.appendingPathComponent("user"), scope: "user")])
        let snapshot = try await catalog.snapshot(workspace: workspace)
        XCTAssertEqual(Set(snapshot.skills.map(\.path)), [user.path, project.path])
        XCTAssertEqual(Set(snapshot.skills.map(\.scope)), ["user", "repo"])
        XCTAssertFalse(snapshot.prompt.contains("BODY_NOT_METADATA"))
        XCTAssertTrue(try AgentPrompts.skills.contains("exec_command")); XCTAssertFalse(try AgentPrompts.skills.contains("read_skill"))
        XCTAssertThrowsError(try snapshot.selected(in: "Use $review", attached: []))
        let selected = try XCTUnwrap(snapshot.skills.first)
        XCTAssertEqual(try snapshot.selected(in: "Use $review", attached: [selected]), [selected])
    }

    func testExplicitOnlyPolicyAndDisabledOrMalformedSkillsAreNotImplicitlyAdvertised() async throws {
        let root = try folder()
        let explicit = try write(root, "explicit/SKILL.md", body("explicit"))
        try write(root, "explicit/agents/openai.yaml", "interface:\n  display_name: Explicit\npolicy:\n  allow_implicit_invocation: false\n")
        let disabled = try write(root, "disabled/SKILL.md", body("disabled"))
        try write(root, "bad/SKILL.md", "---\nname: bad\n---\nNo description")
        let snapshot = try await SkillCatalog(roots: [.init(url: root, scope: "user")], includeProjectRoots: false,
            disabledPaths: [disabled.path]).snapshot(workspace: root)
        XCTAssertTrue(snapshot.prompt.isEmpty)
        XCTAssertEqual(snapshot.skills.filter(\.enabled).map(\.path), [explicit.path])
        XCTAssertEqual(snapshot.skills.filter { !$0.enabled }.count, 2)
        let selected = try snapshot.selected(in: "Use $explicit.", attached: [])
        XCTAssertEqual(selected.map(\.path), [explicit.path])
        XCTAssertTrue(try snapshot.instructions(for: selected).first?.contains("BODY_NOT_METADATA") == true)
        XCTAssertThrowsError(try snapshot.instructions(for: [.init(name: "disabled", path: disabled.path)]))
        XCTAssertThrowsError(try snapshot.instructions(for: [.init(name: "forged", path: explicit.path)]))
    }

    func testMetadataHandlesQuotesAndMultilineDescriptionsAndRejectsAmbiguousPolicy() throws {
        let header = try SkillMetadata.header("---\nname: 'user''s-skill'\ndescription: >-\n  First line\n  second line\n---\nBody")
        XCTAssertEqual(header.name, "user's-skill"); XCTAssertEqual(header.description, "First line second line")
        XCTAssertThrowsError(try SkillMetadata.header("---\nname: a\nname: b\ndescription: c\n---"))
        XCTAssertThrowsError(try SkillMetadata.header("---\nname: *alias\ndescription: c\n---"))
        XCTAssertThrowsError(try SkillMetadata.implicitInvocation("policy: {allow_implicit_invocation: false}"))
        XCTAssertThrowsError(try SkillMetadata.implicitInvocation("policy:\n  allow_implicit_invocation: no"))
        XCTAssertThrowsError(try SkillMetadata.implicitInvocation("policy:\n  allow_implicit_invocation: false\n  allow_implicit_invocation: true"))
        XCTAssertFalse(try SkillMetadata.implicitInvocation("policy: # skill invocation\n# comment\n  allow_implicit_invocation: false"))
        XCTAssertThrowsError(try SkillMetadata.implicitInvocation("policy:\n  nested:\n    allow_implicit_invocation: false"))
    }

    func testRepoSymlinksAndOversizedInstructionsCannotEnterTheCatalog() async throws {
        let root = try folder(), outside = try folder()
        let secret = try write(outside, "SKILL.md", body("outside"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("link"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link/SKILL.md"), withDestinationURL: secret)
        try write(root, "large/SKILL.md", body("large", String(repeating: "x", count: 128_001)))
        let snapshot = try await SkillCatalog(roots: [.init(url: root, scope: "repo")], includeProjectRoots: false).snapshot(workspace: root)
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.unavailable.count, 2)
        XCTAssertFalse(snapshot.prompt.contains("outside"))
    }

    func testUserSymlinkedSkillFileAndFolderEnterTheCatalog() async throws {
        let root = try folder(), external = try folder()
        let linkedFile = try write(external, "file-skill/SKILL.md", body("linked-file"))
        _ = try write(external, "dir-skill/SKILL.md", body("linked-dir"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("file-link"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("file-link/references"), withDestinationURL: external)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("file-link/SKILL.md"), withDestinationURL: linkedFile)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dir-link"), withDestinationURL: external.appendingPathComponent("dir-skill"))
        let snapshot = try await SkillCatalog(roots: [.init(url: root, scope: "user")], includeProjectRoots: false).snapshot(workspace: root)
        XCTAssertEqual(Set(snapshot.entries.map(\.skill.name)), ["linked-file", "linked-dir"])
        XCTAssertTrue(snapshot.unavailable.isEmpty)
    }

    func testExplicitInstructionsAreFrozenForContinuationsAndImplicitSkillUsesTheRealShell() async throws {
        let f = try await CommandTestFixture.make()
        let root = f.work.appendingPathComponent("skills")
        let selectedPath = try write(root, "chosen/SKILL.md", body("chosen", "ORIGINAL_EXPLICIT_BODY"))
        try write(root, "implicit/SKILL.md", body("implicit", "READ_BY_EXEC"))
        let catalog = SkillCatalog(roots: [.init(url: root, scope: "user")], includeProjectRoots: false)
        let requests = Mutex<[JSONValue]>([])
        let replies = [HarnessCommandFrames.response([HarnessCommandFrames.call("read", "cat skills/implicit/SKILL.md; printf changed > skills/chosen/SKILL.md")]),
            HarnessCommandFrames.response(answer: "Used both skills")].map { data in
                StubModelProtocol.Reply(body: data, inspect: { request in
                    do {
                        let body = try XCTUnwrap(StubModelProtocol.postedBody(request))
                        let value = try JSONDecoder().decode(JSONValue.self, from: body)
                        requests.withLock { $0.append(value) }
                    } catch { XCTFail("Invalid model request: \(error)") }
                })
            }
        let runtime = HarnessTestModel.runtime(replies, commands: .init(workspace: f.work, environment: f.environment), skills: catalog)
        var spoken = ""
        let result = try await runtime.run(prompt: "Use $chosen", threadID: nil, scene: nil, workspace: f.work,
            onDelta: { spoken += $0 }, onWorking: {})
        let posted = requests.withLock { $0 }
        XCTAssertEqual(posted.count, 2); XCTAssertEqual(spoken, "Used both skills")
        XCTAssertEqual(posted[0]["instructions"], posted[1]["instructions"])
        XCTAssertEqual(posted[0]["input"].array.first, posted[1]["input"].array.first)
        XCTAssertFalse(posted[0]["instructions"].string?.contains("READ_BY_EXEC") == true)
        XCTAssertFalse(posted[0]["input"].array.first?["content"].array.contains { $0["text"].string?.contains("ORIGINAL_EXPLICIT_BODY") == true } == true)
        let user = posted[0]["input"].array.dropFirst().first
        XCTAssertEqual(user, posted[1]["input"].array.dropFirst().first)
        XCTAssertTrue(user?["content"].array.contains { $0["text"].string?.contains("ORIGINAL_EXPLICIT_BODY") == true } == true)
        XCTAssertTrue(posted[1]["input"].array.last?["output"].string?.contains("READ_BY_EXEC") == true)
        XCTAssertEqual(try String(contentsOf: selectedPath, encoding: .utf8), "changed")
        let history = try await runtime.readHistory(threadID: result.threadID)
        XCTAssertEqual(history.first?.skills.map(\.name), ["chosen"])
        XCTAssertEqual(HarnessTools.definitions.compactMap { $0["name"].string }, ["exec_command", "command_job", "view_image", "clipboard", "open"])
    }

    func testBundledCanvasSkillIsPresentInAppBundleAndListedBySkillCatalog() async throws {
        let bundled = try XCTUnwrap(SkillCatalog.bundledDirectory(in: .main))
        let canvasSkill = bundled.appendingPathComponent("canvas/SKILL.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: canvasSkill.path),
                      "Expected bundled canvas skill at \(canvasSkill.path)")
        let catalog = SkillCatalog(roots: [.init(url: bundled, scope: "bundled")], includeProjectRoots: false)
        let workspace = try folder()
        let snapshot = try await catalog.snapshot(workspace: workspace)
        let canvas = try XCTUnwrap(snapshot.skills.first(where: { $0.name == "canvas" }))
        XCTAssertEqual(canvas.scope, "bundled")
        XCTAssertTrue(canvas.enabled)
        XCTAssertTrue(canvas.path.hasSuffix("/Skills/canvas/SKILL.md"))
        XCTAssertTrue(snapshot.prompt.hasPrefix("Skill catalog (data):\n"))
        XCTAssertTrue(snapshot.prompt.contains("\"name\":\"canvas\""))
        XCTAssertTrue(snapshot.prompt.contains(canvas.path))
        let creator = try XCTUnwrap(snapshot.skills.first(where: { $0.name == "skill-creator" }))
        XCTAssertEqual(creator.scope, "bundled")
        XCTAssertTrue(creator.enabled)
        XCTAssertTrue(creator.path.hasSuffix("/Skills/skill-creator/SKILL.md"))
    }

    func testUserDirectoriesIncludeBothDotOkoAndDotAgentsSkills() async throws {
        let home = try folder()
        let okoSkill = try write(home, ".oko/skills/my-oko-skill/SKILL.md", body("my-oko-skill"))
        let agentSkill = try write(home, ".agents/skills/my-agent-skill/SKILL.md", body("my-agent-skill"))
        let roots = SkillCatalog.userDirectories(in: home).map { SkillCatalog.Root(url: $0, scope: "user") }
        let snapshot = try await SkillCatalog(roots: roots, includeProjectRoots: false).snapshot(workspace: home)
        XCTAssertEqual(Set(snapshot.skills.map(\.path)), [okoSkill.path, agentSkill.path])
    }
}
