import AppKit
import ApplicationServices
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

/// Only the service's serial execution queue accesses AX objects and snapshots.
/// AppKit workspace/clipboard calls hop briefly to the main queue; AX IPC never does.
final class NativeComputerControl: @unchecked Sendable {
    struct ElementRecord {
        let element: AXUIElement
        let role: String
        let label: String
        let labelDigest: Data
        let identifier: String
        let frame: CGRect?
        let observedValue: String?
        let selection: CFRange?
    }
    struct Observation {
        let runID: UUID
        let target: ControlWindowTarget
        let axWindow: AXUIElement?
        let capturedAt: Date
        var elements: [String: ElementRecord]
        let geometry: ControlImageGeometry?
    }
    let windows = ControlWindowRegistry()
    let root: URL
    var observations: [UUID: Observation] = [:]
    private var order: [UUID] = []
    private var stores: [UUID: SceneArtifactStore] = [:]
    init(root: URL) { self.root = root }

    static func main<T: Sendable>(_ body: @escaping @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
    }
    static func frontPID() -> Int32? { main { NSWorkspace.shared.frontmostApplication?.processIdentifier } }
    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }
    static func text(_ element: AXUIElement, _ name: String) -> String { value(element, name) as? String ?? "" }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), let s = value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func fieldText(_ element: AXUIElement) -> String? {
        ControlTextEvidence.fullValue(value(element, kAXValueAttribute), characterCount: value(element, kAXNumberOfCharactersAttribute))
    }
    static func actions(_ element: AXUIElement) -> [String] {
        var result: CFArray?; AXUIElementCopyActionNames(element, &result)
        return result as? [String] ?? []
    }
    static func label(_ element: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].map { text(element, $0) }.first { !$0.isEmpty } ?? ""
    }
    static func secure(_ element: AXUIElement) -> Bool { text(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole }
    static func rect(_ frame: CGRect) -> ControlValue { .array([frame.minX, frame.minY, frame.width, frame.height].map { .number($0) }) }
    static func settable(_ element: AXUIElement, _ name: String) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &writable) == .success && writable.boolValue
    }
    private static func focusedElement(in window: AXUIElement?, target: ControlWindowTarget, records: [String: ElementRecord]) -> ControlValue {
        guard let window else { return .null }
        let app = AXUIElementCreateApplication(target.processID); AXUIElementSetMessagingTimeout(app, 0.5)
        guard let raw = value(app, kAXFocusedUIElementAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .null }
        let field = raw as! AXUIElement
        guard let owner = value(field, kAXWindowAttribute), CFEqual(owner, window) else { return .null }
        let isSecure = secure(field)
        var result: [String: ControlValue] = ["ref": records.first(where: { CFEqual($0.value.element, field) }).map { .string($0.key) } ?? .null,
            "role": .string(text(field, kAXRoleAttribute)), "label": .string(String(label(field).prefix(1000))), "secure": .bool(isSecure)]
        if let bounds = frame(field) { result["bounds"] = rect(bounds) }
        if !isSecure {
            result["selectedText"] = (value(field, kAXSelectedTextAttribute) as? String).map { .string(String($0.prefix(1000))) } ?? .null
            if let range = selection(field) { result["selection"] = .array([.integer(range.location), .integer(range.length)]) }
        }
        return .object(result)
    }
    static func targetValue(_ target: ControlWindowTarget) -> ControlValue {
        .object(["pid": .integer(target.processID), "windowRef": .string(target.reference.uuidString),
                 "windowID": target.windowID.map { .integer($0) } ?? .null, "captureMapping": .string(target.windowID == nil ? "unavailable" : "experimentalExactWindowID"),
                 "captureGeometryAligned": .bool(target.captureGeometryAligned), "captureBounds": target.captureTarget.map { rect($0.bounds) } ?? .null, "bundleID": .string(target.bundleID),
                 "application": .string(target.application), "title": .string(target.title), "bounds": rect(target.bounds),
                 "processLaunchedAt": .string(target.processLaunchedAt.ISO8601Format())])
    }
    func perform(_ request: ControlRequest, lease: ControlLease) throws -> ControlReply {
        try lease.check()
        switch request.command {
        case "doctor":
            return .init(outcome: .verified, code: "readiness", message: "Read-only readiness; this does not request permissions.", data: .object([
                "accessibility": .bool(AXIsProcessTrusted()), "screenRecording": .bool(CGPreflightScreenCaptureAccess()),
                "eventSynthesizing": .bool(CGPreflightPostEventAccess()), "foregroundAllowed": .bool(lease.policy.foregroundAllowed),
                "experimentalRouting": .bool(lease.policy.experimentalRouting),
                "experimentalWindowIdentity": .bool(lease.policy.experimentalWindowIdentity),
                "windowIdentityBridgeAvailable": .bool(ExperimentalWindowIdentity.available), "visualGroundingEnabled": .bool(lease.policy.visualGroundingEnabled),
                "commands": .array(["apps", "windows", "snapshot", "menus", "screenshot", "act", "click", "edit", "key", "type", "paste", "scroll", "menu", "status"].map { .string($0) })]))
        case "apps":
            let apps: [ControlValue] = Self.main {
                NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map {
                    .object(["pid": .integer($0.processIdentifier), "bundleID": .string($0.bundleIdentifier ?? ""),
                             "name": .string($0.localizedName ?? ""), "frontmost": .bool($0.isActive)])
                }
            }
            return .init(outcome: .verified, code: "apps", message: "Running applications.", data: .array(apps))
        case "windows":
            let discovery = try windows.discover(pid: request.arguments["pid"].int.flatMap(Int32.init(exactly:)), lease: lease)
            return .init(outcome: .verified, code: discovery.incomplete ? "windows_partial" : "windows",
                message: discovery.incomplete ? "Partial AX window inventory; some applications did not respond within the discovery budget." : "Native AX windows. windowRef is run-bound; captureMapping is independent.",
                data: .array(discovery.windows.map { Self.targetValue($0.target) }))
        case "snapshot", "screenshot", "menus": return try observe(request, lease: lease)
        default: return try mutate(request, lease: lease)
        }
    }
    func observe(_ request: ControlRequest, lease: ControlLease) throws -> ControlReply {
        let entry = try windows.resolve(request.arguments, lease: lease)
        let target = entry.target
        let id = UUID(), started = Date()
        var nodes: [ControlValue] = [], records: [String: ElementRecord] = [:], truncated = false
        var axWindow: AXUIElement?, axMessage: ControlValue = .null
        // A pixel-only observation still pins the exact native receiver for later
        // coordinate events; it need not traverse the entire accessibility tree.
        if request.command == "screenshot", AXIsProcessTrusted() {
            axWindow = entry.element
        }
        if request.command != "screenshot", AXIsProcessTrusted() {
            do {
                let window = entry.element; axWindow = window
                let limit = min(2000, max(1, request.arguments["maxNodes"].int ?? 500))
                let depthLimit = min(24, max(1, request.arguments["maxDepth"].int ?? 12))
                var start = window
                if request.command == "menus" {
                    let app = AXUIElementCreateApplication(target.processID); AXUIElementSetMessagingTimeout(app, 0.5)
                    guard let menu = Self.value(app, kAXMenuBarAttribute) else { throw ControlFailure("menu_unavailable", "No accessible menu bar.") }
                    start = menu as! AXUIElement
                }
                var pending: [(AXUIElement, Int, String?)] = [(start, 0, nil)]
                let deadline = ProcessInfo.processInfo.systemUptime + 5
                var retainedValueBudget = 262_144
                while !pending.isEmpty {
                    try lease.check()
                    guard nodes.count < limit, ProcessInfo.processInfo.systemUptime < deadline else { truncated = true; break }
                    let (element, depth, parent) = pending.removeFirst()
                    let ref = UUID().uuidString
                    let label = Self.label(element)
                    let fieldValue = Self.secure(element) ? nil : Self.fieldText(element)
                    let editable = !Self.secure(element) && (Self.settable(element, kAXValueAttribute) || Self.settable(element, kAXSelectedTextAttribute))
                    let retained = editable ? ControlTextEvidence.retain(fieldValue, budget: &retainedValueBudget) : nil
                    let record = ElementRecord(element: element, role: Self.text(element, kAXRoleAttribute), label: String(label.prefix(1000)),
                                               labelDigest: Data(SHA256.hash(data: Data(label.utf8))),
                                               identifier: Self.text(element, kAXIdentifierAttribute), frame: Self.frame(element),
                                               observedValue: retained,
                                               selection: Self.selection(element))
                    records[ref] = record
                    var row: [String: ControlValue] = ["ref": .string(ref), "role": .string(record.role), "label": .string(record.label),
                        "identifier": .string(record.identifier), "depth": .integer(depth), "parent": parent.map { .string($0) } ?? .null,
                        "actions": .array(Self.actions(element).map { .string($0) }), "enabled": (Self.value(element, kAXEnabledAttribute) as? Bool).map { .bool($0) } ?? .null,
                        "focused": (Self.value(element, kAXFocusedAttribute) as? Bool).map { .bool($0) } ?? .null, "secure": .bool(Self.secure(element))]
                    if let frame = record.frame { row["bounds"] = Self.rect(frame) }
                    if !Self.secure(element) {
                        row["value"] = fieldValue.map { .string(String($0.prefix(1000))) } ?? .null
                        row["characterCount"] = (Self.value(element, kAXNumberOfCharactersAttribute) as? NSNumber).map { .number($0.doubleValue) } ?? .null
                        row["valueTruncated"] = .bool((fieldValue?.count ?? 0) > 1000)
                        row["editValueComplete"] = .bool(retained != nil)
                        row["valueSettable"] = .bool(Self.settable(element, kAXValueAttribute))
                        if row["focused"]?.flag == true {
                            row["selectedText"] = .string(String(Self.text(element, kAXSelectedTextAttribute).prefix(1000)))
                        }
                        if let range = record.selection { row["selection"] = .array([.integer(range.location), .integer(range.length)]) }
                    }
                    nodes.append(.object(row))
                    var rawChildren: CFTypeRef?
                    let childrenError = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &rawChildren)
                    if record.role.isEmpty || childrenError == .cannotComplete || childrenError == .invalidUIElement || childrenError == .apiDisabled {
                        truncated = true; axMessage = .string("AX traversal is incomplete; an external attribute query did not complete.")
                    }
                    let children = rawChildren as? [AXUIElement] ?? []
                    if depth < depthLimit {
                        let available = max(0, limit - nodes.count - pending.count)
                        if children.count > available { truncated = true }
                        pending.append(contentsOf: children.prefix(available).map { ($0, depth + 1, ref) })
                    } else if !children.isEmpty { truncated = true }
                }
            } catch let error as ControlFailure { axMessage = .string(error.message) }
        } else if request.command != "screenshot" { axMessage = .string("Accessibility permission is unavailable.") }
        let focused = Self.focusedElement(in: axWindow, target: target, records: records)
        let axEnded = Date()
        var geometry: ControlImageGeometry?, imagePath: ControlValue = .null, screenshotAt: ControlValue = .null, imageError: ControlValue = .null
        if (request.arguments["image"] != .bool(false) && request.command != "menus") || request.command == "screenshot" {
            do {
                let store = stores[lease.runID] ?? SceneArtifactStore(root: root.appendingPathComponent(lease.runID.uuidString).appendingPathComponent("Scenes"))
                stores[lease.runID] = store
                if stores.count > 32, let old = stores.keys.first(where: { $0 != lease.runID }) { stores.removeValue(forKey: old) }
                let crop = request.arguments["crop"].values.compactMap(\.double)
                let captureTarget = try target.requireCaptureTarget()
                let capture = try Self.waitForImage(target: captureTarget, id: id, store: store, crop: crop)
                geometry = capture.1; imagePath = .string(capture.0.imagePath); screenshotAt = .string(capture.0.capturedAt.ISO8601Format())
            } catch { imageError = .string((error as? ControlFailure)?.message ?? "Screenshot unavailable; do not infer image content from the path or AX tree.") }
        }
        try lease.check()
        try ControlWindowRegistry.validate(target, element: entry.element)
        try lease.check()
        if nodes.isEmpty && geometry == nil {
            throw ControlFailure("observation_unavailable", "No usable AX tree or screenshot. AX: \(axMessage.text ?? "not acquired"). Image: \(imageError.text ?? "not requested").")
        }
        let observation = Observation(runID: lease.runID, target: target, axWindow: axWindow, capturedAt: Date(), elements: records, geometry: geometry)
        observations[id] = observation; order.append(id)
        while order.count > 16 { observations.removeValue(forKey: order.removeFirst()) }
        let point = CGEvent(source: nil)?.location
        let tree = nodes.map { node in
            String(repeating: "  ", count: node["depth"].int ?? 0) + "\(node["ref"].text ?? "") \(node["role"].text ?? "") \(node["label"].text ?? "")"
        }.joined(separator: "\n")
        var data: [String: ControlValue] = ["snapshotID": .string(id.uuidString), "target": Self.targetValue(target),
            "axStartedAt": .string(started.ISO8601Format()), "axEndedAt": .string(axEnded.ISO8601Format()), "imageCapturedAt": screenshotAt,
            "axError": axMessage, "imageError": imageError, "truncated": .bool(truncated), "elements": .array(nodes), "tree": .string(tree),
            "imagePath": imagePath, "focusedElement": focused,
            "pointer": point.map { .array([.number($0.x), .number($0.y)]) } ?? .null]
        if let geometry { data["geometry"] = try JSONDecoder().decode(ControlValue.self, from: JSONEncoder().encode(geometry)) }
        let directory = root.appendingPathComponent(lease.runID.uuidString).appendingPathComponent("Observations")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(id.uuidString + ".json")
        let treeFile = directory.appendingPathComponent(id.uuidString + ".txt")
        try Data(tree.utf8).write(to: treeFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: treeFile.path)
        data["treePath"] = .string(treeFile.path)
        try JSONEncoder().encode(ControlValue.object(data)).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        data["snapshotPath"] = .string(file.path)
        return .init(outcome: .verified, code: "observed", message: "Observation only. Screenshot and AX are separate acquisitions; action references require live validation.", mechanism: "observation", data: .object(data))
    }
    func current(_ arguments: ControlValue, lease: ControlLease) throws -> Observation {
        guard let id = arguments["snapshotID"].text.flatMap(UUID.init(uuidString:)), let observation = observations[id],
              observation.runID == lease.runID else { throw ControlFailure("stale_snapshot", "Use a snapshot from this run; saved files are not action authority.") }
        guard Date().timeIntervalSince(observation.capturedAt) < 30, let window = observation.axWindow else {
            throw ControlFailure("stale_snapshot", "Window identity, geometry or snapshot freshness changed; observe again.")
        }
        try ControlWindowRegistry.validate(observation.target, element: window)
        return observation
    }
    func element(_ ref: String, in observation: Observation) throws -> AXUIElement {
        guard let record = observation.elements[ref], let window = observation.axWindow else {
            throw ControlFailure("stale_ref", "Element reference is absent from this window snapshot.")
        }
        var pid: pid_t = 0
        AXUIElementGetPid(record.element, &pid)
        let owner = Self.value(record.element, kAXWindowAttribute)
        guard pid == observation.target.processID, Self.text(record.element, kAXRoleAttribute) == record.role,
              Data(SHA256.hash(data: Data(Self.label(record.element).utf8))) == record.labelDigest,
              Self.text(record.element, kAXIdentifierAttribute) == record.identifier,
              Self.frame(record.element) == record.frame,
              CFEqual(record.element, window) || owner.map({ CFEqual($0, window) }) == true else {
            throw ControlFailure("stale_ref", "Element identity or containing window changed; observe again.")
        }
        guard !Self.secure(record.element) else { throw ControlFailure("secure_field", "Secure fields are outside this controller's text interface.") }
        return record.element
    }
    private static func waitForImage(target: SceneTarget, id: UUID, store: SceneArtifactStore, crop: [Double]) throws -> (SceneSnapshot, ControlImageGeometry) {
        let box = ControlImageBox()
        Task {
            do {
                let full = try await NativeWindowCapture().capture(target)
                let sourceSize = CGSize(width: full.width, height: full.height)
                let region: CGRect
                if crop.isEmpty { region = CGRect(origin: .zero, size: sourceSize) }
                else {
                    guard crop.count == 4, crop.allSatisfy(\.isFinite) else { throw ControlFailure("invalid_crop", "Crop must contain x, y, width, height in source image pixels.") }
                    region = CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3]).integral
                    guard region.width > 0, region.height > 0, CGRect(origin: .zero, size: sourceSize).contains(region) else { throw ControlFailure("invalid_crop", "Crop is outside the source image.") }
                }
                var image = full
                if !crop.isEmpty {
                    guard let src = CGImageSourceCreateWithData(full.png as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
                          let cropped = cg.cropping(to: region) else { throw ControlFailure("crop_failed", "Could not crop screenshot.") }
                    let data = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ControlFailure("encoding_failed", "Could not encode screenshot.") }
                    CGImageDestinationAddImage(destination, cropped, nil)
                    guard CGImageDestinationFinalize(destination) else { throw ControlFailure("encoding_failed", "Could not finalize screenshot.") }
                    image = .init(png: data as Data, width: cropped.width, height: cropped.height, capturedAt: full.capturedAt)
                }
                let saved = try await store.save(id: id, invokedAt: Date(), target: target, image: image)
                await store.release(id)
                box.finish(.success((saved, .init(windowBounds: target.bounds, sourcePixelSize: sourceSize, cropPixels: region,
                                                deliveredPixelSize: CGSize(width: image.width, height: image.height)))))
            } catch { box.finish(.failure(error)) }
        }
        return try box.wait()
    }
}

private final class ControlImageBox: @unchecked Sendable {
    private let lock = NSLock(), ready = DispatchSemaphore(value: 0)
    private var result: Result<(SceneSnapshot, ControlImageGeometry), Error>?
    func finish(_ result: Result<(SceneSnapshot, ControlImageGeometry), Error>) { lock.lock(); self.result = result; lock.unlock(); ready.signal() }
    func wait() throws -> (SceneSnapshot, ControlImageGeometry) {
        guard ready.wait(timeout: .now() + 8) == .success else { throw ControlFailure("capture_timeout", "Screenshot capture timed out; AX observations may still be available.") }
        lock.lock(); defer { lock.unlock() }; return try result!.get()
    }
}
