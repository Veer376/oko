import Foundation

@MainActor
final class NanoSpeechProvider: LocalSpeechProvider {
    // Native Nano event tokens. Preserve existing tags; never generate them here.
    override var supportedTextTags: Set<String> {
        ["[advertisement]", "[angry]", "[chuckle]", "[clear throat]", "[cough]", "[crying]", "[dramatic]",
         "[fear]", "[gasp]", "[groan]", "[happy]", "[laugh]", "[narration]", "[sarcastic]", "[shush]",
         "[sigh]", "[sniff]", "[surprised]", "[whispering]"]
    }
    init(runtime: LocalSpeechRuntime) {
        super.init(configuration: NanoConfiguration.development(), runtime: runtime)
    }
}

enum NanoConfiguration {
    static func development() -> LocalSpeechConfiguration? {
        guard let script = Bundle.main.url(forResource: "nano_worker", withExtension: "py") else { return nil }
        let env = ProcessInfo.processInfo.environment
        let root = LocalSpeechConfiguration.installation("nano")
        return LocalSpeechConfiguration(
            python: URL(fileURLWithPath: env["COMPANION_NANO_PYTHON"] ?? root.appendingPathComponent("python/bin/python").path),
            script: script,
            model: URL(fileURLWithPath: env["COMPANION_NANO_MODEL"] ?? root.appendingPathComponent("model").path),
            requiredModelFiles: ["t3_nano_v1.safetensors", "s3gen_meanflow.safetensors", "ve.safetensors", "conds.pt", "vocab.json", "merges.txt"],
            loadTimeout: 60, chunkTimeout: 30)
    }
}
