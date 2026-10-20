import Foundation

/// App-owned model lease and retirement timer. The queue alone owns SDK objects.
@MainActor
final class MoonshineRuntime {
    private let inference: MoonshineInferenceQueue
    private let configuration: MoonshineConfiguration
    private let idleWait: @Sendable (Double) async throws -> Void
    private var lease: UUID?
    private var idle: Task<Void, Never>?
    private var retireAfterSession = false
    private var pressure: DispatchSourceMemoryPressure?

    init(configuration: MoonshineConfiguration = .development(),
         makeEngine: (@Sendable () throws -> any MoonshineRecognizing)? = nil,
         idleWait: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.configuration = configuration; self.idleWait = idleWait
        let identity = UUID()
        inference = MoonshineInferenceQueue(makeEngine: makeEngine ?? { try NativeMoonshineRecognizer(configuration: configuration) },
            diagnostic: { event, milliseconds in
                Task { @MainActor in
                    var context = DiagnosticStore.shared.context(); context.connectionID = identity
                    DiagnosticStore.shared.emit(event, subsystem: .transcription, context: context,
                        details: .init(durationMS: milliseconds))
                }
            })
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in Task { @MainActor in self?.memoryPressure() } }
        source.resume(); pressure = source
    }
    func connect(id: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) async throws -> any LiveTranscriptionChannel {
        if let lease { cancel(id: lease) }
        idle?.cancel(); idle = nil; lease = id
        inference.activate(id)
        do {
            try await inference.start(id, timeout: configuration.loadTimeout) { snapshot in onEvent(.snapshot(snapshot)) }
            try check(id)
            return MoonshineChannel(owner: self, id: id)
        } catch {
            if lease == id {
                lease = nil; inference.release(id, unload: true)
            }
            throw error
        }
    }
    fileprivate func send(_ bytes: Data, id: UUID) async throws {
        try check(id)
        do {
            try await inference.send(bytes, id: id, timeout: configuration.operationTimeout)
            try check(id)
        } catch { fail(id); throw error }
    }
    fileprivate func finish(id: UUID) async throws -> LiveTranscriptionResult {
        try check(id)
        do {
            let result = try await inference.finish(id, timeout: configuration.operationTimeout)
            try check(id)
            lease = nil; inference.release(id); armIdle()
            return result
        } catch { fail(id); throw error }
    }
    fileprivate func cancel(id: UUID) {
        guard lease == id else { return }
        lease = nil; inference.release(id); armIdle()
    }
    private func fail(_ id: UUID) {
        guard lease == id else { return }
        lease = nil; inference.release(id, unload: true)
    }
    private func check(_ id: UUID) throws {
        guard lease == id, !Task.isCancelled else { throw CancellationError() }
    }
    private func armIdle() {
        idle?.cancel()
        if retireAfterSession { shutdown(); return }
        let wait = idleWait, seconds = configuration.idleSeconds
        idle = Task { [weak self] in
            do { try await wait(seconds) } catch { return }
            guard !Task.isCancelled, let self, self.lease == nil else { return }
            self.shutdown()
        }
    }
    func memoryPressure() {
        if lease == nil { shutdown() } else { retireAfterSession = true }
    }
    /// Revokes immediately. Destruction waits behind the current native call.
    func shutdown() {
        lease = nil; idle?.cancel(); idle = nil; retireAfterSession = false
        inference.retire()
    }
    func waitForCleanup() async { await inference.drained() }
    deinit { idle?.cancel(); pressure?.cancel(); inference.retire() }
}

private struct MoonshineChannel: LiveTranscriptionChannel {
    let owner: MoonshineRuntime
    let id: UUID
    func sendPCM(_ bytes: Data) async throws { try await owner.send(bytes, id: id) }
    func finish() async throws -> LiveTranscriptionResult { try await owner.finish(id: id) }
    func cancel() async { await owner.cancel(id: id) }
}

struct MoonshineProvider: LiveTranscriptionProvider {
    let runtime: MoonshineRuntime
    var configuration = MoonshineConfiguration.development()
    var presentation: LiveTranscriptionPresentation { .moonshine }
    var configurationIssue: TranscriptionError? { configuration.installed ? nil : .localModelMissing }
    func connect(sessionID: UUID, onEvent: @escaping @Sendable (LiveTranscriptEvent) -> Void) async throws -> any LiveTranscriptionChannel {
        try await runtime.connect(id: sessionID, onEvent: onEvent)
    }
}
