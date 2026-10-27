import Foundation

enum KokoroVoice: String, CaseIterable, Identifiable {
    case heart = "af_heart", bella = "af_bella", adam = "am_adam"
    case emma = "bf_emma", george = "bm_george"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .heart: "Heart · American"
        case .bella: "Bella · American"
        case .adam: "Adam · American"
        case .emma: "Emma · British"
        case .george: "George · British"
        }
    }
}

@MainActor
final class KokoroSpeechProvider: LocalSpeechProvider {
    init(voice: KokoroVoice, runtime: LocalSpeechRuntime) {
        super.init(configuration: KokoroConfiguration.development(voice: voice), runtime: runtime)
    }
}

enum KokoroConfiguration {
    static func development(voice: KokoroVoice) -> LocalSpeechConfiguration? {
        guard let script = Bundle.main.url(forResource: "kokoro_worker", withExtension: "py") else { return nil }
        let env = ProcessInfo.processInfo.environment
        let root = LocalSpeechConfiguration.installation("kokoro")
        return LocalSpeechConfiguration(
            python: URL(fileURLWithPath: env["COMPANION_KOKORO_PYTHON"] ?? root.appendingPathComponent("python/bin/python").path),
            script: script,
            model: URL(fileURLWithPath: env["COMPANION_KOKORO_MODEL"] ?? root.appendingPathComponent("model").path),
            arguments: [voice.rawValue],
            requiredModelFiles: ["config.json", "kokoro-v1_0.safetensors", "voices/\(voice.rawValue).safetensors"],
            loadTimeout: 60, chunkTimeout: 30, segmentationPolicy: .sentences)
    }
}
