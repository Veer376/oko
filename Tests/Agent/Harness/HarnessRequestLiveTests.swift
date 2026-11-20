import Foundation
import XCTest
@testable import Oko

/// Small opt-in route/contract checks. No comparative benchmark or real desktop actions.
@MainActor
final class HarnessRequestLiveTests: XCTestCase {
    func testLiveRequestAcceptance() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OKO_REQUEST_ACCEPTANCE"] == "1" else {
            throw XCTSkip("Opt-in request acceptance requires Oko stopped and OKO_REQUEST_ACCEPTANCE=1.")
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["OKO_REQUEST_ACCEPTANCE_OUTPUT"]))
        let authorization = ChatGPTAuthorization()
        do {
            let model = try await authorization.modelSelection()
            let store = DiagnosticStore(directory: output.appendingPathComponent("Diagnostics"))
            let workspace = output.appendingPathComponent("Scratch")
            var settings = CodexRuntimeSettings.standard; settings.scratch = workspace
            let runtime = try XCTUnwrap(OkoAgentRuntime.forLaunch(settings: settings, environment: ["OKO_HARNESS": "1"],
                authorizer: authorization, diagnostics: store, configuration: { _, _ in model }))
            do {
                _ = try await runtime.prepare(conversation: .init(runtimeHome: settings.home.path, workspace: workspace.path))
                let answer = try await runtime.run(prompt: "Reply with exactly OK. Do not use tools.", threadID: nil,
                    scene: nil, workspace: workspace, onDelta: { _ in }, onWorking: {})
                XCTAssertTrue(answer.text.contains("OK"))
                await runtime.shutdown()
                await store.flush()
            } catch { await runtime.shutdown(); throw error }
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let records = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jsonl" }
                .flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
            let calls = records.compactMap(\.details.modelCall)
            XCTAssertEqual(calls.count, 1)
            let tokens = try XCTUnwrap(calls.first?.tokens)
            XCTAssertGreaterThan(tokens.input, 0)
            let report: JSONValue = .object(["cacheWriteTokensReported": .bool(tokens.cacheWriteInput != nil),
                "tokens": try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(tokens))])
            try JSONEncoder().encode(report).write(to: output.appendingPathComponent("acceptance.json"), options: .atomic)
            await authorization.shutdown()
        } catch {
            await authorization.shutdown()
            // No raw server error or credential material reaches test output.
            XCTFail("Live request acceptance failed. Check the bounded diagnostics in the acceptance output.")
        }
    }
}
