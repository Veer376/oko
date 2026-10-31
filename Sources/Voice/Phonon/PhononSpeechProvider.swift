import Foundation

enum PhononVoice: String, CaseIterable, Identifiable, Sendable {
    case standard = "default"
    case zoey = "en_us_Zoey"

    var id: String { rawValue }
    var title: String { self == .standard ? "Default" : "Zoey" }
}

enum PhononWireEvent: Equatable, Sendable {
    case ready
    case audio(id: String, pcm: Data)
    case done(id: String)
    case failed

    static func decode(_ data: Data) -> PhononWireEvent {
        guard data.count <= 20_000,
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let type = fields["type"] else { return .failed }
        switch type {
        case "ready": return .ready
        case "audio":
            guard let id = fields["id"], let encoded = fields["pcm"],
                  let pcm = Data(base64Encoded: encoded), !pcm.isEmpty,
                  pcm.count <= 8_192, pcm.count.isMultiple(of: 2) else { return .failed }
            return .audio(id: id, pcm: pcm)
        case "done":
            guard let id = fields["id"] else { return .failed }
            return .done(id: id)
        default: return .failed
        }
    }
}

/// Blocking pipe reads run on a serial background queue, not MainActor.
/// The stream conveys ordered, bounded PCM frames to the speech session.
private final class PhononPipeReader: @unchecked Sendable {
    let events: AsyncStream<PhononWireEvent>
    private let continuation: AsyncStream<PhononWireEvent>.Continuation
    private let handle: FileHandle

    init(_ handle: FileHandle) {
        self.handle = handle
        (events, continuation) = AsyncStream.makeStream()
    }

    func start() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var buffer = Data()
            while true {
                let block = handle.availableData
                if block.isEmpty { break }
                buffer.append(block)
                if buffer.count > 100_000 { continuation.yield(.failed); break }
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    continuation.yield(PhononWireEvent.decode(line))
                }
            }
            continuation.finish()
        }
    }
}

@MainActor
final class PhononSpeechProvider: SpeechStreamingProvider {
    let voice: PhononVoice
    var segmentationPolicy: SpeechSegmentationPolicy { .sentences }
    // A local model's explicit loading/synthesis watchdogs own readiness.
    var firstAudioTimeout: Double? { nil }

    init(voice: PhononVoice) { self.voice = voice }

    func connect(onAudio: @escaping @MainActor (Data) async -> Void,
                 onFinished: @escaping @MainActor () -> Void,
                 onFailure: @escaping @MainActor (SpeechFailure) -> Void) async throws -> any SpeechTextSession {
        PhononSpeechSession(voice: voice, onAudio: onAudio, onFinished: onFinished, onFailure: onFailure)
    }
}

@MainActor
final class PhononSpeechSession: SpeechTextSession {
    static var installedWorker: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/Companion/Speech/phonon/bin/CompanionPhononWorker")
    }
    static var installedModelCache: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/fluidaudio/Models/pocket-tts/phonon/phonon-31m-en")
    }
    static var modelIsPresent: Bool {
        let root = installedModelCache
        return ["arch.json", "pocket_state.mlmodelc", "mimi_decoder.mlmodelc", "voices_catalog.jsonl",
                "voices/en_us_Zoey.safetensors"].allSatisfy {
            FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
        }
    }

    private let voice: PhononVoice
    private let onAudio: @MainActor (Data) async -> Void
    private let onFinished: @MainActor () -> Void
    private let onFailure: @MainActor (SpeechFailure) -> Void
    private var process: Process?
    private var input: FileHandle?
    private var reader: PhononPipeReader?
    private var eventTask: Task<Void, Never>?
    private var pendingEvents: [PhononWireEvent] = []
    private var waitingEvent: CheckedContinuation<PhononWireEvent, Error>?
    private var ready = false
    private var stopped = false
    private var completed = false
    private var lastStreamProgress = 0.0
    private var diagnosticContext: DiagnosticContext?
    var workerPID: Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    init(voice: PhononVoice, onAudio: @escaping @MainActor (Data) async -> Void,
         onFinished: @escaping @MainActor () -> Void,
         onFailure: @escaping @MainActor (SpeechFailure) -> Void) {
        self.voice = voice
        self.onAudio = onAudio
        self.onFinished = onFinished
        self.onFailure = onFailure
    }

    func setDiagnosticContext(_ context: DiagnosticContext?) { diagnosticContext = context }

    func prepare() async throws {
        guard !stopped else { throw CancellationError() }
        if ready { return }
        guard FileManager.default.isExecutableFile(atPath: Self.installedWorker.path), Self.modelIsPresent else {
            throw SpeechFailure.localNotConfigured
        }
        let child = Process(), inputPipe = Pipe(), outputPipe = Pipe()
        child.executableURL = Self.installedWorker
        child.standardInput = inputPipe
        child.standardOutput = outputPipe
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw SpeechFailure.localNotConfigured }
        process = child
        input = inputPipe.fileHandleForWriting
        let pump = PhononPipeReader(outputPipe.fileHandleForReading)
        reader = pump
        eventTask = Task { [weak self] in
            for await event in pump.events {
                guard let self, !self.stopped else { return }
                self.enqueue(event)
            }
            self?.enqueue(.failed)
        }
        pump.start()
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, let self, !self.stopped, !self.ready else { return }
            self.onFailure(.localNotConfigured)
            self.cancel()
        }
        defer { watchdog.cancel() }
        guard case .ready = try await nextEvent(), !stopped else {
            cancel()
            throw SpeechFailure.localNotConfigured
        }
        ready = true
    }

    func send(_ phrase: SpeechPhrase, flush: Bool) async throws {
        guard !stopped else { throw CancellationError() }
        let text = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.utf8.count <= 12_000 else { throw SpeechFailure.localSynthesis }
        try await prepare()
        guard !stopped else { throw CancellationError() }
        let id = UUID().uuidString
        let request = try JSONSerialization.data(withJSONObject: [
            "id": id, "text": text, "voice": voice.rawValue
        ]) + Data([10])
        guard let input else { throw SpeechFailure.localSynthesis }
        do { try input.write(contentsOf: request) }
        catch { cancel(); throw SpeechFailure.localSynthesis }
        lastStreamProgress = ProcessInfo.processInfo.systemUptime
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, !self.stopped else { return }
                if ProcessInfo.processInfo.systemUptime - self.lastStreamProgress > 60 {
                    self.onFailure(.localSynthesis)
                    self.cancel()
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        while !stopped {
            switch try await nextEvent() {
            case .audio(let eventID, let pcm):
                guard eventID == id else { cancel(); throw SpeechFailure.localSynthesis }
                await onAudio(pcm)
                lastStreamProgress = ProcessInfo.processInfo.systemUptime
            case .done(let eventID):
                guard eventID == id else { cancel(); throw SpeechFailure.localSynthesis }
                return
            default:
                cancel()
                throw SpeechFailure.localSynthesis
            }
        }
        throw CancellationError()
    }

    func flushMessage() async throws {}
    func finish() async throws {
        guard !stopped else { throw CancellationError() }
        guard !completed else { return }
        completed = true
        onFinished()
    }
    func playbackFinished() { cancel() }

    func cancel() {
        guard !stopped else { return }
        stopped = true
        ready = false
        input?.closeFile()
        input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        eventTask?.cancel()
        eventTask = nil
        pendingEvents.removeAll()
        waitingEvent?.resume(throwing: CancellationError())
        waitingEvent = nil
        reader = nil
    }

    private func nextEvent() async throws -> PhononWireEvent {
        guard !stopped else { throw CancellationError() }
        if !pendingEvents.isEmpty { return pendingEvents.removeFirst() }
        return try await withCheckedThrowingContinuation { continuation in
            waitingEvent = continuation
        }
    }

    private func enqueue(_ event: PhononWireEvent) {
        guard !stopped else { return }
        if let waitingEvent {
            self.waitingEvent = nil
            waitingEvent.resume(returning: event)
        } else {
            pendingEvents.append(event)
        }
    }
}
