import AppKit
import XCTest
@testable import Oko

actor DeferredWindowCapturer: WindowScreenshotCapturing {
    private(set) var targets: [SceneTarget] = []
    private var waiter: CheckedContinuation<SceneImage, Error>?
    func capture(_ target: SceneTarget) async throws -> SceneImage {
        targets.append(target)
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func complete() {
        waiter?.resume(returning: .init(png: Data([1, 2, 3]), width: 800, height: 600, capturedAt: Date()))
        waiter = nil
    }
    func fail(_ reason: SceneCaptureFailure) { waiter?.resume(throwing: reason); waiter = nil }
}

@MainActor
final class SceneCaptureTests: XCTestCase {
    func target(_ window: UInt32 = 12) -> SceneTarget {
        .init(processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 10), bundleID: "test.application",
              application: "Test", windowID: window, title: "Document", bounds: CGRect(x: -800, y: 100, width: 800, height: 600))
    }
    func store() -> SceneArtifactStore {
        .init(root: FileManager.default.temporaryDirectory.appendingPathComponent("scene-tests-\(UUID())"))
    }
    func wait(_ condition: @escaping @MainActor () async -> Bool) async {
        for _ in 0..<300 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for scene fixture")
    }

    func testCaptureKeepsOriginalWindowAndProducesImageInputWithProvenance() async throws {
        let capturer = DeferredWindowCapturer(), store = store(), original = target()
        let invoked = Date(timeIntervalSince1970: 20)
        let lease = SceneCaptureLease(target: .success(original), capturer: capturer, store: store, invokedAt: invoked)
        await wait { await capturer.targets.count == 1 }
        let anotherWindow = target(99)
        XCTAssertNotEqual(original, anotherWindow)
        await capturer.complete()
        let evidence = await lease.resolve()
        guard case .captured(let scene) = evidence else { return XCTFail("Expected capture") }
        XCTAssertEqual(scene.target, original)
        XCTAssertEqual(scene.invokedAt, invoked)
        XCTAssertEqual(evidence.inputItems.last?["type"].string, "localImage")
        XCTAssertEqual(evidence.inputItems.last?["path"].string, scene.imagePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scene.imagePath))
        let manifest = URL(fileURLWithPath: scene.imagePath).deletingLastPathComponent().appendingPathComponent("manifest.json")
        XCTAssertEqual(try JSONDecoder().decode(SceneSnapshot.self, from: Data(contentsOf: manifest)), scene)
        lease.discard()
        await wait { !FileManager.default.fileExists(atPath: scene.imagePath) }
    }

    func testDeniedPermissionDoesNotInvokeCapturerOrInventAnImage() async {
        let capturer = DeferredWindowCapturer(), lease = SceneCaptureLease(target: .failure(.permissionDenied), capturer: capturer, store: store())
        let evidence = await lease.resolve()
        let count = await capturer.targets.count
        XCTAssertEqual(count, 0)
        XCTAssertEqual(evidence.inputItems.count, 1)
        XCTAssertTrue(evidence.summary.contains("Screen Recording"))
        XCTAssertFalse(evidence.summary.contains("microphone"))
        lease.discard()
    }

    func testSceneDiagnosticsCorrelateWithoutRecordingWindowContentOrImagePaths() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scene-diagnostic-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = DiagnosticStore(directory: root.appendingPathComponent("Diagnostics"))
        let capturer = DeferredWindowCapturer()
        let lease = SceneCaptureLease(target: .success(target()), capturer: capturer,
            store: .init(root: root.appendingPathComponent("Scenes")), diagnostics: diagnostics)
        await wait { await capturer.targets.count == 1 }
        await capturer.complete()
        guard case .captured(let snapshot) = await lease.resolve() else { return XCTFail("Expected image") }
        await diagnostics.flush()
        let directory = root.appendingPathComponent("Diagnostics")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try files.flatMap { try Data(contentsOf: $0).split(separator: 10).map { try decoder.decode(DiagnosticRecord.self, from: Data($0)) } }
        let sceneRows = rows.filter { $0.subsystem == .scene }
        XCTAssertEqual(sceneRows.map(\.event), ["sceneCaptureStarted", "sceneCaptureEnded"])
        XCTAssertTrue(sceneRows.allSatisfy { $0.context.sceneID == lease.id })
        let text = try files.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }.joined()
        XCTAssertFalse(text.contains(snapshot.target.bundleID))
        XCTAssertFalse(text.contains(snapshot.target.title))
        XCTAssertFalse(text.contains(snapshot.imagePath))
        lease.discard()
    }

    func testCancelledCaptureIgnoresNoncooperativeLateCompletionAndWritesNothing() async {
        let capturer = DeferredWindowCapturer(), store = store()
        var published = 0
        let lease = SceneCaptureLease(target: .success(target()), capturer: capturer, store: store) { _, _ in published += 1 }
        await wait { await capturer.targets.count == 1 }
        lease.discard()
        await capturer.complete()
        let evidence = await lease.resolve()
        guard case .unavailable(_, _, _, .cancelled) = evidence else { return XCTFail("Expected cancellation") }
        XCTAssertEqual(published, 0)
        let root = await store.root
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testRecordingReplacementRejectsOldTranscriptAndKeepsNewScene() async {
        let capturer = DeferredWindowCapturer(), binding = RecordingSceneBinding()
        let first = SceneCaptureLease(target: .failure(.noWindow), capturer: capturer, store: store())
        let second = SceneCaptureLease(target: .failure(.permissionDenied), capturer: capturer, store: store())
        let a = UUID(), b = UUID()
        binding.bind(a, scene: first, trace: nil)
        binding.bind(b, scene: second, trace: nil)
        XCTAssertNil(binding.take(a))
        XCTAssertEqual(binding.take(b)?.scene.id, second.id)
        XCTAssertNil(binding.take(b), "Only one final submission may take a recording's scene")
        second.discard()
    }

    func testFailedCaptureReportsTargetChangeWithoutSelectingAnotherWindow() async {
        let capturer = DeferredWindowCapturer(), lease = SceneCaptureLease(target: .success(target()), capturer: capturer, store: store())
        await wait { await capturer.targets.count == 1 }
        await capturer.fail(.targetChanged)
        let evidence = await lease.resolve()
        guard case .unavailable(_, _, let original, .targetChanged) = evidence else { return XCTFail("Expected target change") }
        XCTAssertEqual(original, target())
        let count = await capturer.targets.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(evidence.inputItems.count, 1)
        lease.discard()
    }

    func testRetentionPruningPreservesPinnedQueueArtifactAndUnrelatedFiles() async throws {
        let capturer = DeferredWindowCapturer(), store = store()
        let lease = SceneCaptureLease(target: .success(target()), capturer: capturer, store: store)
        await wait { await capturer.targets.count == 1 }
        await capturer.complete()
        guard case .captured(let scene) = await lease.resolve() else { return XCTFail("Expected image") }
        let root = await store.root, unrelated = root.appendingPathComponent("user-file.txt")
        try Data([7]).write(to: unrelated)
        let future = Date().addingTimeInterval(SceneArtifactStore.retention + 60)
        await store.prune(now: future)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scene.imagePath))
        lease.retainForHistory()
        // Resolve/release is scheduled on the owner; explicitly wait until pruning can remove it.
        await wait {
            await store.prune(now: future)
            return !FileManager.default.fileExists(atPath: scene.imagePath)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        try FileManager.default.removeItem(at: root)
    }

    func testWindowSelectionUsesTopmostVisibleStandardWindowOfExactProcess() {
        func row(_ id: UInt32, pid: Int32 = 42, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid,
             kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: target().bounds.dictionaryRepresentation]
        }
        let rows = [row(1, pid: 99), row(2, layer: 3), row(3, alpha: 0), row(4), row(5)]
        let selected = NativeWindowCapture.selectWindow(processID: 42, rows: rows)
        XCTAssertEqual(selected?[kCGWindowNumber as String] as? UInt32, 4)
        XCTAssertEqual(selected.flatMap(NativeWindowCapture.bounds), target().bounds)
        XCTAssertNil(NativeWindowCapture.selectWindow(processID: 123, rows: rows))
    }

    func testImageGeometryPreservesWholeWindowAcrossRetinaAndNegativeDisplayOrigin() {
        let rect = target().bounds
        XCTAssertEqual(NativeWindowCapture.imageSize(rect: rect, pixelsPerPoint: 1), CGSize(width: 800, height: 600))
        XCTAssertEqual(NativeWindowCapture.imageSize(rect: rect, pixelsPerPoint: 2), CGSize(width: 1600, height: 1200))
        XCTAssertEqual(NativeWindowCapture.imageSize(rect: CGRect(x: 0, y: -200, width: 5000, height: 2500), pixelsPerPoint: 2),
                       CGSize(width: 4096, height: 2048))
    }
    func testLiveWindowValidationRejectsOwnerTitleAndGeometryChanges() {
        let target = target()
        let row: [String: Any] = [kCGWindowNumber as String: target.windowID,
            kCGWindowOwnerPID as String: target.processID, kCGWindowName as String: target.title,
            kCGWindowBounds as String: target.bounds.dictionaryRepresentation]
        XCTAssertTrue(NativeWindowCapture.matches(target, row: row))
        for (key, value) in [(kCGWindowOwnerPID as String, Int32(99) as Any),
                             (kCGWindowName as String, "Different document" as Any),
                             (kCGWindowBounds as String, CGRect(x: 1, y: 1, width: 800, height: 600).dictionaryRepresentation as Any),
                             (kCGWindowNumber as String, UInt32(99) as Any)] {
            var changed = row; changed[key] = value
            XCTAssertFalse(NativeWindowCapture.matches(target, row: changed), key)
        }
    }

    func testDisplayCaptureExcludesOwnChromeButKeepsVisibleCanvasWindows() {
        let selfPID: pid_t = 100
        let otherPID: pid_t = 200
        let canvasID: CGWindowID = 777
        let notchID: CGWindowID = 888
        let externalID: CGWindowID = 999

        XCTAssertFalse(
            NativeDisplayCapture.shouldExcludeWindow(
                ownerPID: selfPID,
                windowID: canvasID,
                selfPID: selfPID,
                includedOwnWindowIDs: [canvasID]
            ),
            "Visible CanvasPanel windows must stay in the display capture so the agent sees open canvases"
        )
        XCTAssertTrue(
            NativeDisplayCapture.shouldExcludeWindow(
                ownerPID: selfPID,
                windowID: notchID,
                selfPID: selfPID,
                includedOwnWindowIDs: [canvasID]
            ),
            "Non-canvas Oko chrome windows (notch, settings, marks) remain excluded"
        )
        XCTAssertFalse(
            NativeDisplayCapture.shouldExcludeWindow(
                ownerPID: otherPID,
                windowID: externalID,
                selfPID: selfPID,
                includedOwnWindowIDs: [canvasID]
            ),
            "External app windows are never excluded"
        )
    }
}
