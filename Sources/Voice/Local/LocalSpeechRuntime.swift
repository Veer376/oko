import Foundation

/// One app-owned runtime. A session leases its worker; a completed session
/// returns it warm, whereas interruption retires it. Connect itself stays lazy.
@MainActor
final class LocalSpeechRuntime {
    private let diagnostics: DiagnosticStore
    private var configuration: LocalSpeechConfiguration?
    private let idleWait: @MainActor (Double) async throws -> Void
    private var worker: LocalSpeechWorker?
    private var ready = false
    private enum Lease {
        case waiting(UUID), synthesizing(UUID)
        var id: UUID { switch self { case .waiting(let id), .synthesizing(let id): id } }
        var usesWorker: Bool { if case .synthesizing = self { true } else { false } }
    }
    private var lease: Lease?
    private var idleTask: Task<Void, Never>?
    private var retiring: Task<Void, Never>?
    private(set) var launches = 0
    var hasWorker: Bool { worker != nil }

    init(idleWait: @escaping @MainActor (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         diagnostics: DiagnosticStore = .shared) {
        self.diagnostics = diagnostics
        self.idleWait = idleWait
    }

    func connect(configuration next: LocalSpeechConfiguration?, onAudio: @escaping @MainActor (Data) async -> Void,
                 onFinished: @escaping @MainActor () -> Void,
                 onFailure: @escaping @MainActor (SpeechFailure) -> Void) async throws -> any SpeechTextSession {
        if lease != nil || configuration != next { shutdown() }
        configuration = next
        // Opening speech while Codex thinks must not pin an otherwise idle model.
        // Keep the existing idle deadline until actual text reaches synthesize().
        let id = UUID(); lease = .waiting(id)
        return LocalSpeechSession(owner: self, id: id, policy: next?.segmentationPolicy ?? .boundedClauses,
                                  onAudio: onAudio, onFinished: onFinished)
    }

    fileprivate func check(_ id: UUID) throws {
        guard lease?.id == id, !Task.isCancelled else { throw CancellationError() }
    }

    fileprivate func synthesize(_ phrase: SpeechPhrase, id: UUID, context: DiagnosticContext?,
                                onAudio: @MainActor (Data) async -> Void) async throws {
        try check(id)
        guard let configuration else { throw SpeechFailure.localNotConfigured }
        let sentencesOnly = configuration.segmentationPolicy == .sentences
        let text = sentencesOnly ? phrase.text.trimmingCharacters(in: .whitespacesAndNewlines) : BoundedSpeechPhrasePlanner.inferenceText(phrase)
        let limit = sentencesOnly ? SpeechTextSegmenter.maximumInputCharacters : BoundedSpeechPhrasePlanner.maximumScalars
        guard !text.isEmpty, text.unicodeScalars.count <= limit else {
            if sentencesOnly { throw SpeechFailure.localSentenceTooLong }
            throw SpeechFailure.localSynthesis
        }
        lease = .synthesizing(id); idleTask?.cancel(); idleTask = nil
        if let context { diagnostics.emit("localSpeechFirstRequestStarted", subsystem: .speech, context: context) }
        try await ensureReady(id); try check(id)
        guard ready, let child = worker else { throw SpeechFailure.localSynthesis }
        do {
            let requestID = UUID()
            let request = requestID.uuidString
            var requestContext = context
            requestContext?.connectionID = child.identity
            requestContext?.rpcID = requestID
            if let requestContext {
                diagnostics.emit("localSpeechFirstInferenceDispatchStarted", subsystem: .speech, context: requestContext)
            }
            try await child.send(try encode(["type": "synthesize", "id": request, "text": text, "boundary": phrase.boundary.rawValue])); try check(id)
            var received = false
            while true {
                let event = try await read(child, timeout: configuration.chunkTimeout); try check(id)
                guard worker === child, event.id == request else { throw SpeechFailure.localSynthesis }
                if event.type == "done" {
                    guard received else { throw SpeechFailure.invalidAudio }
                    return
                }
                guard event.type == "audio", let encoded = event.pcm,
                      let pcm = Data(base64Encoded: encoded), !pcm.isEmpty,
                      pcm.count <= 4800, pcm.count.isMultiple(of: 2) else { throw SpeechFailure.invalidAudio }
                if !received, let requestContext {
                    diagnostics.emit("localSpeechFirstPacketReceived", subsystem: .speech, context: requestContext,
                                                details: .init(byteCount: pcm.count))
                }
                received = true
                await onAudio(pcm); try check(id)
                try await child.send(try encode(["type": "ack", "id": request])); try check(id)
            }
        } catch {
            if lease?.id == id { retire() }
            throw error
        }
    }

    /// Load only for an accepted spoken request. No synthesis, audio device or text is sent.
    /// Once ready, the normal idle deadline bounds time spent waiting for Codex.
    fileprivate func prepare(_ id: UUID) async throws {
        try check(id)
        lease = .synthesizing(id); idleTask?.cancel(); idleTask = nil
        do {
            try await ensureReady(id); try check(id)
            lease = .waiting(id)
            armIdleDeadline()
        } catch {
            if lease?.id == id { retire() }
            throw error
        }
    }

    private func ensureReady(_ id: UUID) async throws {
        guard let configuration else { throw SpeechFailure.localNotConfigured }
        if let retiring { await retiring.value; try check(id) }
        if worker == nil {
            guard FileManager.default.isExecutableFile(atPath: configuration.python.path),
                  FileManager.default.fileExists(atPath: configuration.script.path),
                  configuration.requiredModelFiles.allSatisfy({ FileManager.default.fileExists(atPath: configuration.model.appendingPathComponent($0).path) }) else {
                throw SpeechFailure.localNotConfigured
            }
            let child = LocalSpeechWorker(configuration: configuration)
            worker = child; ready = false; launches += 1
            diagnostic("localSpeechWorkerStarted", child: child, running: true)
            do {
                try await child.launch(); try check(id)
                let event = try await read(child, timeout: configuration.loadTimeout)
                try check(id)
                guard event.type == "ready", event.sampleRate == 24000 else { throw SpeechFailure.localNotConfigured }
                ready = true
                diagnostic("localSpeechModelReady", child: child, running: true)
            } catch {
                if lease?.id == id { retire() }
                throw error
            }
        }
    }

    private struct Event: Decodable {
        let type: String
        var id: String?
        var pcm: String?
        var sampleRate: Int?
    }
    private func read(_ worker: LocalSpeechWorker, timeout: Double) async throws -> Event {
        let data = try await worker.read(timeout: timeout)
        guard let event = try? JSONDecoder().decode(Event.self, from: data) else { throw SpeechFailure.invalidAudio }
        if event.type == "unavailable" { throw SpeechFailure.localNotConfigured }
        if event.type == "failed" { throw SpeechFailure.localSynthesis }
        if event.type == "input_too_long" { throw SpeechFailure.localSentenceTooLong }
        return event
    }
    private func encode(_ fields: [String: String]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: fields); data.append(10); return data
    }

    fileprivate func release(_ id: UUID, completed: Bool) {
        guard lease?.id == id else { return }
        lease = nil
        if !completed { retire(); return }
        armIdleDeadline()
    }

    private func armIdleDeadline() {
        guard let child = worker, let configuration else { return }
        idleTask?.cancel()
        let wait = idleWait
        idleTask = Task { [weak self] in
            do { try await wait(configuration.idleSeconds) } catch { return }
            guard !Task.isCancelled, let self, self.lease?.usesWorker != true, self.worker === child else { return }
            self.retire()
        }
    }

    /// Reset/provider changes/Quit use immediate termination, including warm idle workers.
    func shutdown() {
        lease = nil
        retire()
    }
    func waitForShutdown() async { await retiring?.value }

    private func retire() {
        idleTask?.cancel(); idleTask = nil; ready = false
        guard let old = worker else { return }
        worker = nil
        old.requestStop() // Never wait for Python/Metal on MainActor.
        let previous = retiring
        retiring = Task { [weak self] in
            await previous?.value
            await old.reap()
            self?.diagnostic("localSpeechWorkerReaped", child: old, running: false)
        }
    }
    private func diagnostic(_ name: String, child: LocalSpeechWorker, running: Bool) {
        var context = diagnostics.context(); context.connectionID = child.identity
        diagnostics.emit(name, subsystem: .speech, context: context, details: .init(running: running))
    }
    deinit {
        idleTask?.cancel()
        if let child = worker { child.requestStop(); Task { await child.reap() } }
    }
}

@MainActor
private final class LocalSpeechSession: SpeechTextSession {
    private let owner: LocalSpeechRuntime
    private let policy: SpeechSegmentationPolicy
    private let id: UUID
    private let onAudio: @MainActor (Data) async -> Void
    private let onFinished: @MainActor () -> Void
    private var finished = false
    private var cancelled = false
    private var sending = false
    private var diagnosticContext: DiagnosticContext?
    private var didStartSynthesis = false

    init(owner: LocalSpeechRuntime, id: UUID, policy: SpeechSegmentationPolicy, onAudio: @escaping @MainActor (Data) async -> Void,
         onFinished: @escaping @MainActor () -> Void) {
        self.owner = owner; self.id = id; self.policy = policy; self.onAudio = onAudio; self.onFinished = onFinished
    }
    func prepare() async throws {
        guard !cancelled, !finished, !sending else { throw CancellationError() }
        sending = true; defer { sending = false }
        do { try await owner.prepare(id) }
        catch is CancellationError { throw CancellationError() }
        catch { throw error as? SpeechFailure ?? .localSynthesis }
    }
    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }
    func send(_ phrase: SpeechPhrase, flush: Bool) async throws {
        guard !cancelled, !finished, !sending else { throw CancellationError() }
        sending = true; defer { sending = false }
        do {
            let parts: [SpeechPhrase]
            if policy == .sentences {
                parts = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [phrase]
            } else { parts = BoundedSpeechPhrasePlanner.split(phrase.text, boundary: phrase.boundary) }
            for part in parts {
                guard !cancelled, !Task.isCancelled else { throw CancellationError() }
                let context = didStartSynthesis ? nil : diagnosticContext
                didStartSynthesis = true
                try await owner.synthesize(part, id: id, context: context, onAudio: onAudio)
                guard !cancelled, !Task.isCancelled else { throw CancellationError() }
            }
        } catch is CancellationError { throw CancellationError() }
        catch { throw error as? SpeechFailure ?? .localSynthesis }
    }
    func finish() async throws {
        guard !cancelled, !finished, !sending else { throw CancellationError() }
        try owner.check(id)
        finished = true; onFinished()
    }
    func cancel() {
        guard !cancelled else { return }
        cancelled = true; owner.release(id, completed: false)
    }
    func playbackFinished() {
        guard !cancelled else { return }
        cancelled = true; owner.release(id, completed: finished)
    }
}
