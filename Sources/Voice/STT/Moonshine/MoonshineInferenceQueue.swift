import Foundation

/// Resolves an awaiter independently of a synchronous native call. In particular,
/// a timeout/cancellation must not join a task group that waits for native return.
private final class MoonshineCall<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var continuation: CheckedContinuation<Value, Error>?
    var pending: Bool { lock.withLock { result == nil } }
    func install(_ next: CheckedContinuation<Value, Error>) {
        let result = lock.withLock { () -> Result<Value, Error>? in
            if let result { return result }
            continuation = next; return nil
        }
        if let result { next.resume(with: result) }
    }
    func resolve(_ result: Result<Value, Error>) {
        let waiter = lock.withLock { () -> CheckedContinuation<Value, Error>? in
            guard self.result == nil else { return nil }
            self.result = result
            let waiter = continuation; continuation = nil; return waiter
        }
        waiter?.resume(with: result)
    }
}

/// The only unchecked boundary: SDK objects live exclusively on queue. lock
/// protects revocation tokens, not SDK calls; cancelling never waits for native.
final class MoonshineInferenceQueue: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Companion.moonshine.inference", qos: .userInitiated)
    private let lock = NSLock()
    private var active: UUID?
    private var generation = 0
    private var calls: [UUID: (session: UUID, cancel: @Sendable () -> Void)] = [:]
    private var engine: (any MoonshineRecognizing)? // queue only
    private var streamID: UUID? // queue only
    private let makeEngine: @Sendable () throws -> any MoonshineRecognizing
    private let diagnostic: @Sendable (String, Int) -> Void
    init(makeEngine: @escaping @Sendable () throws -> any MoonshineRecognizing,
         diagnostic: @escaping @Sendable (String, Int) -> Void = { _, _ in }) {
        self.makeEngine = makeEngine; self.diagnostic = diagnostic
    }
    func activate(_ id: UUID) { lock.withLock { active = id } }
    private func valid(_ id: UUID, _ epoch: Int) -> Bool { lock.withLock { active == id && generation == epoch } }

    func start(_ id: UUID, timeout: Double, onSnapshot: @escaping @Sendable (LiveTranscriptSnapshot) -> Void) async throws {
        let epoch = lock.withLock { generation }
        try await perform(id, timeout: timeout) { owner in
            owner.engine?.cancel(); owner.streamID = nil
            if owner.engine == nil {
                let start = DispatchTime.now().uptimeNanoseconds
                owner.diagnostic("moonshineModelLoading", 0)
                owner.engine = try owner.makeEngine()
                owner.diagnostic("moonshineModelReady", Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
            }
            // Loading cannot be interrupted; do not start a cancelled recording.
            guard owner.valid(id, epoch) else {
                if owner.lock.withLock({ owner.active == nil }) { owner.engine = nil }
                throw CancellationError()
            }
            try owner.engine!.start { [weak owner] snapshot in
                if owner?.valid(id, epoch) == true { onSnapshot(snapshot) }
            }
            owner.streamID = id
        }
    }
    func send(_ bytes: Data, id: UUID, timeout: Double) async throws {
        try await perform(id, timeout: timeout) { owner in
            guard owner.streamID == id, let engine = owner.engine else { throw CancellationError() }
            try engine.addPCM(bytes)
        }
    }
    func finish(_ id: UUID, timeout: Double) async throws -> LiveTranscriptionResult {
        try await perform(id, timeout: timeout) { owner in
            guard owner.streamID == id, let engine = owner.engine else { throw CancellationError() }
            defer { owner.streamID = nil }
            return try engine.finish()
        }
    }
    func release(_ id: UUID, unload: Bool = false) {
        let pending = lock.withLock {
            if active == id { active = nil }
            return calls.values.filter { $0.session == id }.map(\.cancel)
        }
        pending.forEach { $0() }
        queue.async { [self] in
            if streamID == id { engine?.cancel(); streamID = nil }
            // This disposal is queued before a replacement can start. Failures
            // must not allow a newly queued recording to inherit a broken model.
            if unload, engine != nil { engine = nil; diagnostic("moonshineModelReleased", 0) }
        }
    }
    func retire() {
        let pending = lock.withLock {
            active = nil; generation += 1
            return calls.values.map(\.cancel)
        }
        pending.forEach { $0() }
        queue.async { [self] in
            let hadModel = engine != nil
            engine?.cancel(); streamID = nil; engine = nil
            if hadModel { diagnostic("moonshineModelReleased", 0) }
        }
    }
    /// Used by file-only tests and shutdown observation, never synchronously on UI.
    func drained() async { await withCheckedContinuation { c in queue.async { c.resume() } } }

    private func perform<Value: Sendable>(_ id: UUID, timeout: Double,
        body: @escaping @Sendable (MoonshineInferenceQueue) throws -> Value) async throws -> Value {
        let epoch = lock.withLock { generation }
        let call = MoonshineCall<Value>()
        let callID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                call.install(continuation)
                lock.withLock { calls[callID] = (id, { call.resolve(.failure(CancellationError())) }) }
                queue.async { [self] in
                    defer { _ = lock.withLock { calls.removeValue(forKey: callID) } }
                    guard call.pending, valid(id, epoch) else { call.resolve(.failure(CancellationError())); return }
                    do {
                        let result = try body(self)
                        guard valid(id, epoch) else { throw CancellationError() }
                        call.resolve(.success(result))
                    } catch {
                        call.resolve(.failure(error is CancellationError ? CancellationError() :
                            (error as? TranscriptionError ?? .localInference)))
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                    call.resolve(.failure(TranscriptionError.localTimeout))
                }
            }
        } onCancel: {
            // Revoke before a suspended caller can return to MainActor. A late
            // native load must not start its cancelled stream in that gap.
            self.release(id)
            call.resolve(.failure(CancellationError()))
        }
    }
}
