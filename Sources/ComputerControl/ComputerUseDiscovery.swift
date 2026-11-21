import Foundation

@MainActor
extension ComputerUseOperations {
    func discover(_ request: ScriptHostCall, admission: NativeDriverAdmission, generation: UUID) async throws -> ScriptValue {
        guard request.arguments.count == (request.method == .getApp ? 1 : 0) else { throw ComputerUseRefusal("Wrong discovery argument count.") }
        admission.authorizeDiscovery()
        let session = try await startDriver()
        try checkTurn(generation)
        func inventory(_ pid: Int32? = nil) async throws -> [ComputerUseInventory.Window] {
            let rows = try ComputerUseInventory.windows(await driver.call("list_windows",
                arguments: pid.map { ["pid": .integer(Int($0))] } ?? [:], session: session, admission: admission))
            try checkTurn(generation)
            return rows.filter { row in
                guard let target = environment.window(row.pid, row.id) else { return false }
                return (pid == nil || row.pid == pid) && external(target) && validate(target)
            }
        }
        if request.method == .listWindows {
            let rows = try await inventory()
            return .array(rows.compactMap { row in
                guard let target = environment.window(row.pid, row.id), external(target), validate(target) else { return nil }
                var fields: [String: ScriptValue] = ["pid": .number(Double(row.pid)), "windowId": .number(Double(row.id)),
                    "app": .string(target.application), "bundleID": .string(target.bundleID)]
                if let visible = row.onScreen { fields["isOnScreen"] = .bool(visible) }
                if access.hasAccess(to: target.bundleID) { fields["title"] = .string(target.title) }
                return .object(fields)
            })
        }
        let apps = try ComputerUseInventory.apps(await driver.call("list_apps", session: session, admission: admission))
            .filter { $0.bundleID != Bundle.main.bundleIdentifier }
        try checkTurn(generation)
        if request.method == .listApps { return .array(apps.map(\.value)) }
        let selector = request.arguments[0]
        let chosen: ComputerUseInventory.Window
        var expectedBundle: String?
        var expectedInstallation: ComputerUseNativeEnvironment.InstalledApp?
        if let fields = selector.fields {
            guard Set(fields.keys) == Set(["pid", "windowId"]),
                  let pidNumber = fields["pid"]?.number, let idNumber = fields["windowId"]?.number,
                  let pid = Int32(exactly: pidNumber), pid > 0, let id = UInt32(exactly: idNumber), id > 0,
                  let row = try await inventory(pid).first(where: { $0.id == id }) else {
                throw ComputerUseRefusal("Exact target is unavailable. Use listWindows.", code: "staleHandle")
            }
            chosen = row
        } else {
            guard let name = selector.string, !name.isEmpty, name.utf8.count <= 256 else { throw ComputerUseRefusal("getApp needs an app name, bundle ID, or {pid,windowId}.") }
            let matches = apps.filter { $0.bundleID == name || $0.name == name }
            guard matches.count == 1, let app = matches.first else {
                throw ComputerUseRefusal("App name is unavailable or ambiguous. Use an exact bundle ID or window selector.", code: "appChoiceRequired")
            }
            expectedBundle = app.bundleID
            if let pid = app.pid { chosen = try ComputerUseInventory.choose(await inventory(pid)) }
            else {
                guard let installed = environment.installed(app.bundleID), installed.bundleID == app.bundleID else {
                    throw ComputerUseRefusal("Installed application identity could not be verified.")
                }
                expectedInstallation = installed
                chosen = try await access.withAccess(bundleID: installed.bundleID, admission: admission,
                    targetIsCurrent: { self.generation == generation && self.environment.installed(installed.bundleID) == installed }) { [self] in
                    try checkTurn(generation)
                    // A launch is never replayed, including when it creates no window.
                    let freshApps = try ComputerUseInventory.apps(await driver.call("list_apps", session: session, admission: admission))
                    let running = freshApps.filter { $0.bundleID == installed.bundleID && $0.pid != nil }
                    let pid: Int32
                    if running.count == 1, let existing = running[0].pid { pid = existing }
                    else {
                        guard running.isEmpty, environment.installed(installed.bundleID) == installed else {
                            throw ComputerUseRefusal("Application identity changed before launch.")
                        }
                        admission.beginMutation()
                        let launched = try await driver.call("launch_app", arguments: ["bundle_id": .string(installed.bundleID)],
                                                             session: session, admission: admission)
                        guard launched["isError"] != .bool(true), launched.toolData["bundle_id"] == .string(installed.bundleID),
                              let launchedPID = launched.toolData["pid"].int.flatMap(Int32.init(exactly:)), launchedPID > 0 else {
                            throw ComputerUseRefusal("Launch did not return a verified process. Inspect inventory before another attempt.", code: "launchUnconfirmed")
                        }
                        pid = launchedPID
                    }
                    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                    while true {
                        try checkTurn(generation)
                        let rows = try await inventory(pid)
                        if !rows.isEmpty { return try ComputerUseInventory.choose(rows) }
                        guard ContinuousClock.now < deadline else { throw ComputerUseRefusal("App launched without an eligible window. Inspect inventory; do not relaunch automatically.", code: "noWindow") }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                }
            }
        }
        try checkTurn(generation)
        if let installed = expectedInstallation {
            guard environment.installed(installed.bundleID) == installed, environment.runningAppURL(chosen.pid) == installed.url else {
                throw ComputerUseRefusal("Launched process does not match the approved installation.", code: "launchIdentityMismatch")
            }
        }
        guard let target = environment.window(chosen.pid, chosen.id), external(target), validate(target),
              expectedBundle == nil || expectedBundle == target.bundleID else {
            throw ComputerUseRefusal("Native window identity changed during binding.", code: "staleHandle")
        }
        let binding = windows.bind(target)
        return .object(["handle": .string(binding.id)])
    }
}
