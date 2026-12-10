import Foundation
import Synchronization
import XCTest
@testable import Oko

@MainActor
final class OkoAgentRuntimeMemoryTests: XCTestCase {
    private final class Bodies: Sendable { let values = Mutex<[JSONValue]>([]) }

    private func developerText(_ body: JSONValue) -> String {
        body["input"].array.first?["content"].array.first?["text"].string ?? ""
    }

    func testTheMemoryListIsReadOncePerChatAndSentAfterTheSkillCatalog() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-runtime-memory-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let memory = MemoryStore(directory: root.appendingPathComponent("memory", isDirectory: true),
                                 discard: { try FileManager.default.removeItem(at: $0) })
        _ = try await memory.replace(name: "canvas-drawing", description: "How the user wants canvases drawn", text: "Big.")
        _ = try await memory.replace(name: "profile", description: nil, text: "Call the user Arya.")

        let bodies = Bodies(), fixture = try HarnessTestModel.recording("text")
        let reply = {
            StubModelProtocol.Reply(body: fixture, inspect: { request in
                guard let data = StubModelProtocol.postedBody(request),
                      let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }
                bodies.values.withLock { $0.append(value) }
            })
        }
        let runtime = HarnessTestModel.runtime([reply(), reply(), reply()], memory: memory)
        func turn(_ prompt: String) async throws {
            _ = try await runtime.run(prompt: prompt, threadID: nil, scene: nil, workspace: root, onDelta: { _ in }, onWorking: {})
        }

        try await turn("First")
        _ = try await memory.add(name: "email-tone", description: "How the user wants emails written", lines: "Short.")
        try await turn("Second")
        _ = try await runtime.prepare(conversation: .init(runtimeHome: "fixture", workspace: root.path))
        try await turn("Third")

        let sent = bodies.values.withLock { $0 }
        XCTAssertEqual(sent.count, 3)
        let developers = sent.map(developerText)
        let catalog = try await SkillCatalog.empty.snapshot(workspace: root).prompt
        let rules = try AgentPrompts.shared + "\n\n" + catalog + "\n\n"
        let listHeader = "Memories (data): what you saved about this user in earlier chats, as `name: what it covers`."
        XCTAssertTrue(developers[0].hasPrefix(rules + listHeader), "The list comes last, after the skill catalog")
        XCTAssertTrue(developers[0].contains("\n- canvas-drawing: How the user wants canvases drawn"))
        XCTAssertTrue(developers[0].hasSuffix("Profile (data): what this user asked you to keep for every answer.\nCall the user Arya."))
        XCTAssertFalse(developers[0].contains("Big."), "A memory's text is never sent unread")
        XCTAssertEqual(developers[1], developers[0], "A save during the chat leaves the cached developer message unchanged")
        XCTAssertTrue(developers[2].contains("- canvas-drawing: How the user wants canvases drawn\n- email-tone: How the user wants emails written"),
                      "A new chat reads the folder again, and a newer memory is a later line")

        for body in sent {
            let instructions = try XCTUnwrap(body["instructions"].string)
            XCTAssertTrue(instructions.contains("- `now`: the local date and time"))
        }
    }

    func testWithoutMemoriesTheRequestIsUnchanged() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-runtime-memory-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let bodies = Bodies(), fixture = try HarnessTestModel.recording("text")
        let runtime = HarnessTestModel.runtime([StubModelProtocol.Reply(body: fixture, inspect: { request in
            guard let data = StubModelProtocol.postedBody(request),
                  let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }
            bodies.values.withLock { $0.append(value) }
        })], memory: MemoryStore(directory: root.appendingPathComponent("memory")))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try await runtime.run(prompt: "Hi", threadID: nil, scene: nil, workspace: root, onDelta: { _ in }, onWorking: {})
        let catalog = try await SkillCatalog.empty.snapshot(workspace: root).prompt
        let developer = try XCTUnwrap(bodies.values.withLock { $0.first }.map(developerText))
        XCTAssertEqual(developer, try AgentPrompts.shared + "\n\n" + catalog)
    }
}
