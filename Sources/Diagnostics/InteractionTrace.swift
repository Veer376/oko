import AppKit
import Foundation

/// Allowlisted lifecycle markers only. Never add audio, transcript content,
/// prompts, agent thread identifiers, file paths, URLs or credentials here.
enum TraceEvent: String, Codable, Sendable {
    case interactionStarted, shortcutPressed, manualStart, shortcutReleased, manualStop
    case voicePreparing, microphonePermissionChecking, microphonePermissionPrompted
    case microphonePermissionGranted, microphonePermissionDenied
    case microphoneEngineStarting, microphoneEngineStarted, microphoneEngineStopped
    case microphoneEngineReconfigured, microphoneConverterFailed
    case microphoneConfigurationContinued, microphoneCaptureDrained, microphoneFramesReceived
    case microphoneEngineStopping, microphoneRecoveryStartFailed
    case microphoneConfigurationIgnored, microphoneRecordingGap
    case microphoneRecoveryStarted, microphoneRecoverySucceeded, microphoneRecoveryExhausted
    case microphoneCaptureReady
    case microphoneFirstFrames, microphoneFirstSignal, microphoneInterrupted
    case transcriptionConnecting, transcriptionConnected, transcriptionFirstInterim
    case transcriptionFirstFinal, transcriptionFinalizing, transcriptionCompleted
    case transcriptionNoAudio, transcriptionTooShort, transcriptionNoSpeech
    case transcriptionFirstAudioSent, transcriptionBufferedAudioFlushed
    case transcriptionFallbackStarted, transcriptionFallbackSucceeded, transcriptionFallbackFailed
    case transcriptionPreviewRequested, transcriptionPreviewCompleted, transcriptionPreviewFailed
    case agentSubmitted, agentConnecting, agentWorking, agentFirstToken
    case agentCompleted, agentInterrupted, interactionCancelled, interactionFailed
    case interactionCompleted, conversationRestarted, shortcutPollingStarted
    case shortcutPollingUnavailable
    /// A double tap continued the recording hands-free; `liveTurnEnded` carries the silence
    /// waited after the last speech, as 16 kHz frames. `liveInterrupted` marks a turn that
    /// began with the person talking over the answer; `liveOwnVoiceIgnored`, talking over it
    /// whose words were Oko's own.
    case liveListeningStarted, liveTurnEnded, liveInterrupted, liveOwnVoiceIgnored
}

enum TraceFailure: String, Codable, Sendable {
    case microphoneDenied, microphoneUnavailable, microphoneNoSamples
    case microphoneNoSignal, microphoneInterrupted, microphoneOverloaded
    case microphoneTimeout, microphoneStartupFailed
    case providerNotConfigured, providerUnauthorized, providerRateLimited
    case providerUnsupportedAudio, providerUnavailable, providerNetwork
    case providerTimeout, providerInvalidResponse, providerEmpty
    case localModelMissing, localModelLoad, localInference, localTimeout, localBacklog
    case agentNotInstalled, agentLaunchFailed, agentClosed, agentInvalidResponse
    case agentTimeout, agentFailed, agentInterrupted, agentForbiddenRequest
    case localRequestFailed
    case shortcutReset, userCancelled, unknown
}

enum TraceTrigger: String, Codable, Sendable {
    case shortcut, menu, typedQuestion, system
}

struct InteractionTraceRecord: Codable, Sendable {
    let timestamp: Date
    let elapsedMilliseconds: Int
    let sequence: Int
    let conversationID: UUID
    let interactionID: UUID
    let provider: String
    let trigger: TraceTrigger
    let event: TraceEvent
    let failure: TraceFailure?
    let audio: AudioCaptureDiagnostic?

    var timelineLine: String {
        let milliseconds = String(format: "%06d", elapsedMilliseconds)
        let error = failure.map { " [\($0.rawValue)]" } ?? ""
        let capture = audio.map { " · \($0.timelineDetails)" } ?? ""
        return "+\(milliseconds)ms · \(event.rawValue)\(error)\(capture)"
    }
}

/// File I/O occurs on a dedicated serial queue. No async work or writes run
/// on the CoreAudio callback. FIFO dispatch preserves recorded event order.
final class TraceFileWriter: @unchecked Sendable {
    let directory: URL
    private let queue = DispatchQueue(label: "oko.interaction.trace.io", qos: .utility)
    private let maximumBytes: UInt64

    init(directory: URL, maximumBytes: UInt64 = 512 * 1024) {
        self.directory = directory
        self.maximumBytes = maximumBytes
    }

    func append(_ record: InteractionTraceRecord) {
        guard let bytes = try? JSONEncoder().encode(record) else { return }
        let line = bytes + Data([0x0A])
        queue.async { self.appendLine(line) }
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    private func appendLine(_ data: Data) {
        let files = FileManager.default
        try? files.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        try? files.setAttributes([.posixPermissions: NSNumber(value: 0o700)],
                                 ofItemAtPath: directory.path)
        let current = directory.appendingPathComponent("interactions.jsonl")
        let previous = directory.appendingPathComponent("interactions.previous.jsonl")
        let size = ((try? files.attributesOfItem(atPath: current.path)[.size]) as? NSNumber)?
            .uint64Value ?? 0
        if size + UInt64(data.count) > maximumBytes {
            try? files.removeItem(at: previous)
            try? files.moveItem(at: current, to: previous)
        }
        if !files.fileExists(atPath: current.path) {
            files.createFile(
                atPath: current.path, contents: nil,
                attributes: [.posixPermissions: NSNumber(value: 0o600)]
            )
        }
        try? files.setAttributes([.posixPermissions: NSNumber(value: 0o600)],
                                 ofItemAtPath: current.path)
        guard let handle = try? FileHandle(forWritingTo: current) else { return }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? handle.close()
        }
    }
}

@MainActor
final class InteractionTraceStore {
    static let shared = InteractionTraceStore(
        writer: TraceFileWriter(directory: DiagnosticStore.sharedDirectory),
        diagnostics: .shared,
        persistLegacy: false
    )

    private let writer: TraceFileWriter
    private var records = [InteractionTraceRecord]()
    private var latestInteractionID: UUID?
    private let maximumMemoryRecords = 500
    let diagnostics: DiagnosticStore?
    private let persistLegacy: Bool

    init(writer: TraceFileWriter = TraceFileWriter(
        directory: DiagnosticStore.defaultDirectory
    ), diagnostics: DiagnosticStore? = nil, persistLegacy: Bool = true) {
        self.writer = writer
        self.diagnostics = diagnostics; self.persistLegacy = persistLegacy
    }

    var directory: URL { writer.directory }

    func begin(conversationID: UUID, provider: String, trigger: TraceTrigger) -> InteractionTraceSession {
        let session = InteractionTraceSession(
            owner: self, conversationID: conversationID, provider: provider, trigger: trigger
        )
        latestInteractionID = session.id
        session.event(.interactionStarted)
        return session
    }

    fileprivate func append(_ record: InteractionTraceRecord) {
        records.append(record)
        if records.count > maximumMemoryRecords {
            records.removeFirst(records.count - maximumMemoryRecords)
        }
        if persistLegacy { writer.append(record) }
    }

    func latestTimeline() -> String {
        guard let latestInteractionID,
              let last = records.last(where: { $0.interactionID == latestInteractionID })
        else { return "No interaction has been recorded in this launch." }
        let events = records.filter { $0.interactionID == latestInteractionID }
        let header = "Interaction: \(last.interactionID.uuidString)\nConversation: \(last.conversationID.uuidString)\nProvider: \(last.provider)\nTrigger: \(last.trigger.rawValue)\nStarted: \(events.first?.timestamp.formatted(.iso8601) ?? "unknown")"
        return header + "\n\n" + events.map(\.timelineLine).joined(separator: "\n")
    }

    func records(for id: UUID) -> [InteractionTraceRecord] {
        records.filter { $0.interactionID == id }
    }

    func flush() async { await writer.flush(); await diagnostics?.flush() }
}

@MainActor
final class InteractionTraceSession {
    let id: UUID
    let conversationID: UUID
    let provider: String
    let trigger: TraceTrigger
    private let owner: InteractionTraceStore
    private let startUptime = ProcessInfo.processInfo.systemUptime
    private var sequence = 0
    private(set) var diagnosticContext: DiagnosticContext

    fileprivate init(
        owner: InteractionTraceStore, conversationID: UUID,
        provider: String, trigger: TraceTrigger
    ) {
        let interaction = UUID()
        self.id = interaction
        self.owner = owner
        self.conversationID = conversationID
        self.provider = provider
        self.trigger = trigger
        self.diagnosticContext = owner.diagnostics?.context(interaction: interaction, conversation: conversationID)
            ?? .init(launchID: UUID(), interactionID: interaction, conversationID: conversationID)
    }

    func bindRecording(_ id: UUID) { diagnosticContext.recordingID = id }
    func bindScene(_ id: UUID) { diagnosticContext.sceneID = id }
    var diagnosticStore: DiagnosticStore? { owner.diagnostics }
    func captureText(_ text: String, kind: DiagnosticContentKind) {
        owner.diagnostics?.content(text, kind: kind, context: diagnosticContext)
    }

    func event(_ name: TraceEvent, failure: TraceFailure? = nil, audio: AudioCaptureDiagnostic? = nil,
               frameCount: Int? = nil) {
        sequence += 1
        let elapsed = max(0, Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000))
        owner.append(InteractionTraceRecord(
            timestamp: Date(), elapsedMilliseconds: elapsed,
            sequence: sequence, conversationID: conversationID,
            interactionID: id, provider: provider, trigger: trigger,
            event: name, failure: failure, audio: audio
        ))
        let value = name.rawValue
        let subsystem: DiagnosticSubsystem = value.hasPrefix("microphone") ? .microphone :
            value.hasPrefix("transcription") ? .transcription : value.hasPrefix("agent") ? .agent :
            value.hasPrefix("shortcut") ? .shortcut : .app
        let discardedVoice = name == .transcriptionNoAudio || name == .transcriptionTooShort || name == .transcriptionNoSpeech
        let outcome: DiagnosticOutcome? = if name == .interactionCancelled || failure == .userCancelled { .cancelled }
        else if failure != nil { .failed }
        else if discardedVoice { .discarded }
        else { nil }
        owner.diagnostics?.emit(value, subsystem: subsystem, context: diagnosticContext,
                                details: .init(outcome: outcome, frameCount: frameCount, audio: audio), failure: failure)
        if name == .voicePreparing { owner.diagnostics?.span("MicrophoneReadiness", context: diagnosticContext, begin: true) }
        if name == .microphoneFirstFrames || name == .interactionFailed || name == .interactionCancelled || discardedVoice {
            owner.diagnostics?.span("MicrophoneReadiness", context: diagnosticContext, begin: false)
        }
        if name == .transcriptionFinalizing { owner.diagnostics?.span("TranscriptionFinalization", context: diagnosticContext, begin: true) }
        if name == .transcriptionCompleted || name == .interactionFailed || name == .interactionCancelled || discardedVoice {
            owner.diagnostics?.span("TranscriptionFinalization", context: diagnosticContext, begin: false)
        }
    }
}

extension MicrophoneError {
    var traceFailure: TraceFailure {
        switch self {
        case .denied: .microphoneDenied
        case .unavailable: .microphoneUnavailable
        case .noSamples: .microphoneNoSamples
        case .noSignal: .microphoneNoSignal
        case .interrupted, .converterFailed: .microphoneInterrupted
        case .overloaded: .microphoneOverloaded
        case .startFailed: .microphoneStartupFailed
        }
    }
}

extension TranscriptionError {
    var traceFailure: TraceFailure {
        switch self {
        case .unsupportedAudio: .providerUnsupportedAudio
        case .localModelMissing: .localModelMissing
        case .localModelLoad: .localModelLoad
        case .localInference: .localInference
        case .localTimeout: .localTimeout
        case .localBacklog: .localBacklog
        }
    }
}

extension AgentError {
    var traceFailure: TraceFailure {
        switch self {
        case .launchFailed: .agentLaunchFailed
        case .serverClosed: .agentClosed
        case .invalidResponse, .responseTooLarge: .agentInvalidResponse
        case .timedOut: .agentTimeout
        case .signInRequired, .turnFailed: .agentFailed
        case .localRequestFailed: .localRequestFailed
        case .interrupted: .agentInterrupted
        case .unexpectedRequest: .agentForbiddenRequest
        }
    }
}
