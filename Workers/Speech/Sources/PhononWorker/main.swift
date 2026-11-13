import Foundation
import FluidAudio
import Darwin
import OSLog

// One Core ML model per process. Stdout carries only bounded JSON-line frames;
// process termination releases model-owned state and stops in-flight synthesis.
@main
@available(macOS 15.0, *)
struct PhononWorker {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2 || (args.count == 3 && args.last == "--check") else { exit(2) }
        let checking = args.count == 3
        do {
            let manager = PocketTtsSmallManager(model: .phonon31m, defaultVoice: args[1])
            try await manager.load(from: URL(fileURLWithPath: args[0], isDirectory: true))
            if checking {
                let session = try await manager.makeSession(seed: 42)
                await session.cancel()
                return
            }
            emit(["type": "ready"])
            while let line = readLine() {
                guard let data = line.data(using: .utf8), data.count <= 16_384,
                      let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = request["id"] as? String,
                      let text = request["text"] as? String,
                      text.utf8.count <= 12_000 else {
                    emit(["type": "error", "id": "", "reason": "input"])
                    continue
                }
                do {
                    let stream = try await manager.synthesizeStreaming(
                        text: text, seed: 42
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
            let failure = error as NSError
            Logger(subsystem: "app.oko", category: "PhononWorker")
                .error("Local model failed to load (\(failure.domain, privacy: .public) \(failure.code)).")
            if !checking { emit(["type": "error", "reason": "load"]) }
            exit(1)
        }
    }

    static func emit(_ fields: [String: String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: fields),
              let line = String(data: data, encoding: .utf8) else { return }
        fputs(line + "\n", stdout)
        fflush(stdout)
    }
}
