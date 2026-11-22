import Foundation

/// OpenAI owns execution. These values describe observations, never local calls.
struct ModelWebSearch: Equatable, Sendable {
    enum Status: String, Sendable { case inProgress = "in_progress", searching, completed, failed, incomplete }
    let id: String
    let status: Status
    let action: JSONValue

    init(_ raw: JSONValue) throws {
        guard let id = raw["id"].string, !id.isEmpty,
              let status = raw["status"].string.flatMap(Status.init(rawValue:)) else { throw ModelError.malformedEvent }
        self.id = id; self.status = status; action = raw["action"]
    }

    var terminal: Bool { status != .inProgress && status != .searching }
    var timelineItem: JSONValue {
        var translated: [String: JSONValue] = [:]
        if case .object(let fields) = action { translated = fields }
        if let type = action["type"].string {
            translated["type"] = .string(type == "open_page" ? "openPage" : type == "find_in_page" ? "findInPage" : type)
        }
        return .object(["id": .string(id), "type": .string("webSearch"), "action": .object(translated),
            "status": .string(terminal ? (status == .completed ? "completed" : "failed") : "inProgress")])
    }
}
