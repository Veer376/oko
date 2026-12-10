import Foundation
import Synchronization
import XCTest
@testable import Oko

final class MemoryStoreTests: XCTestCase {
    private final class Discarded: Sendable { let names = Mutex<[String]>([]) }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oko-memory-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.appendingPathComponent("memory", isDirectory: true)
    }

    /// A clock that moves one minute per reading, so creation order is explicit.
    private func store(_ directory: URL, discarded: Discarded = Discarded()) -> MemoryStore {
        let time = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        return MemoryStore(directory: directory,
                           clock: { time.withLock { now in defer { now += 60 }; return now } },
                           discard: { url in
                               discarded.names.withLock { $0.append(url.lastPathComponent) }
                               try FileManager.default.removeItem(at: url)
                           })
    }

    private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func testReplaceWritesOnePrivateFilePerSubjectAndListsOnlyWhatItCovers() async throws {
        let directory = try folder(), memory = store(directory)
        let saved = try await memory.replace(name: "Canvas Drawing!", description: "How the user wants canvases drawn",
                                             text: "- The subject fills most of the canvas.")
        XCTAssertEqual(saved, .init(name: "canvas-drawing", description: "How the user wants canvases drawn",
                                    text: "- The subject fills most of the canvas."))
        let file = directory.appendingPathComponent("canvas-drawing.md")
        XCTAssertEqual(try text(file), """
            ---
            name: canvas-drawing
            description: "How the user wants canvases drawn"
            created: 2027-01-15T08:00:00Z
            updated: 2027-01-15T08:00:00Z
            ---
            - The subject fills most of the canvas.

            """)
        let permissions = { (path: String) in
            (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
        }
        XCTAssertEqual(try permissions(file.path), 0o600)
        XCTAssertEqual(try permissions(directory.path), 0o700)

        let prompt = await memory.snapshot().prompt
        XCTAssertEqual(prompt, "Memories (data): what you saved about this user in earlier chats, as `name: what it covers`. "
            + "Each is \((directory.path as NSString).abbreviatingWithTildeInPath)/<name>.md.\n"
            + "- canvas-drawing: How the user wants canvases drawn")
        XCTAssertFalse(prompt.contains("fills most"), "A memory's text is read on demand, never listed")
    }

    func testReplaceKeepsCreationDateAndDescriptionAndTheVersionItOverwrote() async throws {
        let directory = try folder(), memory = store(directory)
        _ = try await memory.replace(name: "email-tone", description: "How the user wants emails written", text: "Short.")
        _ = try await memory.replace(name: "email-tone", description: nil, text: "Short and warm.")
        let current = try text(directory.appendingPathComponent("email-tone.md"))
        XCTAssertTrue(current.contains("description: \"How the user wants emails written\""))
        XCTAssertTrue(current.contains("created: 2027-01-15T08:00:00Z"))
        XCTAssertTrue(current.contains("updated: 2027-01-15T08:01:00Z"))
        XCTAssertTrue(current.hasSuffix("---\nShort and warm.\n"))
        let previous = try text(directory.appendingPathComponent(".previous/email-tone.md"))
        XCTAssertTrue(previous.hasSuffix("---\nShort.\n"), "One earlier version is kept so a bad rewrite can be undone")
        let entries = await memory.snapshot().entries
        XCTAssertEqual(entries.map(\.name), ["email-tone"], "The previous version is never listed")
    }

    func testAddAppendsWithoutReadingAndCreatesAMissingMemory() async throws {
        let directory = try folder(), memory = store(directory)
        let created = try await memory.add(name: "canvas-drawing", description: nil, lines: "- Draw it real.")
        XCTAssertEqual(created.description, "canvas drawing", "A memory made without a description is named by its subject")
        let added = try await memory.add(name: "canvas-drawing", description: nil, lines: "\n- Label parts on it.\n")
        XCTAssertEqual(added.text, "- Label parts on it.", "The receipt shows what this save added")
        XCTAssertTrue(try text(directory.appendingPathComponent("canvas-drawing.md"))
            .hasSuffix("---\n- Draw it real.\n- Label parts on it.\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(".previous").path),
                       "Adding cannot lose text, so nothing is kept aside")
        do { _ = try await memory.add(name: "canvas-drawing", description: nil, lines: "  \n"); XCTFail("Empty add") }
        catch {}
    }

    func testForgetMovesTheMemoryAndItsPreviousVersionAway() async throws {
        let directory = try folder(), discarded = Discarded(), memory = store(directory, discarded: discarded)
        _ = try await memory.replace(name: "email-tone", description: "How the user wants emails written", text: "Short.")
        _ = try await memory.replace(name: "email-tone", description: nil, text: "Warm.")
        let forgotten = try await memory.forget(name: "Email Tone")
        XCTAssertEqual(forgotten, .init(name: "email-tone", description: "How the user wants emails written", text: "Warm."))
        XCTAssertEqual(discarded.names.withLock { $0 }, ["email-tone.md", "email-tone.md"])
        let afterForget = await memory.snapshot()
        XCTAssertEqual(afterForget.prompt, "")
        let missing = try await memory.forget(name: "email-tone")
        XCTAssertNil(missing)
    }

    func testNamesBecomeFileNamesAndDescriptionsOneBoundedLine() async throws {
        XCTAssertEqual(try MemoryStore.fileName("  Résumé / Cover letters  "), "resume-cover-letters")
        XCTAssertEqual(try MemoryStore.fileName("../../etc/passwd"), "etc-passwd")
        XCTAssertEqual(try MemoryStore.fileName(String(repeating: "abc-", count: 20)).count, 31, "No trailing hyphen after the cut")
        XCTAssertThrowsError(try MemoryStore.fileName("!!!"))
        let hindi = try MemoryStore.fileName("मेरी पसंद")
        XCTAssertTrue(!hindi.isEmpty && hindi.allSatisfy { $0.isASCII }, "A name in another script still makes a file name")

        let directory = try folder(), memory = store(directory)
        let saved = try await memory.replace(name: "notes", description: "Line one\nline two # not a comment: " + String(repeating: "x", count: 100),
                                             text: "Text")
        XCTAssertEqual(saved.description.count, MemoryStore.descriptionLimit)
        XCTAssertTrue(saved.description.hasPrefix("Line one line two # not a comment: x"))
        let listed = await memory.snapshot().entries.first?.description
        XCTAssertEqual(listed, saved.description, "A description with a colon or # survives the round trip")
    }

    func testTheProfileTextIsAlwaysIncludedAndBounded() async throws {
        let directory = try folder(), memory = store(directory)
        _ = try await memory.replace(name: "profile", description: nil, text: "Call the user Arya.")
        _ = try await memory.replace(name: "canvas-drawing", description: "How the user wants canvases drawn", text: "Big.")
        let snapshot = await memory.snapshot()
        XCTAssertEqual(snapshot.entries.map(\.name), ["canvas-drawing"], "The profile is not a list line")
        XCTAssertTrue(snapshot.prompt.hasSuffix("\n\nProfile (data): what this user asked you to keep for every answer.\nCall the user Arya."))

        _ = try await memory.replace(name: "profile", description: nil, text: String(repeating: "a", count: 500))
        let long = await memory.snapshot().profile
        XCTAssertEqual(long, String(repeating: "a", count: MemorySnapshot.profileLimit) + "…")
    }

    func testListRunsOldestFirstAndLeavesOutTheOldestPastTheLimit() async throws {
        let directory = try folder(), memory = store(directory)
        for name in ["zeta", "alpha", "mid"] {
            _ = try await memory.replace(name: name, description: "About \(name)", text: "x")
        }
        let ordered = await memory.snapshot().entries.map(\.name)
        XCTAssertEqual(ordered, ["zeta", "alpha", "mid"], "Saved order, so a new memory only ever adds a last line")

        let day = Date(timeIntervalSince1970: 0)
        let all = (0..<200).map { MemorySnapshot.Entry(name: "memory-\($0)", description: String(repeating: "d", count: 60),
                                                         created: day + Double($0)) }
        let capped = MemorySnapshot(all: all, profile: nil, directory: directory)
        XCTAssertGreaterThan(capped.omitted, 0)
        XCTAssertEqual(capped.entries.last?.name, "memory-199", "The newest are kept")
        XCTAssertEqual(capped.entries.count + capped.omitted, 200)
        let listed = capped.prompt.split(separator: "\n").filter { $0.hasPrefix("- ") }.joined(separator: "\n")
        XCTAssertLessThanOrEqual(listed.utf8.count, MemorySnapshot.listLimit)
        XCTAssertTrue(capped.prompt.hasSuffix("\nOlder memories not listed: \(capped.omitted)"))
    }

    func testAHandWrittenFileIsListedByItsFileName() async throws {
        let directory = try folder()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("I prefer metric units.".utf8).write(to: directory.appendingPathComponent("units.md"))
        try Data("not a memory".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        let snapshot = await store(directory).snapshot()
        XCTAssertEqual(snapshot.entries.map(\.name), ["units"])
        XCTAssertNil(snapshot.entries.first?.description)
        XCTAssertTrue(snapshot.prompt.hasSuffix("\n- units"))
    }

    func testNoFolderMeansNothingIsSent() async throws {
        let directory = try folder()
        let prompt = await store(directory).snapshot().prompt
        XCTAssertEqual(prompt, "")
    }
}
