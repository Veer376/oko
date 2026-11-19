import AppKit
import XCTest
@testable import Oko

/// The real opener on throwaway items. It opens windows and takes focus, so it runs only on
/// purpose: `TEST_RUNNER_OKO_OPEN_LIVE=1 xcodebuild test … -only-testing:OkoTests/OpenLiveTests`.
@MainActor
final class OpenLiveTests: XCTestCase {
    func testTheRealOpenerOpensEachKindAndSendsACommandFileToAnEditor() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OKO_OPEN_LIVE"] == "1", "Opens windows; set OKO_OPEN_LIVE=1 to run")
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("Oko open check " + UUID().uuidString.prefix(4))
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let pdf = folder.appendingPathComponent("Oko open check.pdf"), text = folder.appendingPathComponent("Oko open check.txt")
        let script = folder.appendingPathComponent("run.command")
        defer { try? files.removeItem(at: folder) }
        try Self.onePagePDF().write(to: pdf)
        try Data("Opened by Oko's open check. Safe to close.\n".utf8).write(to: text)
        try Data("#!/bin/sh\necho should never run\n".utf8).write(to: script)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        // The default app for a PDF or a web page is the user's choice, so only some are checked.
        let items: [(String, String?)] = [
            (pdf.path, nil), (text.path, "com.apple.TextEdit"), (script.path, nil), (folder.path, "com.apple.finder"),
            ("/System/Applications/TextEdit.app", "com.apple.TextEdit"), ("https://withoko.com", nil),
            ("x-apple.systempreferences:com.apple.Desktop-Settings.extension", "com.apple.systempreferences"),
        ]
        let opener = WorkspaceOpener()
        for (body, bundleID) in items {
            guard case .success(let target) = OpenTarget.resolve(body) else { XCTFail("Refused: \(body)"); continue }
            guard case .opened(let app) = await opener.open(target) else { XCTFail("Did not open: \(body)"); continue }
            XCTAssertNotNil(app, body)
            if let bundleID { XCTAssertEqual(app?.bundleID, bundleID, body) }
            if body == script.path { XCTAssertNotEqual(app?.bundleID, "com.apple.Terminal") }
            print("OPEN-CHECK \(target) -> \(app?.bundleID ?? "unknown")")
        }
    }

    private static func onePagePDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 120)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        context.beginPDFPage(nil)
        let line = NSAttributedString(string: "Opened by Oko's open check.", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        line.draw(at: CGPoint(x: 20, y: 50))
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage(); context.closePDF()
        return data as Data
    }
}
