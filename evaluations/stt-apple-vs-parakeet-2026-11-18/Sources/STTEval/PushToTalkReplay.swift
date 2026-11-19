import Darwin
import Foundation
import Synchronization

/// One simulated press-hold-release. Times are milliseconds from the key press.
public struct SessionRecord: Codable, Sendable {
    public var arm: String
    public var clip: String
    public var kind: String
    public var round: Int
    public var audioSeconds: Double
    /// Cold sessions only: helper launch to ready, or Apple's asset check.
    public var prepareMs: Double?
    /// Press until the engine accepts audio (connect, analyzer setup).
    public var setupMs: Double
    /// First provisional text shown while the key is still held; nil if none.
    public var firstPartialMs: Double?
    public var partials: Int
    /// Earliest text of any kind, including the final transcript.
    public var firstTextMs: Double
    /// Key release (end of the clip's audio) until the final transcript.
    public var releaseToFinalMs: Double
    public var text: String
    /// Inference process(es) plus this process, over the session.
    public var cpuMs: Double
    public var inferencePIDs: [Int32]
    public var inferenceFootprintMB: Double?
    public var inferencePeakMB: Double?
    public var inferenceResidentMB: Double?
    public var error: String?
}

public enum PushToTalkReplay {
    /// Audio becomes available in 200 ms chunks at real-time pace from the press.
    /// Chunks that arrive before the engine is ready queue and flush on connect,
    /// as `StreamingVoiceController` does. Release is the end of the clip.
    public static func run(_ clip: PCMClip, on engine: any StreamingTranscriber,
                           kind: String, round: Int) async -> SessionRecord {
        let clock = ContinuousClock()
        let own = getpid()
        let before = ProcessUsage.cpuMs(await engine.inferenceProcesses() + [own])
        let press = clock.now
        let release = press + .seconds(clip.duration)
        let texts = TextTimeline(release: release)
        var record = SessionRecord(arm: engine.arm, clip: clip.id, kind: kind, round: round,
                                   audioSeconds: clip.duration, setupMs: 0, partials: 0, firstTextMs: 0,
                                   releaseToFinalMs: 0, text: "", cpuMs: 0, inferencePIDs: [])
        do {
            if kind == "cold" {
                try await engine.prepare()
                record.prepareMs = milliseconds(press, clock.now)
            }
            try await engine.begin { _ in texts.record() }
            record.setupMs = milliseconds(press, clock.now)
            var sent = 0
            for chunk in clip.chunks() {
                sent += chunk.count
                try await clock.sleep(until: press + .seconds(Double(sent) / Double(PCMClip.sampleRate)),
                                      tolerance: .milliseconds(1))
                try await engine.send(chunk)
            }
            record.text = try await engine.finish()
        } catch {
            record.error = String(describing: error)
        }
        let done = clock.now
        let shown = texts.snapshot
        record.releaseToFinalMs = milliseconds(release, done)
        record.firstPartialMs = shown.firstPartial.map { milliseconds(press, $0) }
        record.partials = shown.partials
        record.firstTextMs = milliseconds(press, min(shown.firstPartial ?? done, done))
        let processes = await engine.inferenceProcesses()
        let after = ProcessUsage.cpuMs(processes + [own])
        record.cpuMs = after.reduce(0) { $0 + $1.value - (before[$1.key] ?? 0) }
        record.inferencePIDs = processes
        let usage = processes.compactMap(ProcessUsage.sample)
        if !usage.isEmpty {
            record.inferenceFootprintMB = usage.reduce(0) { $0 + $1.footprintMB }
            record.inferencePeakMB = usage.reduce(0) { $0 + $1.peakFootprintMB }
            record.inferenceResidentMB = usage.reduce(0) { $0 + $1.residentMB }
        }
        return record
    }

    static func milliseconds(_ start: ContinuousClock.Instant, _ end: ContinuousClock.Instant) -> Double {
        let parts = start.duration(to: end).components
        return (Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15).rounded(toPlaces: 1)
    }
}

/// Provisional text callbacks arrive on engine threads; only those before release count as partials.
final class TextTimeline: Sendable {
    struct Snapshot { var firstPartial: ContinuousClock.Instant?; var partials = 0 }
    private let release: ContinuousClock.Instant
    private let state = Mutex(Snapshot())

    init(release: ContinuousClock.Instant) { self.release = release }

    func record() {
        let now = ContinuousClock.now
        guard now < release else { return }
        state.withLock {
            if $0.firstPartial == nil { $0.firstPartial = now }
            $0.partials += 1
        }
    }

    var snapshot: Snapshot { state.withLock { $0 } }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
