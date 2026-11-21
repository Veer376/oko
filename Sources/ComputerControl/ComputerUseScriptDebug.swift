#if DEBUG
import Darwin
import Foundation

/// Invoked only by the opt-in signed app test entry point. Results go to the
/// explicitly supplied new file, never to ordinary diagnostics or stdout.
@MainActor
enum ComputerUseScriptDebug {
    static func session(access: ComputerUseAppAccess, select: @escaping @MainActor () -> Result<SceneTarget, SceneCaptureFailure>) throws -> ComputerUseScriptSession {
        let driver = NativeDriverClient(configuration: try .bundled())
        let operations = ComputerUseOperations(driver: driver, access: access, select: select)
        return .init(configuration: try .bundled(), operations: operations)
    }

    static func run(codeFile: URL, resultFile: URL, session: ComputerUseScriptSession) async throws -> ScriptCellResult {
        let data = try Data(contentsOf: codeFile)
        guard data.count <= 512 * 1024, let code = String(data: data, encoding: .utf8) else {
            try? await session.shutdown()
            throw ComputerUseProcessFailure.unavailable
        }
        var result = await session.evaluate(code)
        do { try await session.shutdown() }
        catch { result.failure = .init(.cleanupUnconfirmed); result.stateLost = true }
        try write(result, to: resultFile)
        return result
    }

    static func write(_ result: ScriptCellResult, to file: URL) throws {
        let data = try JSONEncoder().encode(result)
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteFileExists) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
    }
}
#endif
