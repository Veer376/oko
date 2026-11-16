import Foundation
import CoreGraphics
import ImageIO
@testable import Oko

enum HarnessBenchmarkRequests {
    struct Prompt {
        let id: String
        let cohort: String
        let text: String
        var scene: SceneEvidence? = nil
        var image: Data? = nil

        func codexInput(style: CodexJSON) -> [CodexJSON] {
            [.object(["type": .string("text"), "text": .string(text)]), style] + (scene?.inputItems ?? [])
        }

        func message(style: CodexJSON) -> CodexJSON {
            var content = [Self.textItem(text), Self.textItem(style["text"].string ?? "")]
            if let image {
                content.append(.object(["type": .string("input_image"), "image_url": .string("data:image/png;base64," + image.base64EncodedString()), "detail": .string("auto")]))
            }
            return .object(["type": .string("message"), "role": .string("user"), "content": .array(content)])
        }

        static func textItem(_ text: String, output: Bool = false) -> CodexJSON {
            .object(["type": .string(output ? "output_text" : "input_text"), "text": .string(text)])
        }
    }

    static let seeds = [("name", "Marin"), ("place", "Orchard"), ("day", "Monday"), ("number", "Eight"), ("color", "Violet")]

    static func seedPrompt(_ pair: (String, String)) -> Prompt {
        .init(id: "seed-\(pair.0)", cohort: "follow-up", text: "Remember this \(pair.0): \(pair.1). Reply with exactly \(pair.1) and nothing else.")
    }

    static func seedHistory(style: CodexJSON) -> [CodexJSON] {
        seeds.flatMap { pair in
            [seedPrompt(pair).message(style: style), .object(["type": .string("message"), "role": .string("assistant"), "content": .array([Prompt.textItem(pair.1, output: true)])])]
        }
    }

    static func prompts(workspace: URL) throws -> [Prompt] {
        let short = ["Why does ice float in water?", "Why do we see stars at night?", "What's the difference between weather and climate?",
                     "How does a seed sprout?", "Why do some leaves change color in fall?", "How does a magnet pick up a paper clip?"]
        let images: [(Double, Double, Double, String)] = [(0.85, 0.1, 0.1, "What color is the square in this picture?"),
            (0.1, 0.2, 0.9, "Is the blue shape above or below the black line?"),
            (0.1, 0.8, 0.2, "How many green squares are visible?")]
        var prompts = short.enumerated().map { Prompt(id: "short-\($0.offset + 1)", cohort: "short", text: $0.element + " Answer in one sentence.") }
        for (index, spec) in images.enumerated() {
            let path = workspace.appendingPathComponent("image-\(index + 1).png")
            let png = try makeImage(index: index, color: (spec.0, spec.1, spec.2), to: path)
            let timestamp = Date(timeIntervalSince1970: 0)
            let target = SceneTarget(processID: 0, processLaunchedAt: timestamp, bundleID: "benchmark.fixture", application: "Synthetic image", windowID: 0,
                                     title: "Color shapes", bounds: CGRect(x: 0, y: 0, width: 192, height: 192))
            let scene = SceneEvidence.captured(.init(id: UUID(), invokedAt: timestamp, capturedAt: timestamp, target: target,
                                                      imageWidth: 192, imageHeight: 192, imagePath: path.path))
            prompts.append(.init(id: "image-\(index + 1)", cohort: "image", text: spec.3, scene: scene, image: png))
        }
        for (index, word) in ["color", "day", "name"].enumerated() {
            prompts.append(.init(id: "follow-up-\(index + 1)", cohort: "follow-up", text: "What \(word) did I ask you to remember? Reply with just that word."))
        }
        return prompts
    }

    private static func makeImage(index: Int, color: (Double, Double, Double), to url: URL) throws -> Data {
        guard let context = CGContext(data: nil, width: 192, height: 192, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw HarnessBenchmarkIssue.invalidOutput
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(.init(x: 0, y: 0, width: 192, height: 192))
        if index == 1 {
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(.init(x: 15, y: 84, width: 162, height: 5))
        }
        context.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
        if index == 2 {
            for x in [24, 78, 132] { context.fill(.init(x: x, y: 78, width: 36, height: 36)) }
        } else {
            context.fill(.init(x: 67, y: index == 1 ? 110 : 67, width: 58, height: 58))
        }
        guard let image = context.makeImage(), let output = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw HarnessBenchmarkIssue.invalidOutput
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw HarnessBenchmarkIssue.invalidOutput }
        return try Data(contentsOf: url)
    }

    static var appTools: [CodexDynamicTool] {
        // Read definitions without starting the helper or granting a tool lease.
        let bridge = ComputerUseBridge(configuration: .init(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: [], environment: [:]))
        return bridge.tools.map { tool in
            .init(name: tool.name, directAlias: tool.directAlias, description: tool.description, inputSchema: tool.inputSchema,
                  run: { _ in throw HarnessBenchmarkIssue.unexpectedTool })
        }
    }

    static func leanTools(codexBody: CodexJSON, appTools: [CodexDynamicTool]) throws -> [CodexJSON] {
        // Copy the schema actually emitted by the pinned exec_command handler, including its selected options.
        guard let shell = tools(in: codexBody).first(where: { ["exec_command", "shell_command"].contains($0["name"].string ?? "") }),
              shell["parameters"] != .null else { throw HarnessBenchmarkIssue.captureUnavailable }
        return [function("execute_command", "Run a shell command in the current work folder.", shell["parameters"]),
                function("request_permissions", "Ask the user for folder or network access.", schema(["path": "string", "access": "string", "network": "boolean", "reason": "string"], required: ["reason"])),
                function("ask_user", "Ask the user a question and wait for their answer.", schema(["question": "string"], required: ["question"]))] +
            appTools.map { function($0.name, $0.description, $0.inputSchema) }
    }

    static func function(_ name: String, _ description: String, _ parameters: CodexJSON) -> CodexJSON {
        .object(["type": .string("function"), "name": .string(name), "description": .string(description), "parameters": parameters, "strict": .bool(false)])
    }

    static func schema(_ properties: [String: String], required: [String]) -> CodexJSON {
        .object(["type": .string("object"), "properties": .object(properties.mapValues { .object(["type": .string($0)]) }),
                 "required": .array(required.map(CodexJSON.string)), "additionalProperties": .bool(false)])
    }

    static func tools(in request: CodexJSON) -> [CodexJSON] {
        func flatten(_ tools: [CodexJSON]) -> [CodexJSON] {
            tools.flatMap { tool in tool["type"].string == "namespace" ? flatten(tool["tools"].array) : [tool] }
        }
        return flatten(request["tools"].array + request["input"].array.filter { $0["type"].string == "additional_tools" }.flatMap { $0["tools"].array })
    }
}

struct HarnessBenchmarkCapture {
    let body: Data
    let request: CodexJSON
    static let kind = "loopback-http-reconstruction"

    static func read(root: URL, turn: String) throws -> Self {
        guard let id = UUID(uuidString: turn) else { throw HarnessBenchmarkIssue.captureUnavailable }
        let file = root.appendingPathComponent(id.uuidString.lowercased() + ".json")
        let data = try Data(contentsOf: file)
        let request = try JSONDecoder().decode(CodexJSON.self, from: data)
        guard request["model"].string == CodexRuntimeSettings.model, request["reasoning"]["effort"].string == "low",
              request["store"] == .bool(false), request["stream"] == .bool(true), request["previous_response_id"] == .null,
              !request["input"].array.isEmpty else { throw HarnessBenchmarkIssue.captureUnavailable }
        return .init(body: data, request: request)
    }
}
