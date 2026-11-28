import AppKit

/// Serial native operations for one turn. Handles and consent each have a single owner.
@MainActor
final class ComputerUseOperations {
    let driver: NativeDriverClient
    let access: ComputerUseAppAccess
    let windows = ComputerUseWindows()
    let environment: ComputerUseNativeEnvironment
    let select: @MainActor () -> Result<SceneTarget, SceneCaptureFailure>
    let validate: @MainActor (SceneTarget) -> Bool
    private let record: @MainActor (ComputerUseCallDiagnostic) -> Void
    private var driverGeneration: NativeDriverSession?
    private(set) var generation = UUID()

    init(driver: NativeDriverClient, access: ComputerUseAppAccess, select: @escaping @MainActor () -> Result<SceneTarget, SceneCaptureFailure>,
         validate: @escaping @MainActor (SceneTarget) -> Bool = ComputerUseOperations.sameWindow,
         environment: ComputerUseNativeEnvironment = .init(),
         record: @escaping @MainActor (ComputerUseCallDiagnostic) -> Void = { diagnostic in
             DiagnosticStore.shared.emit("computerUseCall", subsystem: .control, details: .init(computerUseCall: diagnostic))
         }) {
        self.driver = driver; self.access = access; self.select = select; self.validate = validate
        self.environment = environment; self.record = record
    }
    func invalidate() { generation = UUID(); windows.invalidate() }
    func shutdown() async throws { invalidate(); try await driver.shutdown() }
    func startDriver() async throws -> NativeDriverSession {
        let session = try await driver.session()
        try Task.checkCancellation()
        if let previous = driverGeneration, previous != session { windows.invalidate() }
        driverGeneration = session
        return session
    }
    func checkTurn(_ expected: UUID) throws {
        try Task.checkCancellation()
        guard access.turnIsCurrent, generation == expected else { throw ResourcePermissionDenial.staleRequest }
    }
    func current(_ binding: ComputerUseWindows.Binding) -> Bool {
        windows.contains(binding) && external(binding.target) && validate(binding.target)
    }
    func external(_ target: SceneTarget) -> Bool {
        target.processID != ProcessInfo.processInfo.processIdentifier && target.bundleID != Bundle.main.bundleIdentifier
    }

    func perform(_ request: ScriptHostCall, admission: NativeDriverAdmission) async -> ComputerUseCallResult {
        let started = ContinuousClock.now, generation = generation
        var application: String?, action: ComputerUseActionResult?
        var value = ScriptValue.null
        do {
            try checkTurn(generation)
            if [.screenshot, .getAXState].contains(request.method), !request.arguments.isEmpty {
                throw ComputerUseRefusal("This look takes no arguments.")
            }
            if request.method == .query {
                guard request.arguments.count == 1 else { throw ComputerUseRefusal("query takes one selector.") }
                _ = try ComputerUseSelector(request.arguments[0])
            }
            if [.verify, .waitFor].contains(request.method) {
                _ = try ComputerUseVerification(request.arguments, wait: request.method == .waitFor)
            }
            if request.handle == nil && ![.listApps, .listWindows, .getApp, .screenshot, .click, .doubleClick, .typeText, .pressKey].contains(request.method) {
                throw ComputerUseRefusal("This method requires a handle from getApp.")
            }
            if [.listApps, .listWindows, .getApp].contains(request.method) {
                guard request.handle == nil else { throw ComputerUseRefusal("Discovery belongs to cua.") }
                value = try await discover(request, admission: admission, generation: generation)
                if let handle = value["handle"].string { application = try windows.get(handle).target.bundleID }
            } else {
                let binding: ComputerUseWindows.Binding
                if request.method == .screenshot && request.handle == nil {
                    windows.last = nil
                    switch select() {
                    case .success(let target): binding = windows.bind(target)
                    case .failure(let error): throw ComputerUseRefusal(error.message)
                    }
                } else { binding = try windows.get(request.handle) }
                application = binding.target.bundleID
                let previous = binding.observation
                if request.method.isInput { binding.observation = nil }
                if request.handle == nil, request.method.isInput, previous == nil {
                    throw ComputerUseRefusal("Take a fresh look before direct input.", code: "staleTarget")
                }
                if request.method.isInput { _ = try ComputerUseInput(request.method, request.arguments) }
                guard current(binding) else { throw ComputerUseRefusal("The original window is no longer available.", code: "staleHandle") }
                value = try await access.withAccess(to: binding.target, admission: admission,
                    targetIsCurrent: { self.generation == generation && self.current(binding) }) { [self] in
                    let session = try await startDriver()
                    try checkTurn(generation)
                    guard current(binding) else { throw ComputerUseRefusal("Driver or window changed. Bind and look again.", code: "staleHandle") }
                    if request.method.isInput {
                        let result = try await input(request, binding: binding, previous: previous, session: session, admission: admission)
                        action = result
                        return result.value
                    }
                    switch request.method {
                    case .screenshot, .getAXState, .query:
                        let selector: ComputerUseSelector?
                        if request.method == .query {
                            guard request.arguments.count == 1 else { throw ComputerUseRefusal("query takes one selector.") }
                            selector = try .init(request.arguments[0])
                        } else {
                            guard request.arguments.isEmpty else { throw ComputerUseRefusal("This look takes no arguments.") }; selector = nil
                        }
                        let observation = try await observe(binding, session: session, screenshot: request.method == .screenshot, selector: selector, admission: admission)
                        windows.last = binding
                        if let selector {
                            return .object(["matches": .array(observation.matches(selector).map(\.value)),
                                            "complete": .bool(false), "truncated": .bool(observation.truncated),
                                            "degradedReason": observation.degradedReason.map(ScriptValue.string) ?? .null])
                        }
                        return request.method == .screenshot ? observation.image!.value : observation.value
                    case .zoom:
                        return try await zoom(request.arguments, binding: binding, session: session, admission: admission)
                    case .verify, .waitFor:
                        binding.observation = nil
                        let verification = try ComputerUseVerification(request.arguments, wait: request.method == .waitFor)
                        let result = try await driver.call("verify_state", arguments: verification.arguments(target: binding.target),
                                                           session: session, admission: admission)
                        return try verification.result(result)
                    default: throw ComputerUseRefusal("Unsupported operation.")
                    }
                }
                try checkTurn(generation)
                guard admission.isAuthorized, current(binding) else { throw ComputerUseRefusal("Window or access changed during the operation.", code: "staleHandle") }
            }
        } catch {
            windows.clearObservations()
            let code: String, hint: String
            if let denial = error as? ResourcePermissionDenial { code = denial.rawValue; hint = denial.message }
            else if let refusal = error as? ComputerUseRefusal { code = refusal.code; hint = refusal.hint }
            else { code = "operationEnded"; hint = "Call ended. Take a fresh look before further input." }
            action = (admission.wasMutationSent || (!request.method.mayMutate && admission.wasSent)) ?
                .init(effect: .unknown, dispatch: .unknown, code: code, hint: admission.wasMutationSent ?
                    "The mutation may have run. Do not retry; observe its effect." : "The read ended without usable content. Take a fresh look.") :
                .init(effect: .refused, dispatch: .notDispatched, code: code, hint: hint)
            value = action!.value
        }
        let duration = started.duration(to: .now).components
        let diagnostic = ComputerUseCallDiagnostic(name: request.method, applicationBundleID: Self.safeBundleID(application),
            effect: action?.effect ?? .confirmed, durationMS: Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000))
        record(diagnostic)
        return .init(value: value, diagnostic: diagnostic, action: request.method.mayMutate ? action : nil)
    }

    private func observe(_ binding: ComputerUseWindows.Binding, session: NativeDriverSession, screenshot: Bool,
                         selector: ComputerUseSelector? = nil, admission: NativeDriverAdmission) async throws -> ComputerUseObservation {
        binding.observation = nil
        var args: [String: NativeDriverValue] = ["pid": .integer(Int(binding.target.processID)), "window_id": .integer(Int(binding.target.windowID)),
            "include_screenshot": .bool(screenshot), "tree_format": .string("both"), "max_dimension": .integer(1280), "max_elements": .integer(1000)]
        if let name = selector?.name { args["query"] = .string(name) }
        let result = try await driver.call("get_window_state", arguments: args, session: session, admission: admission)
        try Task.checkCancellation()
        guard admission.isAuthorized, access.turnIsCurrent, current(binding) else { throw ResourcePermissionDenial.revoked }
        let observation = try ComputerUseObservation(result, target: binding.target, session: session, screenshot: screenshot)
        var retained = observation
        retained.image = nil // Retain authority and dimensions, not another copy of the PNG per window.
        binding.observation = retained
        return observation
    }
    private func input(_ request: ScriptHostCall, binding: ComputerUseWindows.Binding, previous: ComputerUseObservation?,
                       session: NativeDriverSession, admission: NativeDriverAdmission) async throws -> ComputerUseActionResult {
        let input = try ComputerUseInput(request.method, request.arguments)
        defer { binding.observation = nil }
        var args = input.arguments
        let observation: ComputerUseObservation?
        if case .selector(let selector) = input.target {
            observation = try await observe(binding, session: session, screenshot: false, selector: selector, admission: admission)
        } else { observation = previous }
        if let observation, observation.session != session { throw ComputerUseRefusal("Observation belongs to an old driver session.", code: "staleTarget") }
        switch input.target {
        case .point(let x, let y):
            guard let observation, let capture = observation.capture, let width = observation.imageWidth, let height = observation.imageHeight,
                  x < Double(width), y < Double(height) else { throw ComputerUseRefusal("Take a full screenshot and use coordinates inside it.", code: "staleCapture") }
            args["target"] = .object(["kind": .string("window"), "pid": .integer(Int(binding.target.processID)), "window_id": .integer(Int(binding.target.windowID))])
            args["x"] = .number(x); args["y"] = .number(y); args["capture_id"] = .string(capture)
        case .focus:
            args["pid"] = .integer(Int(binding.target.processID)); args["window_id"] = .integer(Int(binding.target.windowID))
        default:
            guard let observation else { throw ComputerUseRefusal("Read this window before using a row or token.", code: "staleTarget") }
            args["element_token"] = .string(try observation.token(for: input.target))
            args["pid"] = .integer(Int(binding.target.processID)); args["window_id"] = .integer(Int(binding.target.windowID))
        }
        if ![.setValue, .selectText].contains(request.method) {
            args["delivery_mode"] = .string(ComputerUseInput.deliveryMode(for: input.tool))
        }
        try Task.checkCancellation()
        guard current(binding), access.turnIsCurrent else { throw ResourcePermissionDenial.staleRequest }
        admission.beginMutation()
        return ComputerUseReceipt.action(try await driver.call(input.tool, arguments: args, session: session, admission: admission), tool: input.tool)
    }
    private func zoom(_ args: [ScriptValue], binding: ComputerUseWindows.Binding, session: NativeDriverSession,
                      admission: NativeDriverAdmission) async throws -> ScriptValue {
        let previous = binding.observation
        // The crop is inspection-only; a full screenshot restores coordinate authority.
        binding.observation = nil
        guard args.count == 1, let rect = args[0].fields, Set(rect.keys) == Set(["x", "y", "width", "height"]),
              let x = rect["x"]?.number, let y = rect["y"]?.number, let w = rect["width"]?.number, let h = rect["height"]?.number,
              [x, y, w, h].allSatisfy(\.isFinite), x >= 0, y >= 0, w > 0, h > 0,
              let previous, previous.session == session, let width = previous.imageWidth, let height = previous.imageHeight,
              x + w <= Double(width), y + h <= Double(height) else {
            throw ComputerUseRefusal("zoom needs {x,y,width,height} inside a fresh full screenshot.")
        }
        let result = try await driver.call("zoom", arguments: ["pid": .integer(Int(binding.target.processID)), "window_id": .integer(Int(binding.target.windowID)),
            "x1": .number(x), "y1": .number(y), "x2": .number(x + w), "y2": .number(y + h)], session: session, admission: admission)
        guard result["isError"] != .bool(true),
              let encoded = result["content"].array.first(where: { $0["type"] == .string("image") && $0["mimeType"] == .string("image/jpeg") })?["data"].string,
              let crop = ComputerUseObservation.image(encoded, mime: "image/jpeg"),
              result.toolData["width"] == .integer(crop.width), result.toolData["height"] == .integer(crop.height) else {
            throw ComputerUseRefusal("Driver did not return a verified JPEG crop.")
        }
        return crop.value
    }
    func recordSleep(durationMS: Int, effect: ComputerUseEffect = .confirmed) {
        record(.init(name: .sleep, applicationBundleID: nil, effect: effect, durationMS: max(0, min(durationMS, 120_000))))
    }
    func recordNotDispatched(_ request: ScriptHostCall) {
        record(.init(name: request.method, applicationBundleID: nil, effect: .refused, durationMS: 0))
    }
    static func sameWindow(_ target: SceneTarget) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.processID), !app.isTerminated,
              NativeProcessIdentity.startDate(app) == target.processLaunchedAt, app.bundleIdentifier == target.bundleID,
              let row = NativeWindowCapture.exactWindow(target.windowID) else { return false }
        return row[kCGWindowOwnerPID as String] as? Int32 == target.processID
    }
    static func image(_ encoded: String) -> ScriptImage? { ComputerUseObservation.image(encoded) }
    private static func safeBundleID(_ value: String?) -> String? {
        guard let value, (try? ResourcePermissionResource.application(bundleID: value)) != nil else { return nil }; return value
    }
}
