import Foundation
import ImageIO

/// A window's current observation. Native capture identity never crosses the helper boundary.
struct ComputerUseObservation {
    struct Element {
        let row: Int
        let token: String
        let value: ScriptValue
    }
    let session: NativeDriverSession
    let elements: [Element]
    let tree: String
    let truncated: Bool
    let degradedReason: String?
    var capture: String?
    var image: ScriptImage?
    var imageWidth: Int?
    var imageHeight: Int?

    init(_ result: NativeDriverValue, target: SceneTarget, session: NativeDriverSession, screenshot: Bool) throws {
        let data = result.toolData
        guard result["isError"] != .bool(true), data["pid"] == .integer(Int(target.processID)),
              data["window_id"] == .integer(Int(target.windowID)) else {
            throw ComputerUseRefusal("Driver did not return the requested window.", code: data["code"].string ?? "invalidObservation")
        }
        self.session = session
        tree = data["tree_markdown"].string ?? ""
        truncated = data["truncated"] == .bool(true)
        degradedReason = data["degraded_reason"].string
        let snapshot = data["snapshot_id"].string
        var rows = Set<Int>(), tokens = Set<String>()
        elements = try data["elements"].array.compactMap { item in
            guard let row = item["element_index"].int, row >= 0, let token = item["element_token"].string else { return nil }
            guard let snapshot, token == "\(snapshot):\(row)", rows.insert(row).inserted, tokens.insert(token).inserted,
                  let role = item["role"].string, item["display_only"] != .bool(true) else {
                throw ComputerUseRefusal("Driver returned invalid element identity.", code: "invalidObservation")
            }
            var fields: [String: ScriptValue] = ["row": .number(Double(row)), "token": .string(token), "role": .string(role)]
            for (native, own) in [("label", "name"), ("value", "value"), ("identifier", "identifier"),
                                  ("enabled", "enabled"), ("selected", "selected"), ("actions", "actions")] {
                if item[native] != .null { fields[own] = item[native].script }
            }
            return Element(row: row, token: token, value: .object(fields))
        }
        if screenshot {
            guard let capture = data["capture_id"].string, !capture.isEmpty,
                  let encoded = result["content"].array.first(where: { $0["type"] == .string("image") && $0["mimeType"] == .string("image/png") })?["data"].string,
                  let image = Self.image(encoded), data["screenshot_width"] == .integer(image.width),
                  data["screenshot_height"] == .integer(image.height) else {
                throw ComputerUseRefusal("Driver did not return a verified window PNG. Take a fresh look.", code: "invalidObservation")
            }
            self.capture = capture; self.image = image
            imageWidth = image.width; imageHeight = image.height
        }
    }
    var value: ScriptValue {
        var fields: [String: ScriptValue] = ["elements": .array(elements.map(\.value)), "tree": .string(tree),
                                           "complete": .bool(false), "truncated": .bool(truncated)]
        if let degradedReason { fields["degradedReason"] = .string(degradedReason) }
        return .object(fields)
    }
    func matches(_ selector: ComputerUseSelector) -> [Element] { elements.filter { selector.matches($0.value) } }
    func token(for target: ComputerUseTarget) throws -> String {
        switch target {
        case .row(let row):
            if let element = elements.first(where: { $0.row == row }) { return element.token }
        case .token(let token):
            if elements.contains(where: { $0.token == token }) { return token }
        case .selector(let selector):
            let matches = matches(selector)
            guard !truncated, degradedReason == nil else {
                throw ComputerUseRefusal("Selector read was truncated or degraded. Inspect fresh rows.", code: "incompleteObservation")
            }
            guard matches.count == 1 else {
                throw ComputerUseRefusal("Selector has zero or multiple observed matches. Inspect query results.", code: "ambiguousTarget")
            }
            return matches[0].token
        case .point, .focus: break
        }
        throw ComputerUseRefusal("Target is not in this window's current observation.", code: "staleTarget")
    }
    static func image(_ encoded: String, mime: String = "image/png") -> ScriptImage? {
        guard encoded.utf8.count <= 12 * 1024 * 1024, let data = Data(base64Encoded: encoded),
              (mime == "image/png" && data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])) ||
              (mime == "image/jpeg" && data.starts(with: [255, 216, 255])),
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = fields[kCGImagePropertyPixelWidth] as? Int, let height = fields[kCGImagePropertyPixelHeight] as? Int,
              (1...4096).contains(width), (1...4096).contains(height) else { return nil }
        return .init(data: encoded, width: width, height: height, mimeType: mime)
    }
}
