import Foundation

struct LocalSpeechConfiguration: Sendable, Equatable {
    let python: URL
    let script: URL
    let model: URL
    var arguments: [String] = []
    var requiredModelFiles = ["model.safetensors"]
    var environment: [String: String] = ProcessInfo.processInfo.environment
    var idleSeconds: Double = 60
    var loadTimeout: Double = 30
    var chunkTimeout: Double = 15
    var segmentationPolicy: SpeechSegmentationPolicy = .boundedClauses

    static func installation(_ provider: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Companion/Speech")
            .appendingPathComponent(provider)
    }
}

/// A provider is a frozen configuration; one injected runtime owns all local models.
@MainActor
class LocalSpeechProvider: SpeechStreamingProvider {
    let runtime: LocalSpeechRuntime
    let configuration: LocalSpeechConfiguration?
    var segmentationPolicy: SpeechSegmentationPolicy { configuration?.segmentationPolicy ?? .boundedClauses }
    // Worker load/chunk deadlines are authoritative; preparation is not synthesis.
    let firstAudioTimeout: Double? = nil
    var supportedTextTags: Set<String> { [] }

    init(configuration: LocalSpeechConfiguration?, runtime: LocalSpeechRuntime) {
        self.configuration = configuration
        self.runtime = runtime
    }

    func connect(onAudio: @escaping @MainActor (Data) async -> Void,
                 onFinished: @escaping @MainActor () -> Void,
                 onFailure: @escaping @MainActor (SpeechFailure) -> Void) async throws -> any SpeechTextSession {
        try await runtime.connect(configuration: configuration, onAudio: onAudio,
                                  onFinished: onFinished, onFailure: onFailure)
    }
}
