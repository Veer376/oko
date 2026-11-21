import AppKit
import ImageIO
import XCTest
@testable import Oko

extension OkoAgentRuntimeTests {
    func testCapturedScreensResizeWithoutEnlargingAndAttachmentsKeepTheirBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (width, height, expectedWidth, expectedHeight) in [(2560,1600,1280,800), (800,2000,512,1280),
            (640,480,640,480), (1280,800,1280,800), (1,1,1,1)] {
            let file = root.appendingPathComponent("\(width)-\(height).png")
            try HarnessDenseScreens.png(width: width, height: height, lines: []).write(to: file)
            let png = try Data(contentsOf: file)
            var context = WindowContextPacket(source: nil, invokedAt: Date())
            context.screenshotStatus = "captured"; context.screenshotPath = file.path
            context.imageWidth = width; context.imageHeight = height
            let captured = AgentAttachment(id: UUID(), name: "Context", path: "", kind: .file, createdAt: Date(), context: context)
            let attached = AgentAttachment(id: UUID(), name: "Image", path: file.path, kind: .image, createdAt: Date())
            let input = try await HarnessTurnInput.prepare(prompt: "Look", scenes: [], attachments: [captured, attached])
            let content = input.user["content"].array
            XCTAssertEqual(input.capturedImageParts, [2])
            XCTAssertEqual(content[0]["text"].string, "Look", "Newest-message ordering is unchanged")
            XCTAssertFalse(content[1]["text"].string?.contains(file.path) == true)
            let uri = try XCTUnwrap(content[2]["image_url"].string)
            XCTAssertTrue(uri.hasPrefix("data:image/jpeg;base64,"))
            let jpeg = try XCTUnwrap(Data(base64Encoded: String(uri.split(separator: ",", maxSplits: 1)[1])))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, expectedWidth); XCTAssertEqual(image.height, expectedHeight)
            XCTAssertEqual(input.images.first?.width, UInt32(expectedWidth)); XCTAssertEqual(input.images.first?.height, UInt32(expectedHeight))
            XCTAssertEqual(content[3]["image_url"].string, "data:image/png;base64," + png.base64EncodedString())
            XCTAssertEqual(input.images.map(\.source), [.window, .attachment])
            XCTAssertEqual(input.images.last?.width, UInt32(width))
            XCTAssertEqual(try Data(contentsOf: file), png, "Preparation never edits the staged capture")
        }
    }

    func testHistoryRemovesOnlyEarlierCapturedPartsAndKeepsCurrentScreensAcrossToolLoops() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("same.png")
        try HarnessDenseScreens.png(width: 40, height: 20, lines: []).write(to: file)
        let scene = HarnessDenseScreens.scene(file, width: 40, height: 20)
        let unavailable = SceneEvidence.unavailable(id: UUID(), invokedAt: Date(), target: nil, reason: .noWindow)
        let attached = AgentAttachment(id: UUID(), name: "Image", path: file.path, kind: .image, createdAt: Date())
        let first = try await HarnessTurnInput.prepare(prompt: "First", scenes: [scene], attachments: [attached])
        let next = try await HarnessTurnInput.prepare(prompt: "Next", scenes: [scene, scene, unavailable], attachments: [])
        var history = HarnessHistory(); history.append(first)
        let raw: JSONValue = .object(["type": .string("reasoning"), "encrypted_content": .string("opaque")])
        history.append(raw)
        let original = history.stored
        history.append(next)
        try FileManager.default.removeItem(at: file)
        let projected = history.requestItems
        XCTAssertEqual(history.stored, original + [next.user])
        XCTAssertEqual(projected[1], raw); XCTAssertEqual(projected[2], next.user)
        let firstParts = first.user["content"].array
        let oldParts = projected[0]["content"].array
        for index in firstParts.indices {
            if first.capturedImageParts.contains(index) {
                XCTAssertEqual(oldParts[index]["text"].string, "[Earlier screenshot removed]")
            } else { XCTAssertEqual(oldParts[index], firstParts[index]) }
        }
        XCTAssertEqual(oldParts.filter { $0["type"].string == "input_image" }.count, 1, "The ordinary attachment is retained")
        XCTAssertEqual(projected[2]["content"].array.filter { $0["type"].string == "input_image" }.count, 2)
        let tool: JSONValue = .object(["type": .string("function_call_output"), "call_id": .string("c"), "output": .string("done")])
        history.append(contentsOf: [raw, tool])
        XCTAssertEqual(history.requestItems, projected + [raw, tool], "A tool-loop step keeps this turn's frozen images")
        history.append(try await HarnessTurnInput.prepare(prompt: "Text only", scenes: [], attachments: []))
        XCTAssertEqual(history.requestItems.flatMap { $0["content"].array }.filter { $0["type"].string == "input_image" }.count, 1)
        XCTAssertEqual(history.stored[2], next.user, "Projection did not destroy the stored captures")
    }

    func testCapturePreparationRejectsCorruptImagesAndCancellation() async throws {
        XCTAssertThrowsError(try HarnessScreenshot.encode(Data("invalid".utf8)))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await HarnessTurnInput.prepare(prompt: "Never sent", scenes: [], attachments: [])
        }
        do { _ = try await task.value; XCTFail("Cancelled preparation completed") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}

/// Native offscreen synthetic windows: no desktop capture, permissions or real user content.
@MainActor
enum HarnessDenseScreens {
    static func png(width: Int = 2560, height: Int = 1600, lines: [String]) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 28, weight: .regular),
            .foregroundColor: NSColor.black]
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 30, y: height - 54 - index * 32), withAttributes: attributes)
        }
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    static func write(_ kind: String, to directory: URL) throws -> (file: URL, prompt: String, expected: [String]) {
        var lines: [String], prompt: String, expected: [String]
        if kind == "editor" {
            lines = ["Editor - DeliveryQueue.swift     main     Swift 6"] + (1...45).map { "\(String(format: "%02d", $0))  let batch\($0) = queue.pending.filter { $0.priority > \($0 % 4) }" }
            lines[18] = "18  func queueEmailDraft(_ message: Message) async throws {"
            lines[22] = "22      let retryLimit = 17"
            lines[29] = "29      let requestTimeoutMS = 4750"
            lines[40] = "40      let reviewState = \"READY_FOR_REVIEW\""
            prompt = "Read this editor screen. Give the function name on line 18, retryLimit, requestTimeoutMS and reviewState. Read from the image only."
            expected = ["queueEmailDraft", "17", "4750", "READY_FOR_REVIEW"]
        } else {
            func row(_ fields: [String]) -> String { fields.map { $0.padding(toLength: 15, withPad: " ", startingAt: 0) }.joined() }
            lines = ["Finance workbook - operations.xlsx     Sheet: Receivables     100%",
                row(["Row","Invoice","Client","Amount","Currency","Flight","Quarter","Status","Owner"])]
            for index in 1...40 {
                lines.append(row(["\(index)", "INV-\(2000 + index)", "Client-\(index)", "\(index * 113).25", "INR", "AL\(300+index)", "Q3-2026", "Paid", "Team-\(index % 4)"]))
            }
            lines[18] = row(["17", "INV-2047", "Northwind", "4850.75", "INR", "AL418", "Q4-2026", "Overdue", "Meera"])
            prompt = "Read the spreadsheet image. For row 17 give the invoice ID, amount, flight and quarter. Read from the image only."
            expected = ["INV-2047", "4850.75", "AL418", "Q4-2026"]
        }
        let file = directory.appendingPathComponent("dense-\(kind).png")
        try png(lines: lines).write(to: file)
        return (file, prompt, expected)
    }

    static func scene(_ file: URL, width: Int = 2560, height: Int = 1600) -> SceneEvidence {
        let now = Date()
        return .captured(.init(id: UUID(), invokedAt: now, capturedAt: now,
            target: .init(processID: 1, processLaunchedAt: now, bundleID: "fixture.app", application: "Synthetic",
                          windowID: 1, title: "Dense synthetic screen", bounds: .zero),
            imageWidth: width, imageHeight: height, imagePath: file.path))
    }
}
