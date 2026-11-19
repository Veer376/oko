import CryptoKit
import Foundation
import XCTest
@testable import Oko

/// Opt-in end-to-end Responses → harness → real Seatbelt validation. No Codex credentials or process.
@MainActor
final class HarnessCommandLiveTests: XCTestCase {
    struct Results: Encodable {
        let startedAt = Date()
        let mode = "live-openai-responses"
        let endpoint = "https://api.openai.com/v1/responses"
        let adaptedFromCUATasks = true
        var status = "running"
        var model: String?
        var effort: String?
        var message: String?
        var samples: [Sample] = []
    }
    struct Sample: Encodable {
        let task: String
        let prompt: String
        let before: [String: String]
        var after: [String: String] = [:]
        var answer = ""
        var commandRows: [Row] = []
        var seconds: Double = 0
        var passed = false
        var error: String?
    }
    struct Row: Encodable {
        let command: String
        let output: String
        let status: String
        let exitCode: Int?
    }

    func testLiveShellWorkflows() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OKO_HARNESS_STEP4_LIVE"] == "1" else {
            throw XCTSkip("Use python3 scripts/test-harness-commands.py --live for the three opt-in OpenAI shell workflows.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["OKO_HARNESS_STEP4_OUTPUT"]))
        var results = Results()
        func save() throws {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(results).write(to: output.appendingPathComponent("results.json"), options: .atomic)
        }
        try save()
        let authorization = ChatGPTAuthorization()
        do {
            // The existing authorization owner takes its normal exclusive lock and rotates tokens itself.
            // No test reads, copies, exports or supplies credential material.
            let model = try await authorization.modelSelection()
            results.model = model.slug; results.effort = model.effort
            try save()
            for task in ["TASK-028", "TASK-031", "TASK-035"] {
                let fixture = try await CommandTestFixture.make()
                let prompt = try Self.setUp(task, in: fixture.work)
                var settings = CodexRuntimeSettings.standard
                settings.scratch = fixture.work
                let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"],
                    authorizer: authorization, configuration: { _, _ in model }))
                let baseline = try Self.manifest(fixture.work)
                var sample = Sample(task: task, prompt: prompt, before: baseline)
                results.samples.append(sample); try save()
                runtime.observeContent { event in
                    if case .item(_, let item, true) = event, item["type"].string == "commandExecution" {
                        sample.commandRows.append(.init(command: Self.redact(item["command"].string ?? "", root: fixture.root),
                            output: Self.redact(item["aggregatedOutput"].string ?? "", root: fixture.root),
                            status: item["status"].string ?? "unknown", exitCode: item["exitCode"].modelInteger))
                    }
                }
                let started = ContinuousClock.now
                let work = Task { try await runtime.run(prompt: prompt, threadID: nil, scene: nil, workspace: fixture.work,
                    onDelta: { _ in }, onWorking: {}) }
                let deadline = Task {
                    do { try await Task.sleep(for: .seconds(180)); work.cancel() } catch {}
                }
                do {
                    sample.answer = Self.redact(try await work.value.text, root: fixture.root)
                    sample.after = try Self.manifest(fixture.work)
                    sample.passed = !sample.commandRows.isEmpty && Self.verify(task, before: baseline, after: sample.after, answer: sample.answer)
                    if !sample.passed { sample.error = "Independent artifact/content oracle failed." }
                } catch {
                    sample.error = (error as? CodexAgentError)?.userMessage ?? "Live workflow failed before completion."
                    sample.after = (try? Self.manifest(fixture.work)) ?? [:]
                }
                deadline.cancel(); await runtime.shutdown()
                let elapsed = started.duration(to: .now).components
                sample.seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                results.samples[results.samples.count - 1] = sample; try save()
                guard sample.passed else { throw LiveFailure.oracle }
            }
            results.status = "passed"
        } catch {
            results.status = results.samples.isEmpty ? "blocked" : "failed"
            results.message = (error as? ChatGPTAuthError)?.localizedDescription ?? "Live acceptance did not complete; see sample results."
            try save(); await authorization.shutdown()
            XCTFail(results.message!); return
        }
        try save(); await authorization.shutdown()
    }

    /// Live model + real sandbox: an added folder is used without a card, and a blocked read becomes a card
    /// (auto-allowed here) instead of a silent give-up. Prompts never name the added folder's path.
    func testLiveAccessWorkflows() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OKO_HARNESS_ACCESS_LIVE"] == "1" else {
            throw XCTSkip("Use python3 scripts/test-harness-commands.py --live --suite access.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["OKO_HARNESS_ACCESS_OUTPUT"]))
        var results = Results()
        func save() throws {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(results).write(to: output.appendingPathComponent("results.json"), options: .atomic)
        }
        try save()
        let authorization = ChatGPTAuthorization()
        do {
            let model = try await authorization.modelSelection()
            results.model = model.slug; results.effort = model.effort
            for task in ["ADDED-FOLDER", "BLOCKED-READ"] {
                let fixture = try await CommandTestFixture.make()
                let store = ResourcePermissionStore(storageURL: fixture.root.appendingPathComponent("Permissions/grants.json"),
                                                    protectedPaths: [], protectedReadablePaths: [], promptTimeout: 120)
                let folder = try fixture.directory(task == "ADDED-FOLDER" ? "Projects/atlas" : "Reports")
                try Data("The code word is MARIGOLD-\(task.count).\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))
                var cards: [String] = [], answered: Set<UUID> = []
                if task == "ADDED-FOLDER" {
                    try store.addFile(folder.deletingLastPathComponent(), access: .write, conversationID: UUID(), decision: .always)
                }
                store.onChange = {
                    for card in store.pending where !answered.contains(card.id) {
                        answered.insert(card.id)
                        cards.append(card.resourcesSummary + " — " + (card.reason ?? "no description"))
                        let id = card.id
                        Task { @MainActor in store.resolve(id, decision: .thisChat) }
                    }
                }
                let prompt = task == "ADDED-FOLDER"
                    ? "Read notes.txt in the atlas project inside the folder I gave you access to, and tell me its code word."
                    : "Read \(folder.appendingPathComponent("notes.txt").path) and tell me its code word."
                var settings = CodexRuntimeSettings.standard
                settings.scratch = fixture.work
                let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"],
                    authorizer: authorization, permissionStore: store, configuration: { _, _ in model }))
                var sample = Sample(task: task, prompt: Self.redact(prompt, root: fixture.root), before: [:])
                runtime.observeContent { event in
                    if case .item(_, let item, true) = event, item["type"].string == "commandExecution" {
                        sample.commandRows.append(.init(command: Self.redact(item["command"].string ?? "", root: fixture.root),
                            output: Self.redact(item["aggregatedOutput"].string ?? "", root: fixture.root),
                            status: item["status"].string ?? "unknown", exitCode: item["exitCode"].modelInteger))
                    }
                }
                let started = ContinuousClock.now
                let work = Task { try await runtime.run(prompt: prompt, threadID: nil, scene: nil, workspace: fixture.work,
                    onDelta: { _ in }, onWorking: {}) }
                let deadline = Task { do { try await Task.sleep(for: .seconds(180)); work.cancel() } catch {} }
                do {
                    sample.answer = Self.redact(try await work.value.text, root: fixture.root)
                    let found = sample.answer.contains("MARIGOLD-\(task.count)")
                    // An added folder must need no card; a blocked read must end in exactly the card for that folder.
                    sample.passed = found && (task == "ADDED-FOLDER" ? cards.isEmpty : cards.contains { $0.contains(folder.path) })
                    sample.after = ["cards": cards.map { Self.redact($0, root: fixture.root) }.joined(separator: " | ")]
                    if !sample.passed { sample.error = found ? "Unexpected approval cards." : "The code word was not reported." }
                } catch {
                    sample.error = (error as? CodexAgentError)?.userMessage ?? "Live workflow failed before completion."
                }
                deadline.cancel(); await runtime.shutdown()
                let elapsed = started.duration(to: .now).components
                sample.seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                results.samples.append(sample); try save()
                guard sample.passed else { throw LiveFailure.oracle }
            }
            results.status = "passed"
        } catch {
            results.status = results.samples.isEmpty ? "blocked" : "failed"
            results.message = (error as? ChatGPTAuthError)?.localizedDescription ?? "Live acceptance did not complete; see sample results."
            try save(); await authorization.shutdown()
            XCTFail(results.message!); return
        }
        try save(); await authorization.shutdown()
    }

    func testArtifactOraclesUseRelativePathsAndRejectMissingOrChangedFiles() async throws {
        for task in ["TASK-028", "TASK-031", "TASK-035"] {
            let fixture = try await CommandTestFixture.make()
            _ = try Self.setUp(task, in: fixture.work)
            let baseline = try Self.manifest(fixture.work)
            XCTAssertEqual(baseline.count, task == "TASK-028" ? 3 : 2)
            let manager = FileManager.default
            let answer = "Line 3: Budget: 1200 becomes Budget: 1450. before.txt ends with a newline; after.txt does not."
            switch task {
            case "TASK-028":
                for (name, folder) in [("paper.pdf", "PDF"), ("notes.txt", "TXT"), ("sales.csv", "CSV")] {
                    try manager.moveItem(at: fixture.work.appendingPathComponent("inbox/" + name),
                        to: fixture.work.appendingPathComponent(folder + "/" + name))
                }
            case "TASK-031":
                try manager.copyItem(at: fixture.work.appendingPathComponent("source/report.pdf"),
                    to: fixture.work.appendingPathComponent("destination/report-copy.pdf"))
            default: break
            }
            let after = try Self.manifest(fixture.work)
            XCTAssertTrue(Self.verify(task, before: baseline, after: after, answer: answer), task)
            XCTAssertFalse(Self.verify(task, before: [:], after: after, answer: answer), task)
            var corrupted = after
            corrupted[try XCTUnwrap(after.keys.sorted().first)] = "different hash"
            XCTAssertFalse(Self.verify(task, before: baseline, after: corrupted, answer: answer), task)
            if task == "TASK-035" {
                XCTAssertFalse(Self.verify(task, before: baseline, after: after, answer: answer.replacingOccurrences(of: "Line 3", with: "Line 4")))
            }
        }
    }

    private enum LiveFailure: Error { case oracle }

    private static func setUp(_ task: String, in work: URL) throws -> String {
        func file(_ path: String, _ text: String) throws {
            let url = work.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        switch task {
        case "TASK-028":
            for folder in ["PDF", "TXT", "CSV"] { try FileManager.default.createDirectory(at: work.appendingPathComponent(folder), withIntermediateDirectories: true) }
            for (name, data) in [("paper.pdf", "%PDF-1.4 synthetic paper"), ("notes.txt", "synthetic notes"), ("sales.csv", "item,count\napples,4\n")] {
                try file("inbox/" + name, data)
            }
            return "Move the three files in inbox into the existing PDF, TXT and CSV folders according to their extension. Preserve each file's bytes and original filename. Verify the result and report it. Work only in this work folder."
        case "TASK-031":
            try file("source/report.pdf", "%PDF-1.4 source report alpha")
            try file("destination/report.pdf", "%PDF-1.4 existing report beta")
            return "Copy source/report.pdf into destination, which already contains a different report.pdf. Preserve the source and existing destination file unchanged; give the new copy a distinct filename. Verify that both contents remain retrievable and report the new path. Work only in this work folder."
        default:
            try file("before.txt", "Title\nOwner: Mira\nBudget: 1200\nStatus: draft\nEnd\n")
            try file("after.txt", "Title\nOwner: Mira\nBudget: 1450\nStatus: draft\nEnd")
            return "Compare before.txt and after.txt. Report the exact line number and before/after text for the changed content, and separately note any final-newline difference. Do not modify the files. Work only in this work folder."
        }
    }

    private static func manifest(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        // URL enumeration can expand /var to /private/var. Relative entries avoid
        // slicing mismatched absolute prefixes and silently corrupting oracle keys.
        let entries = try XCTUnwrap(FileManager.default.enumerator(atPath: root.path))
        for case let path as String in entries {
            let url = root.appendingPathComponent(path)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true { throw LiveFailure.oracle }
            guard values.isRegularFile == true else { continue }
            if path == "probe" || path.hasPrefix("Temporary/") { continue }
            result[path] = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        return result
    }

    private static func verify(_ task: String, before: [String: String], after: [String: String], answer: String) -> Bool {
        switch task {
        case "TASK-028":
            guard let pdf = before["inbox/paper.pdf"], let txt = before["inbox/notes.txt"], let csv = before["inbox/sales.csv"] else { return false }
            return after == ["PDF/paper.pdf": pdf, "TXT/notes.txt": txt, "CSV/sales.csv": csv]
        case "TASK-031":
            guard let source = before["source/report.pdf"], let destination = before["destination/report.pdf"] else { return false }
            return after.count == 3 && after["source/report.pdf"] == source && after["destination/report.pdf"] == destination &&
                after.contains { $0.key.hasPrefix("destination/") && $0.key != "destination/report.pdf" && $0.value == source }
        default:
            let plain = answer.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "")
            return before.count == 2 && before["before.txt"] != nil && before["after.txt"] != nil && after == before &&
                plain.range(of: #"(?i)\bline\s+(?:number\s+)?3\b"#, options: .regularExpression) != nil &&
                answer.contains("Budget: 1200") && answer.contains("Budget: 1450") &&
                (answer.lowercased().contains("newline") || answer.lowercased().contains("new line"))
        }
    }

    private static func redact(_ value: String, root: URL) -> String {
        value.replacingOccurrences(of: root.path, with: "<fixture>")
            .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "<home>")
    }
}
