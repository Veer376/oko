import Foundation
import FluidAudio

// One Core ML model per process. Stdout carries only bounded JSON-line frames;
// process termination releases model-owned state and stops in-flight synthesis.
@main
@available(macOS 15.0, *)
struct CompanionPhononWorker {
    private static let voicesDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/fluidaudio/Models/pocket-tts/phonon/phonon-31m-en/voices")

    private static func availableVoice(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 160,
              !name.contains("/"), !name.contains("\\"), !name.contains(".."),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return false
        }
        return FileManager.default.fileExists(
            atPath: voicesDirectory.appendingPathComponent(name + ".safetensors").path)
    }

    static func main() async {
        do {
            let manager = PocketTtsSmallManager(model: .phonon31m)
            try await manager.initialize()
            emit(["type": "ready"])
            while let line = readLine() {
                guard let data = line.data(using: .utf8), data.count <= 16_384,
                      let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = request["id"] as? String,
                      let text = request["text"] as? String,
                      let voice = request["voice"] as? String,
                      text.utf8.count <= 12_000,
                      availableVoice(voice) else {
                    emit(["type": "error", "id": "", "reason": "input"])
                    continue
                }
                do {
                    let stream = try await manager.synthesizeStreaming(
                        text: text, voice: voice == "default" ? nil : voice, seed: 42
                    )
                    for try await frame in stream {
                        var pcm = Data(capacity: frame.samples.count * 2)
                        for sample in frame.samples {
                            let bounded = max(-1, min(1, sample.isFinite ? sample : 0))
                            var value = Int16(clamping: Int((bounded * 32_767).rounded())).littleEndian
                            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
                        }
                        emit(["type": "audio", "id": id, "pcm": pcm.base64EncodedString()])
                    }
                    emit(["type": "done", "id": id])
                } catch {
                    emit(["type": "error", "id": id, "reason": "inference"])
                }
            }
        } catch {
            emit(["type": "error", "reason": "load"])
        }
    }

    static func emit(_ fields: [String: String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: fields),
              let line = String(data: data, encoding: .utf8) else { return }
        fputs(line + "\n", stdout)
        fflush(stdout)
    }
}
