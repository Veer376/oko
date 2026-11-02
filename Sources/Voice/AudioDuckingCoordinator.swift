import AudioDucking
import Foundation
import os

@MainActor
protocol AudioDuckingRunning: AnyObject {
    func acquire(_ token: DuckingOwnership.Token)
    func release(_ token: DuckingOwnership.Token)
    func finish() async -> Bool
}

@available(macOS 14.2, *)
@MainActor
private final class NativeAudioDuckingRuntime: AudioDuckingRunning {
    private let runtime: AudioDuckingRuntime
    init(onWarning: @escaping @MainActor (String) -> Void) {
        let logger = Logger(subsystem: "dev.macvoicecompanion.prototype", category: "AudioDucking")
        runtime = AudioDuckingRuntime { event in
            // Phase transitions only; never serialize PCM or high-frequency health events.
            guard event.name != "audioHealth" else { return }
            if event.name == "failure" || event.name == "cleanupFailed" {
                // Error-level events survive default macOS log collection and identify
                // the HAL failure without recording intercepted audio.
                logger.error("\(event.name, privacy: .public) generation=\(event.generation ?? 0) \(event.message ?? "", privacy: .public)")
            } else {
                logger.info("\(event.name, privacy: .public) generation=\(event.generation ?? 0)")
            }
            if event.name == "failure" || event.name == "cleanupFailed" {
                let message = event.message ?? "Audio routing failed"
                Task { @MainActor in onWarning(message) }
            }
        }
    }
    func acquire(_ token: DuckingOwnership.Token) { runtime.acquire(token) }
    func release(_ token: DuckingOwnership.Token) { runtime.release(token) }
    func finish() async -> Bool {
        await withCheckedContinuation { continuation in
            runtime.finish { result in continuation.resume(returning: result.resourcesReleased) }
        }
    }
}

/// Owns recording/playback leases and awaits native retirement before replacement.
/// Capture/player owners release their own identity; stale releases cannot affect a new one.
@MainActor
final class AudioDuckingCoordinator {
    enum Reason { case recording, playback }
    private struct Lease {
        let token: DuckingOwnership.Token
    }
    private let makeRuntime: (@escaping @MainActor (String) -> Void) -> any AudioDuckingRunning
    private let onWarning: @MainActor (String?) -> Void
    private var enabled: Bool
    private var leases: [UUID: Lease] = [:]
    private var runtime: (any AudioDuckingRunning)?
    private var retirement: Task<Bool, Never>?
    private var generation = 0

    init(enabled: Bool, makeRuntime: ((@escaping @MainActor (String) -> Void) -> any AudioDuckingRunning)? = nil,
         onWarning: @escaping @MainActor (String?) -> Void) {
        self.enabled = enabled; self.onWarning = onWarning
        self.makeRuntime = makeRuntime ?? { warning in
            // Coordinator is constructed only when supported; no native API on older OS.
            guard #available(macOS 14.2, *) else { preconditionFailure("Unsupported audio ducking runtime") }
            return NativeAudioDuckingRuntime(onWarning: warning)
        }
    }

    func acquire(_ id: UUID, reason: Reason) {
        guard leases[id] == nil else { return }
        let lease = Lease(token: .init(reason == .recording ? .recording : .playback))
        leases[id] = lease
        guard enabled, retirement == nil else { return }
        if let runtime { runtime.acquire(lease.token) } else { startIfNeeded() }
    }
    func release(_ id: UUID) {
        guard let lease = leases.removeValue(forKey: id) else { return }
        runtime?.release(lease.token)
    }
    func setEnabled(_ value: Bool) {
        if !value { enabled = false; retire(clearLeases: false); return }
        guard enabled != value else { return }
        enabled = value
        onWarning(nil); startIfNeeded()
    }
    func reset() { retire(clearLeases: true) }
    func shutdown() async {
        enabled = false
        retire(clearLeases: true)
        if let retirement { _ = await retirement.value }
    }
    private func startIfNeeded() {
        guard enabled, !leases.isEmpty, runtime == nil, retirement == nil else { return }
        generation += 1
        let identity = generation
        runtime = makeRuntime { [weak self] message in
            guard let self, self.generation == identity, self.runtime != nil else { return }
            self.enabled = false
            self.onWarning("Couldn’t lower other audio. \(message)")
            self.retire(clearLeases: false)
        }
        for lease in leases.values { runtime?.acquire(lease.token) }
    }
    private func retire(clearLeases: Bool) {
        if clearLeases { leases.removeAll() }
        guard retirement == nil, let old = runtime else { return }
        generation += 1
        runtime = nil
        retirement = Task { [weak self] in
            let clean = await old.finish()
            guard let self else { return clean }
            self.retirement = nil
            if !clean {
                // Retain the actual native owner and do not load another over failed cleanup.
                self.runtime = old; self.enabled = false
                self.onWarning("Other-audio cleanup failed. Disable the feature to retry cleanup.")
            } else { self.startIfNeeded() }
            return clean
        }
    }
}
