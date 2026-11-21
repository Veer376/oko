import AppKit
import CryptoKit

struct ComputerUseRefusal: Error {
    let code: String
    let hint: String
    init(_ hint: String, code: String = "invalidRequest") { self.code = code; self.hint = hint }
}

/// Native identity lookup is injected for wire fixtures, never supplied by JavaScript.
@MainActor
struct ComputerUseNativeEnvironment {
    struct InstalledApp: Equatable, Sendable {
        let bundleID: String
        let url: URL
        let fingerprint: String
    }
    var window: (Int32, UInt32) -> SceneTarget? = { pid, id in
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let launched = NativeProcessIdentity.startDate(app), let bundle = app.bundleIdentifier,
              let row = NativeWindowCapture.exactWindow(id), row[kCGWindowOwnerPID as String] as? Int32 == pid,
              row[kCGWindowLayer as String] as? Int == 0, let bounds = NativeWindowCapture.bounds(row) else { return nil }
        return .init(processID: pid, processLaunchedAt: launched, bundleID: bundle,
                     application: app.localizedName ?? bundle, windowID: id,
                     title: row[kCGWindowName as String] as? String ?? "", bounds: bounds)
    }
    var installed: (String) -> InstalledApp? = { id in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.resolvingSymlinksInPath(),
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == id,
              let executable = info["CFBundleExecutable"] as? String,
              !executable.contains("/"),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent("Contents/MacOS/").appendingPathComponent(executable).path) else { return nil }
        let identity = data + Data("\(attrs[.systemFileNumber] ?? ""):\(attrs[.modificationDate] ?? ""):\(attrs[.size] ?? "")".utf8)
        return .init(bundleID: id, url: url, fingerprint: SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined())
    }
    var runningAppURL: (Int32) -> URL? = {
        NSRunningApplication(processIdentifier: $0)?.bundleURL?.resolvingSymlinksInPath()
    }
}

/// One owner for exact handles and the observation shared by aliases of a window.
@MainActor
final class ComputerUseWindows {
    final class Binding {
        let id = UUID().uuidString
        let target: SceneTarget
        var observation: ComputerUseObservation?
        init(_ target: SceneTarget) { self.target = target }
    }
    private var bindings: [String: Binding] = [:]
    var last: Binding?

    func bind(_ target: SceneTarget) -> Binding {
        if let existing = bindings.values.first(where: {
            $0.target.processID == target.processID && $0.target.processLaunchedAt == target.processLaunchedAt &&
            $0.target.windowID == target.windowID && $0.target.bundleID == target.bundleID
        }) { return existing }
        let binding = Binding(target); bindings[binding.id] = binding
        return binding
    }
    func get(_ id: String?) throws -> Binding {
        guard let binding = id.flatMap({ bindings[$0] }) ?? (id == nil ? last : nil) else {
            throw ComputerUseRefusal("Take a look or bind the exact window before input.", code: "staleHandle")
        }
        return binding
    }
    func contains(_ binding: Binding) -> Bool { bindings[binding.id] === binding }
    func invalidate() { bindings.removeAll(); last = nil }
    func clearObservations() { bindings.values.forEach { $0.observation = nil }; last = nil }
}

/// Inventory wire shapes terminate here. Only verified native windows become handles.
enum ComputerUseInventory {
    struct App {
        let bundleID: String
        let name: String
        let pid: Int32?
        var value: ScriptValue {
            var fields: [String: ScriptValue] = ["bundleID": .string(bundleID), "name": .string(name), "isRunning": .bool(pid != nil)]
            if let pid { fields["pid"] = .number(Double(pid)) }
            return .object(fields)
        }
    }
    struct Window {
        let pid: Int32
        let id: UInt32
        let onScreen: Bool?
        let z: Int?
    }
    static func apps(_ result: NativeDriverValue) throws -> [App] {
        guard result["isError"] != .bool(true), case .array(let rows) = result.toolData["apps"] else {
            throw ComputerUseRefusal("Application inventory is unavailable.")
        }
        return rows.compactMap {
            guard let id = $0["bundle_id"].string, (try? ResourcePermissionResource.application(bundleID: id)) != nil,
                  let name = $0["name"].string else { return nil }
            let pid = $0["running"] == .bool(true) ? $0["pid"].int.flatMap(Int32.init(exactly:)).flatMap { $0 > 0 ? $0 : nil } : nil
            return .init(bundleID: id, name: name, pid: pid)
        }
    }
    static func windows(_ result: NativeDriverValue) throws -> [Window] {
        guard result["isError"] != .bool(true), case .array(let rows) = result.toolData["windows"] else {
            throw ComputerUseRefusal("Window inventory is unavailable.")
        }
        return rows.compactMap {
            guard let pid = $0["pid"].int.flatMap(Int32.init(exactly:)), pid > 0,
                  let id = $0["window_id"].int.flatMap(UInt32.init(exactly:)), id > 0,
                  $0["layer"] == .null || $0["layer"] == .integer(0) else { return nil }
            return .init(pid: pid, id: id, onScreen: $0["is_on_screen"].bool, z: $0["z_index"].int)
        }
    }
    static func choose(_ rows: [Window]) throws -> Window {
        if rows.count == 1 { return rows[0] }
        let visible = rows.filter { $0.onScreen == true }
        if rows.allSatisfy({ $0.onScreen != nil }), let top = visible.max(by: { ($0.z ?? Int.min) < ($1.z ?? Int.min) }),
           visible.count == 1 || (visible.allSatisfy({ $0.z != nil }) && visible.filter { $0.z == top.z }.count == 1) { return top }
        throw ComputerUseRefusal(rows.isEmpty ? "App has no eligible window. Inspect listWindows before another launch." :
            "Window choice is ambiguous. Use listWindows and getApp({pid, windowId}).", code: "windowChoiceRequired")
    }
}
