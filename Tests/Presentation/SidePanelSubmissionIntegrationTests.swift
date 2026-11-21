import Foundation
import XCTest
@testable import Oko

@MainActor
final class SidePanelSubmissionIntegrationTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    func testDisplayedWindowEvidenceSurvivesTheSendBoundary() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let composer = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        let target = SceneTarget(processID: 42, processLaunchedAt: Date(), bundleID: "fixture.external",
            application: "External fixture", windowID: 12, title: "Original window", bounds: .init(x: -500, y: 20, width: 400, height: 600))
        let scene = SceneCaptureLease(target: .success(target), capturer: IntegrationWindowCapturer(png: png),
            store: SceneArtifactStore(root: root.appendingPathComponent("Scenes")))
        composer.setScene(scene)
        await wait { !composer.isPreparing }
        guard case .captured(let shown) = composer.context else { return XCTFail("Expected captured fixture") }
        let submission = try XCTUnwrap(composer.takeSubmission())
        let evidence = await submission.scene?.resolve()
        XCTAssertEqual(evidence, .captured(shown))
        XCTAssertEqual(shown.target, target)
        XCTAssertTrue(composer.attachments.isEmpty)
        XCTAssertNil(composer.context)
        submission.scene?.discard()
        await wait { !FileManager.default.fileExists(atPath: shown.imagePath) }
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("panel-integration-" + UUID().uuidString)
    }
    private func wait(_ condition: @escaping @MainActor () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<300 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for panel integration", file: file, line: line)
    }
}

private struct IntegrationWindowCapturer: WindowScreenshotCapturing {
    let png: Data
    func capture(_ target: SceneTarget) async throws -> SceneImage {
        SceneImage(png: png, width: 1, height: 1, capturedAt: Date())
    }
}
