import Foundation

/// Immutable provider selection. The shared runtime alone owns the child process.
@MainActor
final class ChatterboxSpeechProvider: LocalSpeechProvider {
    override init(configuration: LocalSpeechConfiguration? = ChatterboxConfiguration.development(),
         runtime: LocalSpeechRuntime = LocalSpeechRuntime()) {
        super.init(configuration: configuration, runtime: runtime)
    }
}

enum ChatterboxConfiguration {
    static func development() -> LocalSpeechConfiguration? {
        let env = ProcessInfo.processInfo.environment
        guard let script = Bundle.main.url(forResource: "chatterbox_worker", withExtension: "py") else { return nil }
        return LocalSpeechConfiguration(
            python: URL(fileURLWithPath: env["COMPANION_TTS_PYTHON"] ?? "/Library/Frameworks/Python.framework/Versions/3.14/bin/python3"),
            script: script,
            model: URL(fileURLWithPath: env["COMPANION_CHATTERBOX_MODEL"] ?? NSHomeDirectory() + "/.cache/huggingface/hub/models--mlx-community--chatterbox-turbo-4bit/snapshots/c63817725071d7b5269c7b558772d6e8cbf59cec"))
    }
}
