import Foundation
import FluidAudio
import Darwin

// JSON-lines protocol; a single loaded Core ML manager serves successive
// transcription requests until the owning app process closes stdin.
@main
struct ParakeetWorker {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let path = args.first, args.count == 1 || (args.count == 2 && args.last == "--check") else { exit(2) }
        let checking = args.count == 2
        do {
            let version = AsrModelVersion.ultra
            let models = try AsrModels.loadLocal(from: URL(fileURLWithPath: path, isDirectory: true), version: version)
            let manager = AsrManager(config: ASRConfig(
                tdtConfig: TdtConfig(blankId: version.blankId),
                encoderHiddenSize: version.encoderHiddenSize
            ))
            try await manager.loadModels(models)
            if checking { return }
            emit(["ready": true])
            while let line = readLine() {
                guard let data = line.data(using: .utf8),
                      let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = request["id"] as? String, let path = request["path"] as? String else { continue }
                do {
                    var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
                    let result = try await manager.transcribe(
                        URL(fileURLWithPath: path), decoderState: &state
                    )
                    emit(["id": id, "text": result.text])
                } catch {
                    emit(["id": id, "error": "inference"])
                }
            }
        } catch {
            if !checking { emit(["error": "load"]) }
            exit(1)
        }
    }

    static func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let line = String(data: data, encoding: .utf8) else { return }
        fputs(line + "\n", stdout)
        fflush(stdout)
    }
}
