import Darwin

/// One push-to-talk recognizer under test. Mirrors the shape of Oko's
/// `LiveTranscriptionProvider`/`LiveTranscriptionChannel` seam: open a session at
/// key press, stream capture-order PCM, and finish at key release.
public protocol StreamingTranscriber: Sendable {
    var arm: String { get }
    /// Launch or check what a press after idle must start: the helper process for
    /// Parakeet, the locale assets for Apple. Repeated calls are no-ops.
    func prepare() async throws
    /// Key press. `onText` receives every provisional transcript the engine shows.
    func begin(onText: @escaping @Sendable (String) -> Void) async throws
    /// 16 kHz mono 16-bit samples in capture order.
    func send(_ samples: ArraySlice<Int16>) async throws
    /// Key release: the final transcript for the whole recording.
    func finish() async throws -> String
    /// Processes doing this engine's inference, for CPU and memory sampling.
    func inferenceProcesses() async -> [pid_t]
    func close() async
}
