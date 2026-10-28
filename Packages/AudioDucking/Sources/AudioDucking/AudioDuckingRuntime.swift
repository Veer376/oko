import DuckingDSP
import Foundation

public struct AudioDuckingEvent: Encodable, Sendable {
    public let name: String
    public let uptime: TimeInterval
    public let phase: String
    public let message: String?
    public let generation: UInt64?
    public let callbacks: UInt64?
    public let frames: UInt64?
    public let gain: Float?
    public let inputPeak: Float?
    public let outputPeak: Float?
    public let fault: UInt32?
    public let outputDevice: UInt32?
    public let sampleRate: Double?
    public let physicalInputChannels: UInt32?
}

public struct AudioDuckingResult: Sendable {
    public let resourcesReleased: Bool
    public let failure: String?
    public var passed: Bool { resourcesReleased && failure == nil }
}

/// Sendability is limited to enqueueing commands. All mutable fields, HAL calls,
/// timers and observations are confined to queue; only DuckDSP touches the IOProc.
@available(macOS 14.2, *)
public final class AudioDuckingRuntime: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.macvoicecompanion.audio-ducking.control")
    private let emit: @Sendable (AudioDuckingEvent) throws -> Void
    private var ownership = DuckingOwnership()
    private var session: NativeDuckingSession?
    private var sessionGeneration: UInt64?
    private var watchdog: DispatchSourceTimer?
    private var lastCallbacks: UInt64 = 0
    private var lastCallbackTime: TimeInterval = 0
    private var failure: String?

    public init(emit: @escaping @Sendable (AudioDuckingEvent) throws -> Void) { self.emit = emit }
    public func acquire(_ token: DuckingOwnership.Token) {
        queue.async { self.perform(self.ownership.acquire(token)) }
    }
    public func release(_ token: DuckingOwnership.Token) {
        queue.async { self.perform(self.ownership.release(token)) }
    }
    public func setEnabled(_ value: Bool) {
        queue.async { self.perform(self.ownership.setEnabled(value)) }
    }
    public func finish(completion: @escaping @Sendable (AudioDuckingResult) -> Void) {
        queue.async {
            self.perform(self.ownership.reset())
            // Also retry residual handles after a native cleanup failure.
            let errors = self.session?.stop() ?? []
            let clean = self.session?.hasResources != true && errors.isEmpty
            self.event(clean ? "finished" : "cleanupFailed", message: errors.joined(separator: "; "))
            completion(.init(resourcesReleased: self.session?.hasResources != true, failure: self.failure))
        }
    }

    private func perform(_ effects: [DuckingOwnership.Effect]) {
        dispatchPrecondition(condition: .onQueue(queue))
        for effect in effects {
            switch effect {
            case .start(let id):
                guard session?.hasResources != true else {
                    event("failure", message: "Residual resources prevent replacement", generation: id)
                    perform(ownership.didFail(id)); continue
                }
                let native = NativeDuckingSession(queue: queue, onRouteChange: { [weak self] in
                    guard let self, self.sessionGeneration == id else { return }
                    // HAL may notify without a material route change (including startup).
                    // Rebuilding on every notification can cause an endless audio churn loop.
                    guard self.session?.routeIsCurrent() == false else { return }
                    self.event("routeChanged", generation: id)
                    self.perform(self.ownership.routeChanged())
                })
                session = native; sessionGeneration = id
                guard event("starting", generation: id) else { continue }
                do {
                    try native.start()
                    lastCallbacks = 0; lastCallbackTime = ProcessInfo.processInfo.systemUptime
                    guard event("nativeStarted", generation: id) else { continue }
                    startWatchdog(id)
                    perform(ownership.didStart(id))
                } catch {
                    event("failure", message: String(describing: error), generation: id)
                    perform(ownership.didFail(id))
                }
            case .attenuate(let id):
                guard sessionGeneration == id else { continue }
                session?.gain(Float(pow(10.0, -12.0 / 20.0)), seconds: 0.080)
                event("attenuating", generation: id)
            case .restore(let id, let revision):
                guard sessionGeneration == id else { continue }
                session?.gain(1, seconds: 0.200)
                event("restoring", generation: id)
                queue.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
                    guard let self else { return }
                    self.perform(self.ownership.didRestore(id, revision))
                }
            case .stop(let id):
                guard sessionGeneration == id else { continue }
                watchdog?.cancel(); watchdog = nil
                let errors = session?.stop() ?? []
                let clean = errors.isEmpty && session?.hasResources != true
                event(clean ? "nativeStopped" : "cleanupFailed", message: errors.isEmpty ? nil : errors.joined(separator: "; "), generation: id)
                if clean { session = nil; sessionGeneration = nil }
                perform(ownership.didStop(id, clean: clean))
            }
        }
    }

    private func startWatchdog(_ id: UInt64) {
        watchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self, self.sessionGeneration == id, let stats = self.session?.stats() else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if stats.callbacks != self.lastCallbacks {
                self.lastCallbacks = stats.callbacks; self.lastCallbackTime = now
            }
            self.event("audioHealth", generation: id)
            // Silence still produces IOProc callbacks. This detects a stalled callback,
            // never treats all-zero samples as an unavailable source.
            let limit = max(0.5, 4 * (self.session?.quantum ?? 0.01))
            if stats.fault != 0 || now - self.lastCallbackTime > limit {
                self.event("failure", message: stats.fault == 0 ? "IOProc stalled" : "Realtime layout/sample fault \(stats.fault)", generation: id)
                self.perform(self.ownership.didFail(id))
            }
        }
        watchdog = timer; timer.resume()
    }

    @discardableResult private func event(_ name: String, message: String? = nil, generation: UInt64? = nil) -> Bool {
        if name == "failure" || name == "cleanupFailed" { failure = message ?? name }
        let stats = session?.stats()
        do { try emit(.init(name: name, uptime: ProcessInfo.processInfo.systemUptime,
            phase: String(describing: ownership.phase), message: message, generation: generation,
            callbacks: stats?.callbacks, frames: stats?.frames, gain: stats?.gain,
            inputPeak: stats?.input_peak, outputPeak: stats?.output_peak, fault: stats?.fault,
            outputDevice: session?.output, sampleRate: session?.rate,
            physicalInputChannels: session?.physicalInputChannels))
            return true
        } catch {
            failure = "Evidence write failed: \(error)"
            // Do not crash while interception is live, and do not recursively log cleanup.
            watchdog?.cancel(); watchdog = nil
            _ = ownership.reset()
            _ = session?.stop()
            return false
        }
    }
}
