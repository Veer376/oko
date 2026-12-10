// File: StagePacer.swift
// Beat-indexed state machine pairing `say()` narration beats with screen-pinned marks
// (`ring`, `frame`, `arrow`, `point`, `clear`). Staggers mark release across each beat's audio
// window, applies Beat-TTL dimming (1.0 -> 0.84 -> 0.34 -> 0.0), falls back to a silent
// reading-pace clock when TTS is off or fails, and respects Reduced Motion & stale-scroll fade.

import Foundation

/// Stroke style for `line(from, to, style?, label?)` stage marks.
enum StageLineStyle: String, Equatable, Sendable {
    case solid
    case dotted
}

/// Visual style for standalone `text(x, y, text, style?)` stage marks.
enum StageTextStyle: String, Equatable, Sendable {
    case pill
    case plain
}

/// A normalized 2D screen mark parsed from an ```oko block.
/// Coordinates are normalized to `0...1000` relative to the attached display snapshot.
enum StageMark: Equatable, Sendable {
    case cursor(x: Double, y: Double, label: String?)
    case point(x: Double, y: Double, label: String?)
    case ring(x: Double, y: Double, w: Double, h: Double, label: String?)
    case frame(x: Double, y: Double, w: Double, h: Double, label: String?)
    case arrow(fromX: Double, fromY: Double, toX: Double, toY: Double, label: String?)
    case highlight(x: Double, y: Double, w: Double, h: Double, label: String?)
    case line(fromX: Double, fromY: Double, toX: Double, toY: Double, style: StageLineStyle, label: String?)
    case text(x: Double, y: Double, text: String, style: StageTextStyle)
    case waitFor(StageWaitSpec)
    case clear

    init?(action: OkoAction) {
        switch action.name {
        case "clear":
            self = .clear
        case "point_cursor":
            guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                  let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue else { return nil }
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: 2)?.stringValue)
            self = .cursor(x: Self.clampCoord(x), y: Self.clampCoord(y), label: label)
        case "dot":
            guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                  let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue else { return nil }
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: 2)?.stringValue)
            self = .point(x: Self.clampCoord(x), y: Self.clampCoord(y), label: label)
        case "ring":
            guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                  let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue,
                  let w = action.argument(named: "w", positionalIndex: 2)?.doubleValue ?? action.argument(named: "width")?.doubleValue,
                  let h = action.argument(named: "h", positionalIndex: 3)?.doubleValue ?? action.argument(named: "height")?.doubleValue else { return nil }
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: 4)?.stringValue)
            self = .ring(x: Self.clampCoord(x), y: Self.clampCoord(y), w: Self.clampSize(w), h: Self.clampSize(h), label: label)
        case "frame":
            guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                  let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue,
                  let w = action.argument(named: "w", positionalIndex: 2)?.doubleValue ?? action.argument(named: "width")?.doubleValue,
                  let h = action.argument(named: "h", positionalIndex: 3)?.doubleValue ?? action.argument(named: "height")?.doubleValue else { return nil }
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: 4)?.stringValue)
            self = .frame(x: Self.clampCoord(x), y: Self.clampCoord(y), w: Self.clampSize(w), h: Self.clampSize(h), label: label)
        case "arrow":
            let from = action.argument(named: "from", positionalIndex: 0)?.numberArrayValue
            let to = action.argument(named: "to", positionalIndex: 1)?.numberArrayValue
            guard let from, let to, from.count >= 2, to.count >= 2 else { return nil }
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: 2)?.stringValue)
            self = .arrow(
                fromX: Self.clampCoord(from[0]), fromY: Self.clampCoord(from[1]),
                toX: Self.clampCoord(to[0]), toY: Self.clampCoord(to[1]),
                label: label
            )
        case "highlight":
            guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                  let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue,
                  let w = action.argument(named: "w", positionalIndex: 2)?.doubleValue ?? action.argument(named: "width")?.doubleValue,
                  let h = action.argument(named: "h", positionalIndex: 3)?.doubleValue ?? action.argument(named: "height")?.doubleValue else { return nil }
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: 4)?.stringValue)
            self = .highlight(x: Self.clampCoord(x), y: Self.clampCoord(y), w: Self.clampSize(w), h: Self.clampSize(h), label: label)
        case "line":
            let from = action.argument(named: "from", positionalIndex: 0)?.numberArrayValue
            let to = action.argument(named: "to", positionalIndex: 1)?.numberArrayValue
            guard let from, let to, from.count >= 2, to.count >= 2 else { return nil }
            let rawStyle = action.argument(named: "style", positionalIndex: 2)?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let parsedStyle = rawStyle.flatMap(StageLineStyle.init(rawValue:))
            let style = parsedStyle ?? .solid
            let labelPos = parsedStyle == nil ? 2 : 3
            let label = Self.cleanLabel(action.argument(named: "label", positionalIndex: labelPos)?.stringValue)
            self = .line(
                fromX: Self.clampCoord(from[0]), fromY: Self.clampCoord(from[1]),
                toX: Self.clampCoord(to[0]), toY: Self.clampCoord(to[1]),
                style: style,
                label: label
            )
        case "text":
            guard let x = action.argument(named: "x", positionalIndex: 0)?.doubleValue,
                  let y = action.argument(named: "y", positionalIndex: 1)?.doubleValue else { return nil }
            let rawText = action.argument(named: "text", positionalIndex: 2)?.stringValue
                ?? action.argument(named: "content")?.stringValue
            guard let content = Self.cleanLabel(rawText) else { return nil }
            let rawStyle = action.argument(named: "style", positionalIndex: 3)?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let style = rawStyle.flatMap(StageTextStyle.init(rawValue:)) ?? .pill
            self = .text(x: Self.clampCoord(x), y: Self.clampCoord(y), text: content, style: style)
        case "wait_for":
            guard let rawEvent = action.argument(named: "event", positionalIndex: 0)?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let event = StageWaitEventKind(rawValue: rawEvent) else { return nil }
            let region: CGRect?
            if let arr = action.argument(named: "region")?.numberArrayValue, arr.count >= 4 {
                region = CGRect(
                    x: Self.clampCoord(arr[0]),
                    y: Self.clampCoord(arr[1]),
                    width: Self.clampSize(arr[2]),
                    height: Self.clampSize(arr[3])
                )
            } else {
                region = nil
            }
            if event == .click && region == nil { return nil }
            let id = Self.cleanLabel(action.argument(named: "id")?.stringValue) ?? "step"
            let app = Self.cleanLabel(action.argument(named: "app")?.stringValue)
            let keys = Self.cleanLabel(action.argument(named: "keys")?.stringValue)
            if event == .key && keys == nil { return nil }
            let rawTimeout = action.argument(named: "timeout")?.doubleValue ?? 30.0
            let timeout = min(60.0, max(5.0, rawTimeout.isFinite ? rawTimeout : 30.0))
            let label = Self.cleanLabel(action.argument(named: "label")?.stringValue)
            self = .waitFor(StageWaitSpec(
                event: event,
                id: id,
                region: region,
                app: app,
                keys: keys,
                timeout: timeout,
                label: label
            ))
        default:
            return nil
        }
    }

    private static func clampCoord(_ value: Double) -> Double {
        min(1000, max(0, value.isFinite ? value : 500))
    }

    private static func clampSize(_ value: Double) -> Double {
        min(1000, max(12, value.isFinite ? value : 120))
    }

    private static func cleanLabel(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// One mark released to the native overlay with its beat index and computed draw-in duration.
struct ReleasedStageMark: Equatable, Sendable {
    let id: Int
    let beat: Int
    let mark: StageMark
    let drawDuration: Double
}

/// Injectable timer handle so `StagePacer` can run deterministically in offline unit tests.
@MainActor
protocol StageTimerToken: AnyObject {
    func cancel()
}

@MainActor
protocol StageClock: AnyObject {
    @discardableResult
    func schedule(after seconds: Double, action: @escaping @MainActor () -> Void) -> any StageTimerToken
}

@MainActor
final class LiveStageClock: StageClock {
    private final class TaskToken: StageTimerToken {
        private var task: Task<Void, Never>?
        init(_ task: Task<Void, Never>) { self.task = task }
        func cancel() { task?.cancel(); task = nil }
    }

    @discardableResult
    func schedule(after seconds: Double, action: @escaping @MainActor () -> Void) -> any StageTimerToken {
        let clamped = max(0, seconds)
        let task = Task { @MainActor in
            if clamped > 0 {
                do { try await Task.sleep(for: .milliseconds(Int((clamped * 1000).rounded()))) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            action()
        }
        return TaskToken(task)
    }
}

/// Coordinates beat-indexed `say()` narration with screen-pinned marks (`ring`, `frame`,
/// `arrow`, `point`, `clear`).
///
/// Flow:
/// ```
/// say("...") ──► opens beat k ──► SpeechCoordinator.enqueueBeat(k, text)
/// ring(...)  ──► pendingMarks[k]
///                    ▲
/// StreamingPCMPlayer.onBeatStarted(k, estDuration)
///                    │
///                    ▼
///   1. Beat TTL dimming: k-1 → 0.84, k-2 → 0.34, k-3 → 0.0
///   2. Stagger pendingMarks[k] across beat duration (0.22s..0.75s draw-in)
/// ```
@MainActor
final class StagePacer {
    static let activeBeatOpacity = 1.0
    static let previousBeatOpacity = 0.84
    static let olderBeatOpacity = 0.34
    static let expiredBeatOpacity = 0.0
    static let reducedMotionDrawDuration = 0.12
    static let interruptFadeDuration = 0.18

    private let clock: any StageClock
    private var generation = 0
    private var speechActive = true
    private var reducedMotion = false
    private var snapshotStale = false
    private var nextBeatIndex = 0
    private var currentInputBeat: Int?
    private var activeBeat: Int?
    private var nextMarkID = 1

    private var spokenBeat: Int?
    private var beatTexts: [Int: String] = [:]
    private var beatDurations: [Int: Double] = [:]
    private var startedBeats: Set<Int> = []
    private var pendingMarks: [Int: [StageMark]] = [:]
    private var pendingCanvasStatements: [Int: [ReleasedCanvasStatement]] = [:]
    private var nextCanvasStatementIndex = 0
    private var activeTimers: [any StageTimerToken] = []
    private var readingClockEndTime: Double = 0

    var isActive: Bool {
        !pendingMarks.isEmpty || !pendingCanvasStatements.isEmpty || !activeTimers.isEmpty
    }

    var onEnqueueSpeechBeat: (@MainActor (Int, String) -> Void)?
    var onEmitMark: (@MainActor (ReleasedStageMark) -> Void)?
    var onEmitCanvasStatement: (@MainActor (ReleasedCanvasStatement) -> Void)?
    var onInterruptCanvas: (@MainActor () -> Void)?
    var onArmWait: (@MainActor (StageWaitSpec) -> Void)?
    var onUpdateBeatOpacity: (@MainActor (Int, Double) -> Void)?
    /// The voice (or the reading clock) reached this beat. Canvases use it to dim their own marks.
    var onBeatReached: (@MainActor (Int) -> Void)?
    /// The sentence being spoken aloud changed: its beat, or nil once no sentence is being spoken
    /// (the answer's speech ended, was stopped, or fell back to the silent reading clock).
    /// Canvases light what that sentence brought. A silent answer never reports one.
    ///
    ///     say → beat 0 starts   0
    ///     say → beat 1 starts   1
    ///     speech ends           nil
    var onSpokenBeatChanged: (@MainActor (Int?) -> Void)?
    /// A new answer began: its beats count from 0 again. Sent after the last answer's pacing stopped
    /// and before anything of the new answer is released.
    var onAnswerStarted: (@MainActor () -> Void)?
    /// A mark the model wrote that neither the pen nor a canvas can place, by action name.
    var onMarkNotDrawn: (@MainActor (String) -> Void)?
    var onClearMarks: (@MainActor (Double) -> Void)?
    var onClearMarksWithReason: (@MainActor (StageClearReason) -> Void)?

    init(clock: any StageClock = LiveStageClock()) {
        self.clock = clock
    }

    static func estimateReadingDuration(for text: String) -> Double {
        let words = text.split { $0.isWhitespace }.count
        return min(4.5, max(1.2, Double(words) / 2.5))
    }

    func beginTurn(speechActive: Bool, reducedMotion: Bool = false) {
        cancelTimers()
        generation += 1
        setSpokenBeat(nil)
        self.speechActive = speechActive
        self.reducedMotion = reducedMotion
        snapshotStale = false
        nextBeatIndex = 0
        currentInputBeat = nil
        activeBeat = nil
        nextMarkID = 1
        nextCanvasStatementIndex = 0
        beatTexts.removeAll()
        beatDurations.removeAll()
        startedBeats.removeAll()
        pendingMarks.removeAll()
        pendingCanvasStatements.removeAll()
        readingClockEndTime = 0
        onAnswerStarted?()
    }

    /// Calls that draw a mark. One that reaches the pen without usable coordinates is reported, not dropped unseen.
    static let markNames: Set<String> = ["ring", "frame", "highlight", "dot", "line", "arrow", "text", "point_cursor"]

    static func isCanvasAction(_ action: OkoAction) -> Bool {
        switch action.name {
        case "canvas", "card", "chart", "diagram", "html", "image", "add":
            return true
        case "clear":
            return action.argument(named: "at", positionalIndex: 0)?.stringValue != nil
                || action.argument(named: "on")?.stringValue != nil
                || action.argument(named: "id")?.stringValue != nil
                || action.arguments.isEmpty
        // A drawing or mark belongs to the canvas when any end names a canvas or a part of one:
        //   ring(at: "gold.price:Dec")   dot(at: "c.part")   highlight(from: "c.p:a", to: "c.p:b")   line(on: "c.chart", y: 3000)
        // Ends given as numbers are places on the screen, drawn by the pen.
        case "line", "arrow", "dot", "ring", "highlight", "text":
            return ["on", "at", "from", "to"].contains { action.argument(named: $0)?.stringValue != nil }
        default:
            return false
        }
    }

    private func resolveTargetBeat() -> Int {
        if let currentInputBeat { return currentInputBeat }
        // Actions emitted before any say() attach to silent beat 0. Because no TTS beat
        // was enqueued for beat 0, always start it on the local clock even when voice
        // narration is active for prose outside the ```oko block.
        nextBeatIndex = max(nextBeatIndex, 1)
        currentInputBeat = 0
        if !startedBeats.contains(0) {
            beatDurations[0] = 1.6
            scheduleReadingBeat(0, duration: 1.6)
        }
        return 0
    }

    func receive(_ action: OkoAction) {
        if action.name == "say" {
            guard let text = action.argument(named: "text", positionalIndex: 0)?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            let beat = nextBeatIndex
            nextBeatIndex += 1
            currentInputBeat = beat
            beatTexts[beat] = text
            let estimated = Self.estimateReadingDuration(for: text)
            beatDurations[beat] = estimated

            if speechActive {
                onEnqueueSpeechBeat?(beat, text)
            } else {
                scheduleReadingBeat(beat, duration: estimated)
            }
            return
        }

        if Self.isCanvasAction(action) {
            let targetBeat = resolveTargetBeat()
            let raw = action.rawText.isEmpty ? "\(action.name)()" : action.rawText
            let stmt = ReleasedCanvasStatement(
                index: nextCanvasStatementIndex,
                beat: targetBeat,
                actionName: action.name,
                rawText: raw,
                canvasID: action.argument(named: "id", positionalIndex: 0)?.stringValue,
                keep: action.argument(named: "keep")?.boolValue,
                title: action.argument(named: "title")?.stringValue
            )
            nextCanvasStatementIndex += 1
            if startedBeats.contains(targetBeat) {
                onEmitCanvasStatement?(stmt)
            } else {
                pendingCanvasStatements[targetBeat, default: []].append(stmt)
            }
            // Unscoped `clear()` clears both canvases and screen marks; all other canvas actions stop here.
            if !(action.name == "clear" && action.arguments.isEmpty) { return }
        }

        guard let mark = StageMark(action: action) else {
            if Self.markNames.contains(action.name) { onMarkNotDrawn?(action.name) }
            return
        }
        let targetBeat = resolveTargetBeat()

        if startedBeats.contains(targetBeat) {
            releaseSingleMark(mark, beat: targetBeat, drawDuration: computeDrawDuration(slot: 0.45))
        } else {
            pendingMarks[targetBeat, default: []].append(mark)
        }
    }

    /// Driven by `StreamingPCMPlayer` (or the reading-pace fallback clock).
    func onBeatStarted(_ beat: Int, estimatedDuration: Double) {
        guard startedBeats.insert(beat).inserted else { return }
        activeBeat = beat
        onBeatReached?(beat)
        // Only a sentence the voice is saying counts; the silent beat that holds what came before
        // the first say() leaves the spoken sentence as it is.
        if speechActive, beatTexts[beat] != nil { setSpokenBeat(beat) }
        let duration = max(0.5, estimatedDuration)
        beatDurations[beat] = duration

        if beat - 1 >= 0 { onUpdateBeatOpacity?(beat - 1, Self.previousBeatOpacity) }
        if beat - 2 >= 0 { onUpdateBeatOpacity?(beat - 2, Self.olderBeatOpacity) }
        if beat - 3 >= 0 { onUpdateBeatOpacity?(beat - 3, Self.expiredBeatOpacity) }

        let currentGen = generation
        if let canvasStatements = pendingCanvasStatements.removeValue(forKey: beat), !canvasStatements.isEmpty {
            for statement in canvasStatements {
                onEmitCanvasStatement?(statement)
            }
        }

        guard let marks = pendingMarks.removeValue(forKey: beat), !marks.isEmpty else { return }
        let leadIn = min(0.16, duration * 0.1)
        let usable = max(0.3, duration * 0.82)
        let slot = usable / Double(marks.count)
        let drawDuration = computeDrawDuration(slot: slot)

        for (index, mark) in marks.enumerated() {
            let delay = leadIn + Double(index) * slot
            if delay <= 0.001 {
                releaseSingleMark(mark, beat: beat, drawDuration: drawDuration)
            } else {
                let token = clock.schedule(after: delay) { [weak self] in
                    guard let self, self.generation == currentGen else { return }
                    self.releaseSingleMark(mark, beat: beat, drawDuration: drawDuration)
                }
                activeTimers.append(token)
            }
        }
    }

    func onBeatDurationUpdated(_ beat: Int, actualDuration: Double) {
        guard actualDuration.isFinite, actualDuration > 0 else { return }
        beatDurations[beat] = actualDuration
    }

    /// Called when TTS fails or times out mid-turn: paces remaining unstarted beats on the reading clock.
    func fallbackToReadingClock() {
        speechActive = false
        setSpokenBeat(nil)
        readingClockEndTime = 0
        let remaining = (0..<nextBeatIndex).filter { !startedBeats.contains($0) }
        for beat in remaining {
            let duration = beatDurations[beat] ?? 1.8
            scheduleReadingBeat(beat, duration: duration)
        }
    }

    /// Called when the user scrolls >= 24 pt or switches away from the captured window.
    /// Fades out screen-pinned marks and skips remaining marks for the stale snapshot while speech and canvases continue.
    func markSnapshotStale() {
        guard !snapshotStale else { return }
        snapshotStale = true
        pendingMarks.removeAll()
        emitClear(.fade(Self.interruptFadeDuration))
    }

    /// Called on PTT barge-in, Stop, or new conversation: drops all pending beats and freezes active marks out.
    /// Canvases already on screen remain visible; pending canvas statements are dropped.
    func stop() {
        generation += 1
        cancelTimers()
        pendingMarks.removeAll()
        pendingCanvasStatements.removeAll()
        emitClear(.freeze)
        onInterruptCanvas?()
        setSpokenBeat(nil)
    }

    /// The answer's speech finished playing: no sentence is being spoken any more.
    func speechEnded() {
        setSpokenBeat(nil)
    }

    private func setSpokenBeat(_ beat: Int?) {
        guard spokenBeat != beat else { return }
        spokenBeat = beat
        onSpokenBeatChanged?(beat)
    }

    private func emitClear(_ reason: StageClearReason) {
        onClearMarksWithReason?(reason)
        onClearMarks?(reason.duration)
    }

    private func scheduleReadingBeat(_ beat: Int, duration: Double) {
        let delay = readingClockEndTime
        readingClockEndTime += duration
        let currentGen = generation
        let token = clock.schedule(after: delay) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.onBeatStarted(beat, estimatedDuration: duration)
        }
        activeTimers.append(token)
    }

    private func computeDrawDuration(slot: Double) -> Double {
        if reducedMotion { return Self.reducedMotionDrawDuration }
        return min(0.75, max(0.22, slot * 0.72))
    }

    private func releaseSingleMark(_ mark: StageMark, beat: Int, drawDuration: Double) {
        guard !snapshotStale else { return }
        if case .clear = mark {
            emitClear(.retract)
            return
        }
        if case .waitFor(let spec) = mark {
            onArmWait?(spec)
            return
        }
        let id = nextMarkID
        nextMarkID += 1
        onEmitMark?(ReleasedStageMark(id: id, beat: beat, mark: mark, drawDuration: drawDuration))
    }

    private func cancelTimers() {
        for token in activeTimers { token.cancel() }
        activeTimers.removeAll()
    }
}
