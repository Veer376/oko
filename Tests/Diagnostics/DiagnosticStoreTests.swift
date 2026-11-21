import AVFoundation
import Foundation
import XCTest
@testable import Oko

final class DiagnosticStoreTests: XCTestCase {
    func testContinuousToolDiagnosticsStartRotateAndResumeAfterDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("continuous-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock()
        var limits = DiagnosticLimits()
        limits.captureSeconds = 5
        let store = DiagnosticStore(directory: root, limits: limits, now: { clock.now() }, continuousCapture: true)
        var context = store.context(interaction: UUID()); context.toolCallID = UUID()
        let firstID = try XCTUnwrap(store.captureSummary?.id)
        XCTAssertEqual(store.captureSummary?.state, .capturing)

        let first = "{\"name\":\"cua_repl_js\",\"arguments\":{\"code\":\"1+1\"}}"
        store.content(first, kind: .toolCall, context: context)
        clock.advance(6)
        let second = "{\"success\":true,\"contentItems\":[{\"type\":\"text\",\"text\":\"2\"}]}"
        store.content(second, kind: .toolResult, context: context)
        let nextID = try XCTUnwrap(store.captureSummary?.id)
        XCTAssertNotEqual(firstID, nextID, "Tool result must rotate expired content automatically")
        await store.flush()
        let nextText = try String(contentsOf: root.appendingPathComponent("sessions/\(nextID)/text.jsonl"), encoding: .utf8)
        XCTAssertTrue(nextText.contains("toolResult"), "The tool response that triggered rollover must be retained")

        store.deleteContent()
        await store.flush()
        let afterDelete = try XCTUnwrap(store.captureSummary?.id)
        XCTAssertNotEqual(nextID, afterDelete)
        store.content(first, kind: .toolCall, context: context)
        await store.flush()
        let restartedText = try String(contentsOf: root.appendingPathComponent("sessions/\(afterDelete)/text.jsonl"), encoding: .utf8)
        XCTAssertTrue(restartedText.contains("toolCall"), "Delete clears history but must not turn diagnostics off")
        XCTAssertFalse(store.recordsRawAudio, "Always-on diagnostics must never persist microphone samples")
    }

    func testContinuousToolDiagnosticsRotateAtByteLimitWithoutLosingValues() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("byte-rollover-diagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        var limits = DiagnosticLimits()
        limits.captureBytes = 700
        limits.contentBytes = 25_000
        let store = DiagnosticStore(directory: root, limits: limits, continuousCapture: true)
        var context = store.context(interaction: UUID()); context.toolCallID = UUID()
        let originalID = try XCTUnwrap(store.captureSummary?.id)
        for number in 0..<16 {
            store.content("{\"name\":\"cua_repl_js\",\"arguments\":{\"code\":\"step-\(number)\"}}",
                          kind: .toolCall, context: context)
        }
        await store.flush()
        XCTAssertNotEqual(store.captureSummary?.id, originalID)
        XCTAssertEqual(store.health.droppedContentBytes, 0)
        let sessionRoot = root.appendingPathComponent("sessions")
        let files = try FileManager.default.contentsOfDirectory(at: sessionRoot, includingPropertiesForKeys: nil)
            .map { $0.appendingPathComponent("text.jsonl") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        let contents = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        for number in 0..<16 { XCTAssertTrue(contents.contains("step-\(number)")) }
    }

    func testToolPayloadCaptureRequiresOptInAndRedactsCredentials() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var context = store.context(interaction: UUID()); context.toolCallID = UUID()
        let request = try XCTUnwrap(CodexToolDiagnosticPayload.request(.object([
            "tool": .string("cua_repl_js"), "namespace": .string("computer_use"),
            "arguments": .object(["code": .string("const x = await cua.listApps(); // api_key=do-not-log")])
        ])))
        XCTAssertNil(CodexToolDiagnosticPayload.request(.object([
            "tool": .string("arbitrary_file_upload"),
            "arguments": .object(["binary": .string("must-not-be-logged")])
        ])), "Only known CUA tool signatures may be captured")
        store.content(request, kind: .toolCall, context: context)
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions").path),
                       "Tool arguments must never persist without active content capture")

        let captureID = try XCTUnwrap(store.startCapture())
        store.content(request, kind: .toolCall, context: context)
        let packet = CodexPacket(result: .object([
            "success": .bool(true), "contentItems": .array([
                .object(["type": .string("text"), "text": .string("ok")]),
                .object(["type": .string("inputText"), "text": .string("native-response-observed")]),
                .object(["type": .string("image"), "data": .string("PRIVATE_SCREENSHOT_BYTES")])
            ])
        ]))
        store.content(CodexToolDiagnosticPayload.result(packet), kind: .toolResult, context: context)
        store.stopCapture(); await store.flush()
        let rows = try Data(contentsOf: root.appendingPathComponent("sessions/\(captureID)/text.jsonl"))
        let content = try XCTUnwrap(String(data: rows, encoding: .utf8))
        XCTAssertTrue(content.contains("toolCall")); XCTAssertTrue(content.contains("toolResult"))
        XCTAssertTrue(content.contains("native-response-observed"),
                      "Native inputText results must survive opt-in diagnostic projection")
        XCTAssertTrue(content.contains(context.toolCallID!.uuidString))
        XCTAssertFalse(content.contains("do-not-log"), "Diagnostic redaction must apply to tool code")
        XCTAssertFalse(content.contains("PRIVATE_SCREENSHOT_BYTES"), "Images must not enter the tool payload journal")
        XCTAssertTrue(content.contains("nontext_omitted"))
        for line in content.split(separator: "\n") {
            let record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let tool = try XCTUnwrap(record["text"] as? String)
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(tool.utf8)) as? [String: Any],
                            "Redacted tool arguments must remain parseable JSON")
        }
    }
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date()
        func now() -> Date { lock.withLock { value } }
        func advance(_ seconds: Double) { lock.withLock { value = value.addingTimeInterval(seconds) } }
    }
    private func make(_ limits: DiagnosticLimits = .init()) -> (DiagnosticStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID())")
        return (DiagnosticStore(directory: root, limits: limits), root)
    }
    private func manifest(_ root: URL, _ id: UUID) throws -> DiagnosticCaptureManifest {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DiagnosticCaptureManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("sessions/\(id.uuidString)/manifest.json")))
    }
    private func records(_ root: URL) throws -> [DiagnosticRecord] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("events-") }.flatMap {
                try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) }
            }.sorted { $0.sequence < $1.sequence }
    }

    func testMetadataCorrelationAndPrivateFilesWithoutContent() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        let ctx = store.context(interaction: UUID(), conversation: UUID())
        store.content("must not persist", kind: .prompt, context: ctx)
        for _ in 0..<10 { store.emit("rpcStarted", subsystem: .rpc, context: ctx, details: .init(method: .turnStart)) }
        await store.flush()
        let rows = try records(root)
        XCTAssertEqual(rows.count, 10); XCTAssertEqual(Set(rows.map(\.sequence)).count, 10)
        XCTAssertTrue(rows.allSatisfy { $0.context == ctx && $0.schemaVersion == 2 })
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions").path))
        for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
    }

    func testOptionalToolCorrelationDecodesHistoricalMetadataAndRoundTripsTypedDetails() throws {
        let historical = Data("{\"launchID\":\"\(UUID().uuidString)\",\"runID\":\"\(UUID().uuidString)\"}".utf8)
        let original = try JSONDecoder().decode(DiagnosticContext.self, from: historical)
        XCTAssertNil(original.toolCallID); XCTAssertNil(original.spanID); XCTAssertNil(original.parentSpanID)
        var context = original; context.toolCallID = UUID(); context.spanID = UUID(); context.parentSpanID = UUID()
        XCTAssertEqual(try JSONDecoder().decode(DiagnosticContext.self, from: JSONEncoder().encode(context)), context)
        let details = DiagnosticDetails(outcome: .failed, durationMS: 10, computerUse: .init(operation: .begin,
            channel: .host, failureCorrelationID: UUID(), delivery: .notDispatched, cleanup: .notRequired))
        XCTAssertEqual(try JSONDecoder().decode(DiagnosticDetails.self, from: JSONEncoder().encode(details)), details)
        XCTAssertNil(try JSONDecoder().decode(DiagnosticDetails.self, from: Data("{}".utf8)).computerUse)
    }

    func testStopUsesCommittedBytesAndEncodedBudget() async throws {
        var limits = DiagnosticLimits(); limits.captureBytes = 6_000
        let (store, root) = make(limits); defer { try? FileManager.default.removeItem(at: root) }
        let id = try XCTUnwrap(store.startCapture())
        store.content(String(repeating: "\u{1}", count: 4_000), kind: .prompt, context: store.context())
        await store.flush()
        let ended = try manifest(root, id)
        XCTAssertEqual(ended.capture.state, .incomplete)
        XCTAssertEqual(ended.capture.bytes, 0)
        XCTAssertGreaterThan(ended.capture.droppedBytes, 6_000)
        XCTAssertTrue(ended.artifacts.isEmpty)
    }

    func testOmissionIsNotReportedAsComplete() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        let id = try XCTUnwrap(store.startCapture())
        store.content(String(repeating: "x", count: 65_537), kind: .prompt, context: store.context())
        store.stopCapture(); await store.flush()
        XCTAssertEqual(try manifest(root, id).capture.state, .incomplete)
        XCTAssertGreaterThan(store.health.omissions, 0)
    }

    func testCaptureCutoffAndLateAudioCannotExtendOldSession() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var ctx = store.context(interaction: UUID()); ctx.recordingID = UUID()
        let a = try XCTUnwrap(store.startCapture())
        store.pcm(Data(repeating: 0, count: 640), offset: 0, context: ctx)
        store.stopCapture()
        let b = try XCTUnwrap(store.startCapture())
        store.stopCapture(reason: "writeFailure", expectedID: a)
        XCTAssertEqual(store.captureSummary?.id, b)
        XCTAssertEqual(store.captureSummary?.state, .capturing)
        store.finishAudio(context: ctx)
        store.content("late A", kind: .agentFinal, context: ctx, expectedCaptureID: a)
        store.stopCapture(); await store.flush()
        XCTAssertFalse(try manifest(root, a).artifacts[0].complete)
        XCTAssertTrue(try manifest(root, b).artifacts.isEmpty)
    }

    func testStderrBoundariesUTF8AndCredentialRedaction() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        let reader = DiagnosticStderrReader(store: store, context: store.context())
        reader.append(Data("before capture".utf8))
        let id = try XCTUnwrap(store.startCapture())
        reader.append(Data("\n{\"Authorization\":\"Bearer private-token\"}\nन".utf8))
        reader.append(Data("मस्ते\napi_key=secretvalue\n".utf8))
        reader.finish(); store.stopCapture(); await store.flush()
        let raw = try String(contentsOf: root.appendingPathComponent("sessions/\(id)/text.jsonl"), encoding: .utf8)
        XCTAssertFalse(raw.contains("before capture")); XCTAssertFalse(raw.contains("private-token"))
        XCTAssertFalse(raw.contains("secretvalue")); XCTAssertTrue(raw.contains("नमस्ते")); XCTAssertTrue(raw.contains("REDACTED"))
    }

    func testStderrCannotCrossSensitiveOperationBoundary() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var ctx = store.context(); ctx.connectionID = UUID()
        let connection = try XCTUnwrap(ctx.connectionID), id = try XCTUnwrap(store.startCapture())
        let reader = DiagnosticStderrReader(store: store, context: ctx)
        reader.append(Data("authentication-secret-prefix".utf8))
        store.allowProcessContent(connection, true)
        reader.append(Data("\nauthorized-before-config".utf8))
        store.sensitiveRequest(connection, begin: true)
        store.sensitiveRequest(connection, begin: false)
        reader.append(Data("\nafter-sensitive\n".utf8))
        store.stopCapture(); await store.flush()
        let text = try String(contentsOf: root.appendingPathComponent("sessions/\(id)/text.jsonl"), encoding: .utf8)
        XCTAssertFalse(text.contains("authentication-secret-prefix")); XCTAssertFalse(text.contains("authorized-before-config"))
        XCTAssertTrue(text.contains("after-sensitive"))
    }

    func testStderrSuffixCannotCrossCaptureOrEligibilityBoundary() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var ctx = store.context(); ctx.connectionID = UUID()
        let connection = try XCTUnwrap(ctx.connectionID)
        let reader = DiagnosticStderrReader(store: store, context: ctx)
        reader.append(Data("Authorization: forbidden-prefix".utf8))
        store.allowProcessContent(connection, true)
        let a = try XCTUnwrap(store.startCapture())
        reader.append(Data("forbidden-suffix\nAuthorization: A-prefix".utf8))
        store.stopCapture(); let b = try XCTUnwrap(store.startCapture())
        reader.append(Data("A-suffix\nvalid B line\nAuthorization: B-prefix".utf8))
        store.sensitiveRequest(connection, begin: true)
        store.sensitiveRequest(connection, begin: false)
        reader.append(Data("B-suffix\nvalid after sensitive\n".utf8))
        store.stopCapture(); await store.flush()
        let aPath = root.appendingPathComponent("sessions/\(a)/text.jsonl")
        XCTAssertFalse(FileManager.default.fileExists(atPath: aPath.path))
        let text = try String(contentsOf: root.appendingPathComponent("sessions/\(b)/text.jsonl"), encoding: .utf8)
        XCTAssertFalse(text.contains("suffix")); XCTAssertFalse(text.contains("prefix"))
        XCTAssertTrue(text.contains("valid B line")); XCTAssertTrue(text.contains("valid after sensitive"))
        XCTAssertGreaterThan(store.health.omissions, 0)
    }

    func testRefusedExportCannotOverwriteExistingManifest() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await store.flush()
        let output = root.appendingPathComponent("existing")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let bytes = Data("original manifest".utf8); try bytes.write(to: output.appendingPathComponent("manifest.json"))
        do { try await store.exportBundle(to: output); XCTFail("Expected refusal") } catch {}
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent("manifest.json")), bytes)
        XCTAssertEqual(store.health.exportFailures, 1)
    }

    func testExpiryAndRetentionWithControlledClock() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-clock-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock(); var limits = DiagnosticLimits(); limits.captureSeconds = 10; limits.contentAge = 20
        let store = DiagnosticStore(directory: root, limits: limits, now: { clock.now() })
        let id = try XCTUnwrap(store.startCapture()); clock.advance(11)
        store.content("expired", kind: .prompt, context: store.context())
        await store.flush(); XCTAssertEqual(try manifest(root, id).capture.reason, "expired")
        clock.advance(10)
        store.startCapture(); await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions/\(id)").path))
        store.stopCapture(); await store.flush()
    }

    func testSnapshotOnlyChangesAreCoalescedWithoutCreatingResources() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await store.flush()
        store.observe("testState", subsystem: .microphone, details: .init(phase: .idle, running: false))
        try await Task.sleep(for: .milliseconds(350))
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: Data(contentsOf: root.appendingPathComponent("status.json")))
        XCTAssertEqual(snapshot.components["microphone"]?.details.phase, .idle)
        XCTAssertEqual(snapshot.components["microphone"]?.details.running, false)
        XCTAssertNil(snapshot.components["process"])
        XCTAssertNil(snapshot.capture)
        XCTAssertTrue(try records(root).isEmpty)
    }

    func testSnapshotsKeepOwnedResourcesAndRejectObsoleteObservations() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var ctx = store.context(); ctx.connectionID = UUID()
        store.emit("processLaunching", subsystem: .process, context: ctx)
        store.emit("processLaunched", subsystem: .process, context: ctx, details: .init(pid: 42, running: true))
        store.emit("stderrReceived", subsystem: .process, context: ctx, details: .init(byteCount: 5))
        store.emit("rpcStarted", subsystem: .rpc, context: ctx, details: .init(pendingCount: 2))
        var old = ctx; old.connectionID = UUID()
        store.emit("packetDiscarded", subsystem: .rpc, context: old, details: .init(outcome: .discarded))
        store.emit("stdoutEOF", subsystem: .process, context: old)
        await store.flush()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: Data(contentsOf: root.appendingPathComponent("status.json")))
        XCTAssertEqual(snapshot.components["process"]?.details.pid, 42)
        XCTAssertEqual(snapshot.components["process"]?.details.running, true)
        XCTAssertEqual(snapshot.components["rpc"]?.details.pendingCount, 2)
        XCTAssertEqual(snapshot.components["rpc"]?.context.connectionID, ctx.connectionID)
    }

    func testOrphanedCaptureFilesRemainSubjectToRetention() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-orphan-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), folder = root.appendingPathComponent("sessions/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 2_048).write(to: folder.appendingPathComponent("audio.wav"))
        try Data("broken manifest".utf8).write(to: folder.appendingPathComponent("manifest.json"))
        var limits = DiagnosticLimits(); limits.contentBytes = 1_024; limits.captureBytes = 0
        let store = DiagnosticStore(directory: root, limits: limits); await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertGreaterThan(store.health.omissions, 0)
    }

    func testClassifiedCrashEvidenceExcludesRawDetails() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-crash-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let header = try JSONSerialization.data(withJSONObject: ["timestamp": "2026-10-12T10:00:00Z"])
        let currentImage = UUID(), legacyImage = UUID()
        for (name, date, image) in [("MacVoiceCompanion", "2026-10-12", legacyImage), ("Oko", "2026-11-12", currentImage)] {
            let body = try JSONSerialization.data(withJSONObject: ["procName": name, "secret": "private-path",
                "usedImages": [["name": name, "uuid": image.uuidString]], "exception": ["type": "EXC_BAD_ACCESS", "message": "private details"]])
            try (header + Data([10]) + body).write(to: folder.appendingPathComponent("\(name)-\(date).ips"))
        }
        let evidence = DiagnosticCrashEvidence.collect(directory: folder)
        XCTAssertTrue(evidence.scanned)
        XCTAssertEqual(evidence.reports.map(\.imageUUID), [currentImage.uuidString, legacyImage.uuidString])
        XCTAssertEqual(evidence.reports.map(\.exception), ["EXC_BAD_ACCESS", "EXC_BAD_ACCESS"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(evidence), as: UTF8.self).contains("private"))
    }

    func testProducerAdmissionMeasurements() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await store.flush()
        let context = store.context()
        var start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<1_000 { store.emit("measurement", subsystem: .collection, context: context) }
        let metadataUS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        await store.flush(); store.startCapture()
        start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 { store.content("synthetic measurement phrase", kind: .prompt, context: context) }
        let contentUS = (ProcessInfo.processInfo.systemUptime - start) * 10_000
        store.stopCapture(); await store.flush()
        print("DIAGNOSTIC_ADMISSION metadata_mean_us=\(metadataUS) content_mean_us=\(contentUS)")
        XCTAssertEqual(store.health.droppedRecords, 0)
    }

    func testTextAccountingAndMetadataOnlyExport() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        let id = try XCTUnwrap(store.startCapture())
        store.content("private prompt", kind: .prompt, context: store.context())
        store.stopCapture(); await store.flush()
        let saved = try manifest(root, id)
        XCTAssertEqual(saved.capture.bytes, saved.artifacts[0].committedBytes)
        let output = root.appendingPathComponent("export")
        try await store.exportBundle(to: output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent("content").path))
        let included = root.appendingPathComponent("export-content")
        try await store.exportBundle(to: included, sessionID: id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: included.appendingPathComponent("content/text.jsonl").path))
    }

    func testAudioGapSegmentsAndHeaderFromCommittedFrames() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var ctx = store.context(); ctx.recordingID = UUID()
        let id = try XCTUnwrap(store.startCapture())
        store.pcm(Data(repeating: 0, count: 640), offset: 0, context: ctx)
        store.pcm(Data(repeating: 0, count: 320), offset: 480, context: ctx)
        store.finishAudio(context: ctx); store.stopCapture(); await store.flush()
        let saved = try manifest(root, id)
        XCTAssertEqual(saved.artifacts.count, 2)
        XCTAssertEqual(saved.artifacts[0].frameCount, 320)
        XCTAssertEqual(saved.artifacts[1].frameOffset, 480)
        XCTAssertTrue(saved.artifacts[1].gap)
        XCTAssertFalse(saved.artifacts[1].complete)
    }

    func testWriterFailureIsVisibleAndDoesNotAcquireResources() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-file-\(UUID())")
        try Data().write(to: path); defer { try? FileManager.default.removeItem(at: path) }
        let store = DiagnosticStore(directory: path)
        store.emit("test", subsystem: .collection)
        await store.flush()
        XCTAssertGreaterThan(store.health.writeFailures, 0)
        let id = store.startCapture(); await store.flush()
        XCTAssertNotNil(id); XCTAssertEqual(store.captureSummary?.state, .incomplete)
    }

    func testBoundedAdmissionDropsWithoutBlocking() async throws {
        var limits = DiagnosticLimits(); limits.records = 0; limits.backlogBytes = 0
        let (store, root) = make(limits); defer { try? FileManager.default.removeItem(at: root) }
        store.emit("test", subsystem: .collection)
        let id = try XCTUnwrap(store.startCapture())
        store.content("drop", kind: .prompt, context: store.context())
        store.stopCapture(); await store.flush()
        XCTAssertGreaterThan(store.health.droppedRecords, 0)
        XCTAssertEqual(try manifest(root, id).capture.state, .incomplete)
    }

    func testRotationAndLegacyReadDoesNotChangeHistory() async throws {
        var limits = DiagnosticLimits(); limits.segmentBytes = 512; limits.metadataBytes = 1_024
        let (store, root) = make(limits); defer { try? FileManager.default.removeItem(at: root) }
        for _ in 0..<30 { store.emit("test", subsystem: .collection) }
        await store.flush()
        XCTAssertGreaterThan(try records(root).count, 0)
        XCTAssertLessThan(try records(root).count, 30)
    }

    func testRelaunchMarksUnfinishedCaptureIncomplete() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        let id = try XCTUnwrap(store.startCapture()); await store.flush()
        let next = DiagnosticStore(directory: root); await next.flush()
        XCTAssertNil(next.captureSummary)
        XCTAssertEqual(try manifest(root, id).capture.state, .incomplete)
    }

    @MainActor func testConvertedAudioIncludesConverterTail() async throws {
        let (store, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        var ctx = store.context(); ctx.recordingID = UUID()
        let id = try XCTUnwrap(store.startCapture())
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false))
        let worker = try XCTUnwrap(AudioSampleWorker(format: format, diagnostics: store, context: ctx, onEvent: { _, _ in }))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        buffer.frameLength = 4_800
        for index in 0..<4_800 { buffer.floatChannelData![0][index] = 0.1 }
        worker.enqueue(buffer)
        let finished = await worker.finishClip()
        let clip = try XCTUnwrap(finished)
        store.stopCapture(); await store.flush()
        let saved = try manifest(root, id)
        XCTAssertEqual(saved.artifacts[0].frameCount, clip.frameCount)
        let wav = try Data(contentsOf: root.appendingPathComponent("sessions/\(id)/\(saved.artifacts[0].file)"))
        XCTAssertEqual(wav, clip.wav)
    }

    func testTurnLedgerRetainsTurnEventsSeparatelyFromNoisyMetadata() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-ledger-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        var limits = DiagnosticLimits()
        limits.segmentBytes = 512
        limits.metadataBytes = 1_024
        limits.ledgerSegmentBytes = 64 * 1_024
        limits.ledgerBytes = 256 * 1_024
        let store = DiagnosticStore(directory: root, limits: limits, launchKind: .app)
        let ctx = store.context(interaction: UUID())
        store.emit("interactionStarted", subsystem: .app, context: ctx)
        store.emit("harnessModelCall", subsystem: .codex, context: ctx)
        store.emit("turnSummary", subsystem: .codex, context: ctx, details: .init(outcome: .completed))
        for _ in 0..<40 {
            store.emit("audioSent", subsystem: .microphone, context: ctx)
            store.emit("uiState", subsystem: .ui, context: ctx)
        }
        await store.flush()
        let ledgerFiles = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("ledger-") && $0.pathExtension == "jsonl" }
        XCTAssertEqual(ledgerFiles.count, 1)
        let ledgerText = try String(contentsOf: ledgerFiles[0], encoding: .utf8)
        XCTAssertTrue(ledgerText.contains("\"interactionStarted\""))
        XCTAssertTrue(ledgerText.contains("\"harnessModelCall\""))
        XCTAssertTrue(ledgerText.contains("\"turnSummary\""))
        XCTAssertFalse(ledgerText.contains("\"audioSent\""))
        XCTAssertFalse(ledgerText.contains("\"uiState\""))
    }
}
