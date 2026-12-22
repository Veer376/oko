import AppKit
import ImageIO
import XCTest
@testable import Oko

extension OkoAgentRuntimeTests {
    func testCapturedScreensAndImageAttachmentsResizeWithoutEnlargingAndLeaveFilesUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // The file, the picture of the screen that is sent, and the same file sent as an attachment.
        for (width, height, screen, attachment) in [(2560, 1600, [1024, 640], [1280, 800]), (1125, 2436, [472, 1024], [591, 1280]),
            (800, 2000, [410, 1024], [512, 1280]), (640, 480, [640, 480], [640, 480]), (1280, 800, [1024, 640], [1280, 800]), (1, 1, [1, 1], [1, 1])] {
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
            XCTAssertEqual(input.capturedImages, [2: file.path])
            XCTAssertEqual(input.attachedImages, [3: file.path])
            XCTAssertEqual(content[0]["text"].string, "Look", "Newest-message ordering is unchanged")
            XCTAssertFalse(content[1]["text"].string?.contains(file.path) == true)
            for (partIndex, expected) in [(2, screen), (3, attachment)] {
                let uri = try XCTUnwrap(content[partIndex]["image_url"].string)
                XCTAssertTrue(uri.hasPrefix("data:image/jpeg;base64,"))
                let jpeg = try XCTUnwrap(Data(base64Encoded: String(uri.split(separator: ",", maxSplits: 1)[1])))
                let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual([image.width, image.height], expected)
            }
            XCTAssertEqual(input.images.map(\.source), [.window, .attachment])
            XCTAssertEqual(input.images.map(\.width), [UInt32(screen[0]), UInt32(attachment[0])])
            XCTAssertEqual(input.images.map(\.height), [UInt32(screen[1]), UInt32(attachment[1])])
            XCTAssertNotNil(input.imageEncodeMS)
            XCTAssertGreaterThan(input.encodedImageBytes ?? 0, 0)
            XCTAssertEqual(try Data(contentsOf: file), png, "Preparation never edits the staged PNG on disk")
        }
    }

    func testHistoryRemovesEarlierCapturesAndAttachmentsWhileKeepingCurrentTurnImagesAcrossToolLoops() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("same.png")
        try HarnessDenseScreens.png(width: 40, height: 20, lines: []).write(to: file)
        let scene = HarnessDenseScreens.scene(file, width: 40, height: 20)
        let unavailable = SceneEvidence.unavailable(id: UUID(), invokedAt: Date(), target: nil, reason: .noWindow)
        let attached = AgentAttachment(id: UUID(), name: "iPhone screenshot.png", path: file.path, kind: .image, createdAt: Date())
        let first = try await HarnessTurnInput.prepare(prompt: "First", scenes: [scene], attachments: [attached])
        let next = try await HarnessTurnInput.prepare(prompt: "Next", scenes: [scene, scene, unavailable], attachments: [attached])
        var history = HarnessHistory(); history.append(first)
        let raw: JSONValue = .object(["type": .string("reasoning"), "encrypted_content": .string("opaque")])
        history.append(raw)
        let original = history.stored
        // Within turn 1 (including tool loops), the attachment stays as pixels.
        XCTAssertEqual(history.requestItems[0]["content"].array.filter { $0["type"].string == "input_image" }.count, 2)
        history.append(next)
        try FileManager.default.removeItem(at: file)
        let projected = history.requestItems
        XCTAssertEqual(history.stored, original + [next.user])
        XCTAssertEqual(projected[1], raw); XCTAssertEqual(projected[2], next.user)
        let firstParts = first.user["content"].array
        let oldParts = projected[0]["content"].array
        for index in firstParts.indices {
            if first.capturedImages[index] != nil {
                XCTAssertEqual(oldParts[index]["text"].string,
                               "[Earlier screenshot removed. To see it again: view_image \(file.path)]",
                               "The note names the file so the model can ask for it back")
            } else if first.attachedImages[index] != nil {
                XCTAssertEqual(oldParts[index]["text"].string,
                               "[Earlier attached image removed. To see it again: view_image \(file.path)]",
                               "Earlier attached images become view_image notes so they are not re-uploaded")
            } else { XCTAssertEqual(oldParts[index], firstParts[index]) }
        }
        XCTAssertEqual(oldParts.filter { $0["type"].string == "input_image" }.count, 0, "No earlier images remain in turn 1")
        XCTAssertEqual(projected[2]["content"].array.filter { $0["type"].string == "input_image" }.count, 3)
        let tool: JSONValue = .object(["type": .string("function_call_output"), "call_id": .string("c"), "output": .string("done")])
        history.append(contentsOf: [raw, tool])
        XCTAssertEqual(history.requestItems, projected + [raw, tool], "A tool-loop step keeps this turn's frozen images")
        history.append(try await HarnessTurnInput.prepare(prompt: "hi", scenes: [], attachments: []))
        XCTAssertEqual(history.requestItems.flatMap { $0["content"].array }.filter { $0["type"].string == "input_image" }.count, 0,
                       "A text-only follow-up sends zero prior screenshots or attachments")
        XCTAssertEqual(history.stored[2], next.user, "Projection did not destroy the stored images")
    }

    func testViewImageShowsAFileThisTurnAndLeavesANoteOnLaterTurns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("earlier.png")
        try HarnessDenseScreens.png(width: 2560, height: 1664, lines: ["INV-1042"]).write(to: file)
        func call(_ arguments: String) -> HarnessFunctionCall { .init(id: "v1", name: HarnessImageTool.name, arguments: arguments) }

        let shown = await HarnessImageTool.run(call(#"{"path":"\#(file.path)"}"#), workspace: root)
        XCTAssertEqual(shown.path, file.standardizedFileURL.path)
        XCTAssertEqual(shown.item?["type"].string, "imageView")
        let blocks = shown.response["output"].array
        XCTAssertTrue(blocks[0]["image_url"].string?.hasPrefix("data:image/jpeg;base64,") == true)
        XCTAssertEqual(blocks[1]["text"].string, "Image: 1280 × 832", "A viewed image is sized like an attachment")

        let relative = await HarnessImageTool.run(call(#"{"path":"earlier.png"}"#), workspace: root)
        XCTAssertNotNil(relative.path, "A bare name is a file in the workspace")
        for bad in [#"{"path":"\#(root.path)/missing.png"}"#, #"{"path":"\#(root.path)"}"#, "{}", "not json"] {
            let refused = await HarnessImageTool.run(call(bad), workspace: root)
            XCTAssertNil(refused.path); XCTAssertNil(refused.item)
            XCTAssertNotNil(refused.response["output"].string, "A failure is one plain sentence, never an image")
        }
        let text = root.appendingPathComponent("notes.png"); try Data("not an image".utf8).write(to: text)
        let unreadable = await HarnessImageTool.run(call(#"{"path":"\#(text.path)"}"#), workspace: root)
        XCTAssertEqual(unreadable.response["output"].string, "That file could not be read as an image.")
        let stopped = await HarnessImageTool.run(call(#"{"path":"\#(file.path)"}"#), workspace: root, refusal: "interrupted by user")
        XCTAssertNil(stopped.path)

        var history = HarnessHistory()
        history.append(try await HarnessTurnInput.prepare(prompt: "What was the invoice?", scenes: [], attachments: []))
        history.append(viewedImage: shown.response, path: shown.path)
        XCTAssertEqual(history.requestItems[1], shown.response, "The image stays through its own turn")
        history.append(try await HarnessTurnInput.prepare(prompt: "Thanks", scenes: [], attachments: []))
        XCTAssertEqual(history.requestItems[1]["output"].string,
                       "[Image removed. To see it again: view_image \(file.standardizedFileURL.path)]")
        XCTAssertEqual(history.requestItems[1]["call_id"].string, "v1", "The call keeps its answer")
        XCTAssertEqual(history.stored[1], shown.response, "Projection did not change what is stored")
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
