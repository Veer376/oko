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
    init(diagnostics: DiagnosticStore, onWarning: @escaping @MainActor (String) -> Void) {
        let logger = Logger(subsystem: "dev.macvoicecompanion.prototype", category: "AudioDucking")
        runtime = AudioDuckingRuntime { event in
            // Phase transitions only; never serialize PCM or high-frequency health events.
            guard event.name != "audioHealth" else { return }
            let failed = event.name == "failure" || event.name == "cleanupFailed"
            diagnostics.emit("audioDuckingNative_" + event.name, subsystem: .ducking,
                details: .init(outcome: failed ? .failed : nil,
                    generation: event.generation.flatMap(Int.init(exactly:)),
                    ducking: .init(nativePhase: String(event.phase.prefix(160)),
                        nativeFailure: failed ? event.message.map { String($0.prefix(512)) } : nil,
                        outputDevice: event.outputDevice, sampleRate: event.sampleRate, fault: event.fault,
                        defaultInput: AudioDeviceDiagnostic.defaultDevice(input: true),
                        defaultOutput: AudioDeviceDiagnostic.defaultDevice(input: false))))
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
    private let diagnostics: DiagnosticStore
    private var enabled: Bool
    private var leases: [UUID: Lease] = [:]
    private var runtime: (any AudioDuckingRunning)?
    private var retirement: Task<Bool, Never>?
    private var generation = 0
    private var awaitingNewLease = false

    init(enabled: Bool, makeRuntime: ((@escaping @MainActor (String) -> Void) -> any AudioDuckingRunning)? = nil,
         diagnostics: DiagnosticStore = .shared,
         onWarning: @escaping @MainActor (String?) -> Void) {
        self.enabled = enabled; self.onWarning = onWarning; self.diagnostics = diagnostics
        self.makeRuntime = makeRuntime ?? { warning in
            // Coordinator is constructed only when supported; no native API on older OS.
            guard #available(macOS 14.2, *) else { preconditionFailure("Unsupported audio ducking runtime") }
            return NativeAudioDuckingRuntime(diagnostics: diagnostics, onWarning: warning)
        }
        trace("initialized", cause: "alwaysOnPolicy")
    }

    func acquire(_ id: UUID, reason: Reason) {
        guard leases[id] == nil else { return }
        let lease = Lease(token: .init(reason == .recording ? .recording : .playback))
        awaitingNewLease = false
        leases[id] = lease
        trace("leaseAcquired", cause: reason == .recording ? "recording" : "playback")
        guard enabled, retirement == nil else { return }
        if let runtime { runtime.acquire(lease.token) } else { startIfNeeded() }
    }
    func release(_ id: UUID) {
        guard let lease = leases.removeValue(forKey: id) else { return }
        trace("leaseReleased")
        runtime?.release(lease.token)
    }
    func setEnabled(_ value: Bool) {
        trace("enableRequested", cause: value ? "enable" : "disable")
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
        guard enabled, !awaitingNewLease, !leases.isEmpty, runtime == nil, retirement == nil else { return }
        generation += 1
        trace("runtimeStarting")
        let identity = generation
        runtime = makeRuntime { [weak self] message in
            guard let self, self.generation == identity, self.runtime != nil else { return }
            self.awaitingNewLease = true
            self.trace("suspended", cause: "nativeFailure")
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
        trace("retiring")
        retirement = Task { [weak self] in
            let clean = await old.finish()
            guard let self else { return clean }
            self.retirement = nil
            self.trace("retired", cause: clean ? "resourcesReleased" : "cleanupFailed")
            if !clean {
                // Retain the actual native owner and do not load another over failed cleanup.
                self.runtime = old; self.enabled = false
                self.onWarning("Other-audio cleanup failed. Restart \(AppBrand.displayName) before retrying.")
            } else { self.startIfNeeded() }
            return clean
        }
    }
    private func trace(_ event: String, cause: String? = nil) {
        diagnostics.emit("audioDucking_" + event, subsystem: .ducking,
            details: .init(generation: generation, ducking: .init(
                enabled: enabled, activeLeases: leases.count, cause: cause,
                defaultInput: AudioDeviceDiagnostic.defaultDevice(input: true),
                defaultOutput: AudioDeviceDiagnostic.defaultDevice(input: false))))
    }

}
