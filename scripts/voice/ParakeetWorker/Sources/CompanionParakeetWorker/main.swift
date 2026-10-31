import Foundation
import FluidAudio
import Darwin

// JSON-lines protocol; a single loaded Core ML manager serves successive
// transcription requests until the owning Companion process closes stdin.
@main
struct CompanionParakeetWorker {
    static func main() async {
        do {
            let version = AsrModelVersion.ultra
            let models = try await AsrModels.downloadAndLoad(version: version)
            let manager = AsrManager(config: ASRConfig(
                tdtConfig: TdtConfig(blankId: version.blankId),
                encoderHiddenSize: version.encoderHiddenSize
            ))
            try await manager.loadModels(models)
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
            emit(["error": "load"])
        }
    }

    static func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let line = String(data: data, encoding: .utf8) else { return }
        fputs(line + "\n", stdout)
        fflush(stdout)
    }
}
