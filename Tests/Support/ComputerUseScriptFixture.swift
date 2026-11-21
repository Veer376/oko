import Foundation
import XCTest
@testable import Oko

/// Real helper, isolated registry, and a driver which can only write a call ledger.
@MainActor
struct ComputerUseScriptFixture {
    static let editor = SceneTarget(processID: 12345, processLaunchedAt: Date(timeIntervalSince1970: 1),
        bundleID: "com.fixture.editor", application: "Fixture", windowID: 6789, title: "Private fixture", bounds: .init(x: 0, y: 0, width: 32, height: 24))
    let root: URL
    let store: ResourcePermissionStore
    let context: ResourcePermissionContext
    let session: ComputerUseScriptSession

    init(_ test: XCTestCase, mode: String = "script", timeout: Duration = .seconds(5), trackShutdown: Bool = true,
         driverExitTimeout: Duration = .milliseconds(50),
         store supplied: ResourcePermissionStore? = nil, chat: UUID = UUID(), context suppliedContext: ResourcePermissionContext? = nil,
         select: @escaping @MainActor () -> SceneTarget = { Self.editor },
         validate: @escaping @MainActor (SceneTarget) -> Bool = { _ in true },
         environment: ComputerUseNativeEnvironment = .init(),
         record: @escaping @MainActor (ComputerUseCallDiagnostic) -> Void = { _ in }) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-script-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.root = root
        store = supplied ?? .init(storageURL: root.appendingPathComponent("Permissions/grants.json"), protectedPaths: [], protectedReadablePaths: [])
        context = suppliedContext ?? .init(conversationID: chat, runID: UUID(), threadID: "fixture", turnID: UUID().uuidString, connectionID: UUID())
        let server = TestPaths.fixture("native_driver_server.py")
        var driver = NativeDriverConfiguration(executable: URL(fileURLWithPath: "/usr/bin/python3"), environment: ["PATH": "/usr/bin:/bin"])
        driver.arguments = [server.path, root.path, mode] + driver.arguments
        driver.exitTimeout = driverExitTimeout
        let operations = ComputerUseOperations(driver: .init(configuration: driver), access: .init(store: store, context: context),
            select: { .success(select()) }, validate: validate, environment: environment, record: record)
        var host = try ScriptHostConfiguration.bundled(); host.cellTimeout = timeout
        session = .init(configuration: host, operations: operations)
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        if trackShutdown { test.addTeardownBlock { [session] in try? await session.shutdown() } }
    }
    var calls: [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
}
