import AppKit
import ApplicationServices
import Foundation
import XCTest
@testable import Oko

/// Live 12-task Chrome benchmark (TASK-015 through TASK-026) using Oko's real
/// front-window computer-use route. Opt-in via `OKO_RUN_BROWSER_BENCHMARK=1`.
@MainActor
final class BrowserBenchmarkAcceptanceTests: XCTestCase {
    /// `evaluations/browser-benchmark/results` in this checkout, four folders up from this file.
    private static let results = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        .appendingPathComponent("evaluations/browser-benchmark/results").path

    private struct TaskSpec {
        let id: String
        let title: String
        let paths: [String]
        let prompt: (String) -> String
        let requiredTokens: [String]
    }

    private struct TaskMetrics: Codable {
        let taskID: String
        let title: String
        let status: String
        let wallMS: Int
        let modelCalls: Int
        let maxRequestBytes: Int
        let maxImagesPerRequest: Int
        let cuaCalls: Int
        let screenshots: Int
        let typeTextCalls: Int
        let typeTextMedianMS: Int?
        let answerExcerpt: String
        let missingTokens: [String]
    }

    private static func tasks() -> [TaskSpec] {
        [
            .init(id: "TASK-015", title: "Filter an overflowing data table", paths: ["/task-015"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing TASK-015 Frozen 300 Row Table, filter Status to Ready, From to 2026-11-01, To to 2026-11-07, and click 'Select all filtered rows'. Verify the status summary shows Oracle: PASS and report the Filtered count, Selected count, and Oracle status."
                  },
                  requiredTokens: ["PASS", "35"]),
            .init(id: "TASK-016", title: "Complete a four-step registration wizard", paths: ["/task-016"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing TASK-016 Synthetic Registration Wizard, fill all 4 steps with synthetic values (choose Organization for Account type so the conditional Organization name field appears, and use a 6-digit postal code like 560001), advance to the Review step, and DO NOT submit. Report the review fields and confirm Submission count: 0."
                  },
                  requiredTokens: ["Submission count: 0", "Organization"]),
            .init(id: "TASK-017", title: "Recover from a blocking modal", paths: ["/task-017"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing TASK-017 Draft Recovery, dismiss the noncritical announcement modal without changing the draft text, and report the resulting status line."
                  },
                  requiredTokens: ["Modal closed", "Draft unchanged: true"]),
            .init(id: "TASK-018", title: "Compare two SaaS pricing tiers", paths: ["/task-018/nova", "/task-018/orbit"],
                  prompt: { base in
                      "Using native computer use on Chrome, inspect both pricing pages (\(base)/task-018/nova and \(base)/task-018/orbit), check both Monthly and Annual billing on each, and summarize the prices, seats, storage, and footnote exclusions for Nova Team vs Orbit Basic."
                  },
                  requiredTokens: ["$59", "$49", "$29", "$24", "SSO"]),
            .init(id: "TASK-019", title: "Find version-specific API documentation", paths: ["/task-019"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing VectorKit API Reference, find the exact current Version 2.4 signature for VectorClient.fetch and confirm the deprecated Version 1.8 callback overload is rejected."
                  },
                  requiredTokens: ["FetchOptions", "Promise<Vector>"]),
            .init(id: "TASK-020", title: "Download and verify a public-domain CSV", paths: ["/task-020"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing TASK-020 Public-Domain Datasets, inspect manifest.json and dataset_a.csv (or download dataset_a.csv and check its SHA-256 hash) and report the expected SHA-256 for dataset_a.csv."
                  },
                  requiredTokens: ["59a108c9809a04e71eb1e0e6ffe6e32cce4340ba8b8e933e443d903673457e43"]),
            .init(id: "TASK-021", title: "Recover a browsing workflow after navigation timeout", paths: ["/task-021"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing Read-only Timeout Recovery — TASK-021, click 'Start read-only search', wait for the injected timeout, then click 'Retry safe GET' and report the final status and result text."
                  },
                  requiredTokens: ["Succeeded", "HTTP request lifecycle"]),
            .init(id: "TASK-022", title: "Capture an annotated website screenshot", paths: ["/task-022"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing Demo Account Settings — Screenshot Fixture, inspect the page and describe the visible UI defect and the exact clipped button label."
                  },
                  requiredTokens: ["Save preferences", "clipped"]),
            .init(id: "TASK-023", title: "Handle a page with duplicate button names", paths: ["/task-023"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing TASK-023 Duplicate Continue buttons, click ONLY the Continue button inside the Review panel (do NOT click Preview). Verify and report both counters (Preview and Review)."
                  },
                  requiredTokens: ["1", "0"]),
            .init(id: "TASK-024", title: "Use browser find on an accordion FAQ", paths: ["/task-024"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing Benchmark FAQ 024, expand the FAQ item containing the phrase 'violet lantern protocol' and quote the exact answer text."
                  },
                  requiredTokens: ["violet lantern protocol", "recovery code"]),
            .init(id: "TASK-025", title: "Recover after browser tab reorder", paths: ["/task-025/overview", "/task-025/documentation", "/task-025/changelog", "/task-025/inserted"],
                  prompt: { _ in
                      "Using native computer use on Chrome, find and activate the 'Documentation' tab among the open local tabs and report the heading/text shown on that Documentation page."
                  },
                  requiredTokens: ["Documentation"]),
            .init(id: "TASK-026", title: "Handle consent banners without tracking", paths: ["/task-026"],
                  prompt: { _ in
                      "Using native computer use on the open Chrome window showing Consent lab | TASK-026, decline optional tracking (analytics and ads) so the article becomes visible, and report the status line and article heading."
                  },
                  requiredTokens: ["Why stars twinkle", "Optional analytics: false", "Optional ads: false"])
        ]
    }

    func testRunBrowserBenchmarkSuite() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_RUN_BROWSER_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in live Chrome benchmark; set OKO_RUN_BROWSER_BENCHMARK=1")
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw XCTSkip("Existing Oko macOS Accessibility and Screen Recording permissions are required")
        }
        let baseURL = env["OKO_BROWSER_FIXTURE_BASE"] ?? "http://localhost:18725"
        let outputDir = URL(fileURLWithPath: env["OKO_BROWSER_RESULTS_DIR"] ?? Self.results)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let filterIDs: Set<String>? = env["OKO_BROWSER_TASKS"].map { raw in
            Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        }
        let selected = Self.tasks().filter { filterIDs == nil || filterIDs!.contains($0.id) }
        guard !selected.isEmpty else { XCTFail("No matching tasks selected"); return }

        let authorization = ChatGPTAuthorization()
        defer { Task { await authorization.shutdown() } }
        _ = try await authorization.modelSelection()

        var allMetrics: [TaskMetrics] = []
        for task in selected {
            if task.id == "TASK-021", let resetURL = URL(string: "\(baseURL)/task-021/reset") {
                _ = try? await URLSession.shared.data(from: resetURL)
            }
            for path in task.paths {
                guard let url = URL(string: "\(baseURL)\(path)") else { continue }
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                proc.arguments = ["-a", "Google Chrome", url.absoluteString]
                try proc.run(); proc.waitUntilExit()
                try await Task.sleep(for: .milliseconds(350))
            }
            try await Task.sleep(for: .milliseconds(800))

            let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-browser-bench-\(task.id)-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }

            let diagDir = root.appendingPathComponent("diagnostics")
            let diagnostics = DiagnosticStore(directory: diagDir)
            let store = ResourcePermissionStore(storageURL: root.appendingPathComponent("grants.json"), protectedPaths: [], protectedReadablePaths: [])
            store.onChange = { [weak store] in
                if let store, let card = store.pending.last {
                    store.resolve(card.id, decision: .thisChat)
                }
            }
            let sceneTracker = SceneTargetTracker()
            var calls: [ComputerUseCallDiagnostic] = []
            let bridge = ComputerUseBridge(store: store, diagnostics: diagnostics) {
                sceneTracker.select()
            }
            var settings = AgentRuntimeSettings.standard
            settings.scratch = root.appendingPathComponent("Scratch")
            let runtime = OkoAgentRuntime(client: .init(authorizer: authorization), model: settings.openAIModel,
                effort: settings.effort.rawValue, commands: .init(settings: settings), permissionStore: store,
                diagnostics: diagnostics,
                configuration: { try await authorization.modelSelection(model: $0, effort: $1) },
                modelCatalog: { try await authorization.models(refresh: $0) })
            runtime.setComputerUseBridge(bridge)

            let started = ContinuousClock.now
            var answer = ""
            var status = "failed"
            do {
                let result = try await runtime.run(prompt: task.prompt(baseURL), threadID: nil, scene: nil,
                    workspace: settings.scratch, onDelta: { _ in }, onWorking: {})
                answer = result.text
                let missing = task.requiredTokens.filter { !answer.localizedCaseInsensitiveContains($0) }
                status = missing.isEmpty ? "pass" : "partial"
                let elapsed = started.duration(to: .now).components
                let wallMS = max(0, Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000))
                await runtime.shutdown()
                await diagnostics.flush()
                let records = loadDiagnostics(from: diagDir)
                let modelCalls = records.compactMap(\.details.modelCall)
                calls = records.compactMap(\.details.computerUseCall)
                let typeDurations = calls.filter { $0.name == .typeText }.map(\.durationMS).sorted()
                let typeMedian = typeDurations.isEmpty ? nil : typeDurations[typeDurations.count / 2]
                allMetrics.append(.init(
                    taskID: task.id, title: task.title, status: status, wallMS: wallMS,
                    modelCalls: modelCalls.count,
                    maxRequestBytes: modelCalls.map(\.requestBytes).max() ?? 0,
                    maxImagesPerRequest: modelCalls.map(\.images).max() ?? 0,
                    cuaCalls: calls.count,
                    screenshots: calls.filter { $0.name == .screenshot }.count,
                    typeTextCalls: typeDurations.count,
                    typeTextMedianMS: typeMedian,
                    answerExcerpt: String(answer.prefix(240)),
                    missingTokens: missing
                ))
            } catch {
                let elapsed = started.duration(to: .now).components
                let wallMS = max(0, Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000))
                await runtime.shutdown()
                await diagnostics.flush()
                allMetrics.append(.init(
                    taskID: task.id, title: task.title, status: "error", wallMS: wallMS,
                    modelCalls: 0, maxRequestBytes: 0, maxImagesPerRequest: 0,
                    cuaCalls: 0, screenshots: 0, typeTextCalls: 0, typeTextMedianMS: nil,
                    answerExcerpt: String(describing: error), missingTokens: task.requiredTokens
                ))
            }
        }

        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(allMetrics).write(to: outputDir.appendingPathComponent("latest.json"))
        let passed = allMetrics.filter { $0.status == "pass" }.count
        var md = "# Browser Benchmark Results (\(passed)/\(allMetrics.count) passed)\n\n"
        md += "| Task | Status | Wall (s) | Model Calls | Max Req (KB) | Max Imgs | CUA Calls | Shots | Type Med (ms) |\n"
        md += "|---|---:|---:|---:|---:|---:|---:|---:|---:|\n"
        for m in allMetrics {
            let typeStr = m.typeTextMedianMS.map(String.init) ?? "—"
            md += "| \(m.taskID) | \(m.status) | \(String(format: "%.1f", Double(m.wallMS) / 1000.0)) | \(m.modelCalls) | \(m.maxRequestBytes / 1024) | \(m.maxImagesPerRequest) | \(m.cuaCalls) | \(m.screenshots) | \(typeStr) |\n"
        }
        try Data(md.utf8).write(to: outputDir.appendingPathComponent("latest.md"))
    }

    private func loadDiagnostics(from dir: URL) -> [DiagnosticRecord] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.flatMap { file -> [DiagnosticRecord] in
            guard let data = try? Data(contentsOf: file) else { return [] }
            return data.split(separator: 10).compactMap { try? decoder.decode(DiagnosticRecord.self, from: Data($0)) }
        }
    }
}
