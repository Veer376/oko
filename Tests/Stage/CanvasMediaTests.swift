import os
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Oko

final class CanvasSVGSanitizerTests: XCTestCase {
    func testSanitizerPreservesCleanSVGAndNormalizesXlinkHref() throws {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 100 100">
          <defs>
            <linearGradient id="g1"><stop offset="0%" stop-color="#111"/><stop offset="100%" stop-color="#eee"/></linearGradient>
            <rect id="box" width="40" height="40"/>
          </defs>
          <use xlink:href="#box" x="10" y="10" fill="url(#g1)" style="opacity:0.8;stroke:#222"/>
        </svg>
        """
        let out = try CanvasSVGSanitizer.sanitize(Data(svg.utf8))
        let text = try XCTUnwrap(String(data: out, encoding: .utf8))
        XCTAssertTrue(text.contains("xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(text.contains("href=\"#box\""))
        XCTAssertFalse(text.contains("xlink:href"))
        XCTAssertTrue(text.contains("fill=\"url(#g1)\""))
        XCTAssertTrue(text.contains("opacity:0.8"))
    }

    func testSanitizerEnforcesUseLimit() {
        let uses = String(repeating: "<use href=\"#a\"/>", count: 70)
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"><defs><rect id=\"a\" width=\"1\" height=\"1\"/></defs>\(uses)</svg>"
        XCTAssertThrowsError(try CanvasSVGSanitizer.sanitize(Data(svg.utf8))) { err in
            XCTAssertEqual(err as? CanvasSVGSanitizer.Failure, .useLimitExceeded)
        }
    }
}

@MainActor
final class CanvasMediaStoreAndRewriterTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oko-media-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    private func makePNGData(width: Int = 100, height: Int = 80, r: CGFloat = 0.2, g: CGFloat = 0.5, b: CGFloat = 0.9) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func writeTestPNG(name: String, width: Int = 100, height: Int = 80, r: CGFloat = 0.2, g: CGFloat = 0.5, b: CGFloat = 0.9) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try makePNGData(width: width, height: height, r: r, g: g, b: b).write(to: url)
        return url
    }

    private func countMatchingPixels(in image: NSImage, predicate: (UInt8, UInt8, UInt8) -> Bool) -> Int {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hits = 0
        for idx in stride(from: 0, to: rgba.count, by: 4) {
            if predicate(rgba[idx], rgba[idx + 1], rgba[idx + 2]) { hits += 1 }
        }
        return hits
    }

    private func writeTestPDF(name: String) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 200, height: 120)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 20, y: 20, width: 80, height: 40))
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    func testLocalPNGCropAndPDFRendering() async throws {
        // Verify dot-prefixed Oko scratch root (~/.oko/scratch) is allowed while hidden children stay blocked.
        let dotOkoScratch = tempDir.appendingPathComponent(".oko/scratch", isDirectory: true)
        let dotOkoHarness = tempDir.appendingPathComponent(".oko/harness", isDirectory: true)
        try FileManager.default.createDirectory(at: dotOkoScratch.appendingPathComponent(".hidden", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dotOkoHarness, withIntermediateDirectories: true)
        let policy = CanvasMediaStore.LocalPathPolicy.standard(extraAllowedRoots: [dotOkoScratch])
        XCTAssertTrue(policy.isAllowed(dotOkoScratch.appendingPathComponent("Attachments/img.png")))
        XCTAssertFalse(policy.isAllowed(dotOkoScratch.appendingPathComponent(".hidden/img.png")))
        XCTAssertFalse(policy.isAllowed(dotOkoHarness.appendingPathComponent("accounts.json")))

        let pngURL = try writeTestPNG(name: "sample.png", width: 100, height: 80)
        let pdfURL = try writeTestPDF(name: "doc.pdf")
        let store = CanvasMediaStore()

        let croppedURL = try XCTUnwrap(store.register(rawSource: pngURL.path, crop: [0.25, 0.25, 0.5, 0.5]))
        let cropped = try await store.load(token: croppedURL.lastPathComponent)
        XCTAssertTrue(["image/png", "image/jpeg"].contains(cropped.mimeType))
        let src = try XCTUnwrap(CGImageSourceCreateWithData(cropped.data as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        XCTAssertEqual((props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 50)
        XCTAssertEqual((props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 40)

        let pdfTokenURL = try XCTUnwrap(store.register(rawSource: "\(pdfURL.path)#page=1"))
        let pdfPayload = try await store.load(token: pdfTokenURL.lastPathComponent)
        XCTAssertEqual(pdfPayload.mimeType, "image/jpeg")
        XCTAssertGreaterThan(pdfPayload.data.count, 200)
    }

    func testScreenSnapshotProviderAndClear() async throws {
        let snapURL = try writeTestPNG(name: "screen.png", width: 120, height: 60)
        let store = CanvasMediaStore(snapshotPathProvider: { requested in
            requested == "latest" ? snapURL : nil
        })
        let tokenURL = try XCTUnwrap(store.register(rawSource: "screen:latest"))
        let payload = try await store.load(token: tokenURL.lastPathComponent)
        XCTAssertEqual(payload.mimeType, "image/png")
        XCTAssertGreaterThan(payload.data.count, 100)

        store.clear()
        do {
            _ = try await store.load(token: tokenURL.lastPathComponent)
            XCTFail("Expected unknownToken after clear()")
        } catch let err as CanvasMediaStore.Failure {
            XCTAssertEqual(err, .unknownToken)
        }
    }

    func testLiveLockedDownCanvasWebViewRendersLocalPNGSVGAndOverlay() async throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = repo.appendingPathComponent("build/canvas-web", isDirectory: true)
        guard FileManager.default.fileExists(atPath: build.appendingPathComponent("renderer.js").path) else {
            throw XCTSkip("build/canvas-web not built")
        }

        let redPNG = try writeTestPNG(name: "red.png", width: 120, height: 80, r: 0.95, g: 0.1, b: 0.1)
        let greenPNG = try writeTestPNG(name: "green.png", width: 160, height: 80, r: 0.1, g: 0.9, b: 0.15)
        let blueRemoteData = try makePNGData(width: 140, height: 70, r: 0.1, g: 0.2, b: 0.95)
        let svgURL = tempDir.appendingPathComponent("live.svg")
        try "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\"><circle cx=\"32\" cy=\"32\" r=\"24\" fill=\"#f5c400\"/></svg>"
            .write(to: svgURL, atomically: true, encoding: .utf8)

        let approvedURL = ["https", "://cdn.example.org/blue.png"].joined()
        let blockedURL = ["https", "://unregistered.example.org/nope.png"].joined()
        let remoteCalls = OSAllocatedUnfairLock(initialState: 0)
        let store = CanvasMediaStore(remoteFetcher: { _ in
            remoteCalls.withLock { $0 += 1 }
            return blueRemoteData
        })
        store.allowRemoteURLs(from: "Verified visual: \(approvedURL)")

        let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appendingPathComponent("Design/present/canvas/spec.json")))
        let canvas = try await CanvasWebView.make(repository: repo, build: build, lockdown: .full, mediaStore: store)
        defer { canvas.close() }
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hostWindow.contentView = canvas.webView
        hostWindow.orderBack(nil)
        defer { hostWindow.orderOut(nil) }
        try await canvas.load()
        _ = try await canvas.start(spec: spec, format: "html", theme: "dark", viewportWidth: 900, viewportHeight: 900, columnX: 20)

        _ = try await canvas.apply(#"canvas(id: "c", title: "Media")"#, index: 0, beat: 0)
        _ = try await canvas.apply(#"image(on: "c", id: "pic", src: "\#(redPNG.path)", alt: "Red box", caption: "Local PNG")"#, index: 1, beat: 0)
        _ = try await canvas.apply(#"image(on: "c", id: "vec", src: "\#(svgURL.path)", alt: "Circle", class: "invert-dark")"#, index: 2, beat: 0)
        _ = try await canvas.apply(#"image(on: "c", id: "blocked", src: "\#(blockedURL)", alt: "Blocked fallback")"#, index: 3, beat: 0)
        let htmlPayload = "<div style=\"display:flex;gap:8px\"><img id=\"htmlimg\" src=\"\(approvedURL)\" width=\"140\" height=\"70\"/><svg viewBox=\"0 0 120 80\" width=\"120\" height=\"80\"><image id=\"svgimg\" href=\"\(redPNG.path)\" width=\"120\" height=\"80\"/></svg><img src=\"\(blockedURL)\"/></div>"
        let escapedPayload = htmlPayload.replacingOccurrences(of: "\"", with: "\\\"")
        _ = try await canvas.apply("html(on: \"c\", id: \"htmlmix\", text: \"\(escapedPayload)\")", index: 4, beat: 0)

        var loadedCount = 0
        var htmlImgWidth = 0
        var svgImgWidth = 0
        var totalImgsInHtml = -1
        var errorCardCount = 0
        for _ in 0..<60 {
            let state = try await canvas.call(
                """
                const figs = [...document.querySelectorAll('.oko-image')];
                const loaded = figs.filter(f => f.dataset.state === 'loaded' && f.querySelector('img')?.naturalWidth > 0).length;
                const errors = figs.filter(f => f.dataset.state === 'error').length;
                const shadow = document.querySelector('.oko-html')?.shadowRoot;
                const htmlImg = shadow?.getElementById('htmlimg');
                const svgImg = shadow?.getElementById('svgimg');
                const htmlImgW = (htmlImg && htmlImg.complete) ? htmlImg.naturalWidth : 0;
                const svgImgW = svgImg ? Math.round(svgImg.getBoundingClientRect().width) : 0;
                const totalImgs = shadow ? shadow.querySelectorAll('img').length : -1;
                return { loaded, errors, htmlImgW, svgImgW, totalImgs };
                """,
                [:]
            ) as? [String: Int]
            loadedCount = state?["loaded"] ?? 0
            errorCardCount = state?["errors"] ?? 0
            htmlImgWidth = state?["htmlImgW"] ?? 0
            svgImgWidth = state?["svgImgW"] ?? 0
            totalImgsInHtml = state?["totalImgs"] ?? -1
            if loadedCount == 2 && errorCardCount == 1 && htmlImgWidth == 140 && svgImgWidth >= 100 {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(loadedCount, 2, "Both local PNG and sanitized SVG image() parts should load")
        XCTAssertEqual(errorCardCount, 1, "Unregistered remote image() should show error fallback")
        XCTAssertEqual(htmlImgWidth, 140, "Provenance-approved <img> inside html() should load with naturalWidth 140")
        XCTAssertGreaterThanOrEqual(svgImgWidth, 100, "SVG <image> inside html() should render with non-zero width")
        XCTAssertEqual(totalImgsInHtml, 1, "Only the 1 approved <img> should remain in html(); unregistered <img> must be stripped")
        XCTAssertEqual(remoteCalls.withLock { $0 }, 1, "Only the single provenance-approved remote URL may invoke remoteFetcher")

        // Wait two frames for opacity transition / compositing before taking pixel snapshot.
        try await Task.sleep(for: .milliseconds(350))
        let snap = try await canvas.webView.takeSnapshot(configuration: nil)
        let redPixels = countMatchingPixels(in: snap) { r, g, b in r > 180 && g < 80 && b < 80 }
        let bluePixels = countMatchingPixels(in: snap) { r, g, b in b > 180 && r < 80 && g < 100 }
        XCTAssertGreaterThan(redPixels, 500, "Rendered snapshot should contain painted red pixels from image() and SVG <image>")
        XCTAssertGreaterThan(bluePixels, 500, "Rendered snapshot should contain painted blue pixels from <img> inside html()")

        _ = try await canvas.apply(#"image(on: "c", id: "pic", src: "\#(greenPNG.path)")"#, index: 5, beat: 1)
        var swappedWidth = 0
        for _ in 0..<60 {
            swappedWidth = (try await canvas.call(
                "return document.querySelectorAll('.oko-image')[0]?.querySelector('img')?.naturalWidth ?? 0;",
                [:]
            ) as? Int) ?? 0
            if swappedWidth == 160 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(swappedWidth, 160, "Same-id image() update should swap cleanly to 160px greenPNG")

        XCTAssertTrue(canvas.files.requests.contains { $0.url.contains("/media/") && $0.served })
        XCTAssertTrue(canvas.blocked.isEmpty, "Zero CSP violations expected for brokered media")
    }
}
