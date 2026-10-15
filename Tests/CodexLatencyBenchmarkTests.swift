import Foundation
import XCTest
@testable import MacVoiceCompanion

/// Explicitly opt-in. Default test runs neither contact a model nor read auth.
final class CodexLatencyBenchmarkTests: XCTestCase {
    func testLatencyBenchmark() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["COMPANION_CODEX_BENCHMARK"], ["fixture", "live"].contains(mode) else {
            throw XCTSkip("Use scripts/benchmark-codex-latency.py --fixture or --live.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["COMPANION_CODEX_BENCHMARK_OUTPUT"]))
        let root = output.deletingLastPathComponent()
        var settings = CodexRuntimeSettings.standard
        settings.scratch = root.appendingPathComponent("Scratch")
        settings.executionSandbox = .readOnly
        if mode == "fixture" {
            settings.home = root.appendingPathComponent("Codex")
            settings.executable = URL(fileURLWithPath: "/usr/bin/python3")
            settings.arguments = [URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/codex_app_server.py").path]
        } else {
            // Runner supplies only allowlisted, non-secret config overrides.
            settings.arguments = try JSONDecoder().decode([String].self, from: Data(try XCTUnwrap(env["COMPANION_CODEX_BENCHMARK_ARGUMENTS"]).utf8))
        }
        let store = DiagnosticStore(directory: root.appendingPathComponent("Diagnostics"))
        var samples: [[String: Any]] = []
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        func records() throws -> [DiagnosticRecord] {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jsonl" }.flatMap { file in
                    try Data(contentsOf: file).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
                }.sorted { $0.sequence < $1.sequence }
        }
        func stats(_ values: [Double]) -> [String: Any] {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return ["count": 0] }
            let middle = sorted.count / 2
            return ["count": sorted.count, "medianMS": sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle],
                    "p95MS": sorted[max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1)]]
        }
        func save() throws {
            var summaries: [String: Any] = [:]
            for effort in ["low", "medium"] {
                let warm = samples.filter { $0["category"] as? String == "warm" && $0["effort"] as? String == effort }
                summaries[effort] = ["firstText": stats(warm.compactMap { $0["firstTextMS"] as? Double }),
                                     "completion": stats(warm.compactMap { $0["completionMS"] as? Double }),
                                     "failures": warm.filter { $0["outcome"] as? String != "completed" }.count]
            }
            let cold = samples.filter { $0["category"] as? String == "coldPreparation" }
            let coldSummary = Dictionary(uniqueKeysWithValues: ["initializationMS", "accountMS", "threadMS", "preparationMS"].map { key in
                (key, stats(cold.compactMap { ($0[key] as? NSNumber)?.doubleValue }))
            })
            let report: [String: Any] = ["coldSummary": coldSummary, "source": mode, "model": CodexRuntimeSettings.model, "tier": "standard",
                "metric": "client first answer text; UI rendering is a separate signed-app check",
                "sandbox": "readOnly", "samples": samples, "warmSummary": summaries,
                "queuedSamples": 0, "health": try JSONSerialization.jsonObject(with: encoder.encode(store.health))]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output, options: .atomic)
        }

        await store.flush()
        for index in 0..<5 {
            let client = CodexClient(settings: settings, diagnostics: store)
            let start = ProcessInfo.processInfo.systemUptime
            let sequence = try records().last?.sequence ?? 0
            var sample: [String: Any] = ["category": "coldPreparation", "sample": index]
            do {
                _ = try await client.prepare(conversation: .init(runtimeHome: settings.home.path, workspace: settings.scratch.path))
                sample["outcome"] = "completed"
            } catch { sample["outcome"] = "failed" }
            sample["preparationMS"] = (ProcessInfo.processInfo.systemUptime - start) * 1000
            await client.close(); await store.flush()
            let rows = try records().filter { $0.sequence > sequence && $0.event == "rpcResolved" }
            for (method, key) in [(DiagnosticMethod.initialize, "initializationMS"), (.accountRead, "accountMS"), (.threadStart, "threadMS")] {
                sample[key] = rows.first { $0.details.method == method }?.details.durationMS
            }
            samples.append(sample); try save()
        }

        let client = CodexClient(settings: settings, diagnostics: store)
        let prompts = ["What is 2 + 2? Reply with just the number.", "What is 3 + 5? Reply with just the number.",
                       "What is 10 - 3? Reply with just the number.", "What is 6 times 2? Reply with just the number.",
                       "What is 20 divided by 4? Reply with just the number."]
        for index in 0..<20 {
            // Alternate AB / BA to reduce ordering bias. Each pair has the
            // same prompt and a separately prepared empty thread, on one process.
            let efforts: [CodexReasoningEffort] = index % 2 == 0 ? [.medium, .low] : [.low, .medium]
            for effort in efforts {
                let conversation = CodexConversation(runtimeHome: settings.home.path, workspace: settings.scratch.path)
                let runID = UUID()
                var sample: [String: Any] = ["category": "warm", "sample": index, "effort": effort.rawValue, "runID": runID.uuidString, "stage": "preparation"]
                do {
                    let thread = try await client.prepare(conversation: conversation)
                    sample["stage"] = "turn"
                    let answer = try await client.run(prompt: prompts[index % prompts.count], threadID: thread, conversationID: conversation.id,
                                             effort: effort, runID: runID, diagnosticContext: store.context()) { _ in }
                    let correct = mode == "fixture" || answer.0.trimmingCharacters(in: .whitespacesAndNewlines) == ["4", "8", "7", "12", "5"][index % prompts.count]
                    sample["outcome"] = correct ? "completed" : "incorrect"
                    sample["stage"] = "complete"
                } catch { sample["outcome"] = "failed" }
                await store.flush()
                let rows = try records().filter { $0.context.runID == runID }
                if let start = rows.first(where: { $0.event == "clientRunStarted" })?.elapsedMilliseconds {
                    if let first = rows.first(where: { $0.event == "firstAnswerReceived" }) {
                        sample["firstTextMS"] = Double((first.details.observedElapsedMS ?? first.elapsedMilliseconds) - start)
                    }
                    if let end = rows.first(where: { $0.event == "turnTerminal" })?.elapsedMilliseconds {
                        sample["completionMS"] = Double(end - start)
                    }
                    if let dispatch = rows.first(where: { $0.event == "inputDispatched" })?.elapsedMilliseconds { sample["dispatchMS"] = Double(dispatch - start) }
                    if let ack = rows.first(where: { $0.event == "turnAcknowledged" })?.elapsedMilliseconds {
                        sample["acknowledgementMS"] = Double(ack - start)
                    }
                }
                if sample["outcome"] as? String == "completed", sample["firstTextMS"] == nil { sample["outcome"] = "incomplete" }
                if rows.contains(where: { $0.event == "firstToolActivity" }) { sample["category"] = "toolUsing" }
                samples.append(sample); try save()
            }
        }
        await client.close(); await store.flush(); try save()
        XCTAssertFalse(samples.contains { $0["outcome"] as? String != "completed" }, "See benchmark report; no automatic retries.")
        XCTAssertEqual(store.health.droppedRecords, 0)
        XCTAssertEqual(store.health.writeFailures, 0)
    }
}
