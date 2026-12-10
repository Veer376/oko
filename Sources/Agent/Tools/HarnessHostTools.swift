import AppKit

/// The tools that act on the Mac itself: `open` and `clipboard`. They answer the model with what
/// happened, and the notch announces the outcome the way it announces an `oko` action's.
///
///     call ──► refusal? ──► "Skipped: …"
///          └─► the tool's checks ──► ask the person? ──► Allow once / Always ──► act ──► result + outcome
///                                                    └─► Not now ──────────────────────► "The user chose Not now …"
///
/// Every call gets a `function_call_output`, also when it is refused, declined or interrupted.
@MainActor
struct HarnessHostTools {
    var pasteboard: NSPasteboard = .general
    var opener: any Opening = WorkspaceOpener()
    var openRules: OpenRules = .standard
    var clipboardRules: ClipboardRules = .standard
    var diagnostics: DiagnosticStore? = .shared

    struct Output {
        let response: JSONValue
        /// Timeline row: `hostTool`.
        let item: JSONValue
        /// What the notch announces; nil when the card's receipt already said it or nothing happened.
        let outcome: HostActionOutcome?
        /// The person chose Not now. The rest of the batch is skipped so the model can replan.
        var declined = false
    }

    /// What the runtime passes for one call. `opens` counts opens since the person's latest words.
    struct Turn {
        var words: String
        var consent: HarnessHostConsent
        var diagnosticContext: DiagnosticContext?
        var opens = 0
    }

    func run(_ call: HarnessFunctionCall, turn: inout Turn, refusal: String?,
             onWait: () -> Void, onStart: (JSONValue) -> Void) async -> Output {
        if call.name == HarnessOpenTool.name {
            return await HarnessOpenTool.run(call, tools: self, turn: &turn, refusal: refusal, onWait: onWait, onStart: onStart)
        }
        return await HarnessClipboardTool.run(call, tools: self, turn: turn, refusal: refusal, onWait: onWait, onStart: onStart)
    }

    /// One timeline row per call, in the person's words.
    nonisolated static func item(_ call: HarnessFunctionCall, status: String, title: String, outcome: HostActionOutcome? = nil) -> JSONValue {
        let arguments = (try? JSONDecoder().decode(JSONValue.self, from: Data(call.arguments.utf8))) ?? .null
        var fields: [String: JSONValue] = ["type": .string("hostTool"), "id": .string(call.id), "tool": .string(call.name),
            "status": .string(status), "title": .string(title), "arguments": arguments]
        if let outcome { fields["outcome"] = outcome.json }
        return .object(fields)
    }

    /// The arguments as an object, or nil when they are not one.
    nonisolated static func fields(_ call: HarnessFunctionCall) -> [String: JSONValue]? {
        guard call.arguments.utf8.count <= 256 * 1024,
              case .object(let fields)? = try? JSONDecoder().decode(JSONValue.self, from: Data(call.arguments.utf8)) else { return nil }
        return fields
    }
}

/// Asks the person before a host tool reads the clipboard or opens a site they didn't name.
/// It builds on `ResourcePermissionStore`: a saved Always grant answers without a card.
@MainActor
struct HarnessHostConsent {
    let store: ResourcePermissionStore?
    let context: ResourcePermissionContext

    enum Answer: Equatable {
        case allowed, notNow, cancelled
        /// No yes or no: the card timed out, or none could be shown. Not a refusal by the person.
        case unanswered(String)
    }

    func ask(_ resource: ResourcePermissionResource, address: String? = nil, onWait: () -> Void) async -> Answer {
        guard let store else { return .unanswered("\(AppBrand.displayName) can't ask the user here.") }
        if store.allows(resource, context: context) { return .allowed }
        guard let request = try? ResourcePermissionRequest(resources: [resource], address: address, context: context) else {
            return .unanswered("This request can't be shown safely.")
        }
        onWait()
        switch await store.request(request).denial {
        case nil: return .allowed
        case .userDeclined: return .notNow
        case .cancelled, .staleRequest: return .cancelled
        case .timedOut: return .unanswered("The user didn't answer in time.")
        case .some(let other): return .unanswered(other.message)
        }
    }
}

extension HostActionOutcome {
    /// The outcome as a `hostTool` row carries it to the coordinator.
    var json: JSONValue {
        var fields: [String: JSONValue] = ["kind": .string(kind.rawValue), "state": .string(state.rawValue), "message": .string(message)]
        if let application {
            fields["application"] = .object(["name": .string(application.name), "bundleID": .string(application.bundleID),
                "processID": .integer(Int(application.processID)), "launchedAt": .string(application.launchedAt)])
        }
        return .object(fields)
    }

    init?(json: JSONValue) {
        guard let kind = json["kind"].string.flatMap(HostActionKind.init(rawValue:)),
              let state = json["state"].string.flatMap(State.init(rawValue:)), let message = json["message"].string else { return nil }
        let app = json["application"]
        var application: HostActionApplication?
        if let name = app["name"].string, let bundleID = app["bundleID"].string, case .integer(let pid) = app["processID"] {
            application = .init(name: name, bundleID: bundleID, processID: Int32(clamping: pid), launchedAt: app["launchedAt"].string ?? "")
        }
        self.init(kind: kind, state: state, message: message, application: application)
    }
}
