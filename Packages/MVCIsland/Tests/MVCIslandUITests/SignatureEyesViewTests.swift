import AppKit
import MVCIslandCore
import SwiftUI
import XCTest
@testable import MVCIslandUI

@MainActor
final class SignatureEyesViewTests: XCTestCase {
    /// The mark must actually draw at the sizes the product uses it: the 23 pt
    /// notch mark and the 62 pt panel mark. Set SIGNATURE_EYES_SNAPSHOT_DIR to
    /// keep the rendered images for a visual check.
    func testMarkDrawsTwoEyesAtNotchAndPanelSize() throws {
        for (name, size) in [("notch", CGSize(width: 23, height: 16)), ("panel", CGSize(width: 62, height: 40))] {
            let view = SignatureEyes().frame(width: size.width, height: size.height).padding(8).background(.black)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 8
            let image = try XCTUnwrap(renderer.cgImage, name)
            let bitmap = NSBitmapImageRep(cgImage: image)
            var columns = Set<Int>()
            for x in 0..<bitmap.pixelsWide {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) where (bitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.6 { columns.insert(x); break }
            }
            // Two separate lit runs across the width: a left eye and a right eye.
            let runs = columns.sorted().reduce(into: [[Int]]()) { runs, x in
                if let last = runs.last?.last, x - last <= 2 { runs[runs.count - 1].append(x) } else { runs.append([x]) }
            }
            XCTAssertEqual(runs.count, 2, "\(name): expected two eyes, found \(runs.count) lit runs")
            if let directory = ProcessInfo.processInfo.environment["SIGNATURE_EYES_SNAPSHOT_DIR"], let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("signature-eyes-\(name).png"))
            }
        }
    }

    func testSmallMarksUseTheHeavierDrawing() {
        XCTAssertEqual(SignatureEyes.optical(for: CGSize(width: 23, height: 16)).optical, .micro)
        XCTAssertEqual(SignatureEyes.optical(for: CGSize(width: 24, height: 20)).optical, .micro)
        XCTAssertEqual(SignatureEyes.optical(for: CGSize(width: 62, height: 40)).optical, .display)
    }

    func testTheEyesReportWhatIsActuallyHappening() {
        func eyes(_ phase: AgentActivityPhase, microphone: Bool = false) -> SignatureEyeState {
            SignatureEyeState(IslandActivitySnapshot(id: "t", revision: 1, phase: phase, microphoneActive: microphone))
        }
        XCTAssertEqual(eyes(.idle), .idle)
        XCTAssertEqual(eyes(.completed), .idle)
        XCTAssertEqual(eyes(.preparingMicrophone), .loading)
        XCTAssertEqual(eyes(.connecting), .loading)
        XCTAssertEqual(eyes(.working), .working)
        XCTAssertEqual(eyes(.speaking), .speaking)
        XCTAssertEqual(eyes(.failed), .failing)
        XCTAssertEqual(eyes(.awaitingInput), .asking)
        // Real capture wins over whatever the phase label says.
        XCTAssertEqual(eyes(.working, microphone: true), .listening)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "terminal"), .type)
        XCTAssertEqual(SignatureEyeGesture(toolSymbol: "magnifyingglass"), .sweep)
        XCTAssertNil(SignatureEyeGesture(toolSymbol: "gearshape"))
    }
}
