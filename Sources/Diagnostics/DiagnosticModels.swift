import Foundation
import MachO

enum DiagnosticSubsystem: String, Codable, Sendable {
    case app, shortcut, microphone, transcription, agent, rpc, process, speech, playback, ui, collection, scene, control, ducking
}

enum DiagnosticOutcome: String, Codable, Sendable {
    case started, completed, rejected, cancelled, failed, timedOut, discarded, incomplete, dropped
}
enum DiagnosticPhase: String, Codable, Sendable {
    case idle, demo, preparing, listening, finalizing, ready, failed, connecting, working, awaitingInput, stopping
    case interrupted, completed, buffering, playing, draining, cancelled
}

enum DiagnosticMethod: String, Codable, Sendable {
    case initialize, accountRead = "account/read", login = "account/login/start", config = "config/read"
    case threadStart = "thread/start", threadResume = "thread/resume", turnStart = "turn/start", turnSteer = "turn/steer"
    case modelList = "model/list", threadRead = "thread/read", threadTurnsList = "thread/turns/list", threadItemsList = "thread/items/list"
    case interrupt = "turn/interrupt", tool = "item/tool/call", unknown
}

/// Local IDs only. Server thread/turn identifiers never leave their owning client.
struct DiagnosticContext: Codable, Sendable, Equatable {
    let launchID: UUID
    var interactionID: UUID?
    var conversationID: UUID?
    var recordingID: UUID?
    var submissionID: UUID?
    var runID: UUID?
    var connectionID: UUID?
    var rpcID: UUID?
    var toolCallID: UUID?
    var spanID: UUID?
    var parentSpanID: UUID?
    var threadAlias: UUID?
    var turnAlias: UUID?
    var playbackID: UUID?
    var sceneID: UUID?
}

/// Bounded editor observations. No input text, skill names, or paths are captured.
struct ComposerLayoutDiagnostic: Codable, Sendable, Equatable {
    let inputByteCount: Int
    let measurements: Int
    let editorWidth: Double
    var editorHeight: Double?
    var heightPublished: Bool?
    var markedText: Bool?
}

struct NotchLayoutDiagnostic: Codable, Sendable, Equatable {
    let width: Double
    let contentHeight: Double
}
struct NotchStateDiagnostic: Codable, Sendable, Equatable {
    let expanded: Bool
    let hovered: Bool
    let exitScheduled: Bool
}

enum DiagnosticLaunchKind: String, Codable, Sendable {
    case app, testHost, benchmark
}

enum SteerOutcome: String, Codable, Sendable {
    case sent, queued, dropped
}

/// Numeric/enum observations are allowlisted at their source, not scrubbed after logging.
struct DiagnosticDetails: Codable, Sendable, Equatable {
    var phase: DiagnosticPhase?
    var method: DiagnosticMethod?
    var outcome: DiagnosticOutcome?
    var code: Int?
    var durationMS: Int?
    var pendingCount: Int?
    var queueCount: Int?
    var generation: Int?
    var pid: Int32?
    var byteCount: Int?
    var frameCount: Int?
    var running: Bool?
    var permissionDenial: ResourcePermissionDenial?
    var visible: Bool?
    var expanded: Bool?
    var modelCallIndex: Int?
    var outputTruncated: Bool?
    var launchKind: DiagnosticLaunchKind?
    var build: DiagnosticBuild?
    var steerOutcome: SteerOutcome?
    var audio: AudioCaptureDiagnostic?
    var composer: ComposerLayoutDiagnostic?
    var panelLayout: PanelLayoutDiagnostic?
    var notchLayout: NotchLayoutDiagnostic?
    var notchState: NotchStateDiagnostic?
    var observedElapsedMS: Int?
    var agent: AgentLatencyDiagnostic?
    var control: ControlExecutionDiagnostic?
    var computerUse: ComputerUseExecutionDiagnostic?
    var computerUseCall: ComputerUseCallDiagnostic?
    var ducking: AudioDuckingDiagnostic?
    var composerInsert: ComposerInsertDiagnostic?
    var composerCapture: ComposerCaptureDiagnostic?
    var okoBlock: OkoBlockDiagnostic?
    var insertHere: InsertHereDiagnostic?
    var open: OpenDiagnostic?
    var copyToClipboard: CopyToClipboardDiagnostic?
    var turn: AgentTurnDiagnostic?
    var signal: AgentSignalDiagnostic?
    var playback: PlaybackDiagnostic?
    var conversationMicrophone: ConversationAudioRoute?
    var talkOver: TalkOverDetector.Report?
    var liveTurn: LiveTurnEnd?
    var liveScreen: LiveScreenDiagnostic?
    var modelConnection: ModelConnection?
    var modelCall: ModelCallDiagnostic?
    var canvas: CanvasDiagnostic?
}

/// The picture of the screen of one hands-free turn. Numbers only, never what it shows.
struct LiveScreenDiagnostic: Codable, Sendable, Equatable {
    /// False when it was late, or the screen could not be captured: the turn went without a picture.
    var sent: Bool
    /// How long the finished words waited for it.
    var waitedMS: Int
    /// From the start of the capture to the send.
    var ageMS: Int
}

/// Fixed canvas action labels and numeric counts only. Statement text, HTML, CSS,
/// SVG, and rendered words never enter diagnostics.
struct CanvasDiagnostic: Codable, Sendable, Equatable {
    enum Action: String, Codable, Sendable {
        case canvas, card, chart, diagram, html, add, remove, clear, line, arrow, dot, ring, highlight, text, other
    }
    var action: Action?
    var beat: Int?
    var keep: Bool?
    var issueCount: Int
    var canvasCount: Int
    var warm: Bool
}

/// One playback from first buffer to stop. Recorded once, when it stops.
struct PlaybackDiagnostic: Codable, Sendable, Equatable {
    var buffers = 0
    var frames = 0
    var peakQueuedFrames = 0
    /// 40 ms waits because the queue was full.
    var backpressureWaits = 0
    /// Times the queue emptied while more audio was still expected, such as between phrases.
    var gaps = 0
}

/// Native ducking control metadata only. No audio, device names or stable UIDs.
/// Failure text originates solely from the owned HAL runtime (operation/OSStatus).
struct AudioDuckingDiagnostic: Codable, Sendable, Equatable {
    var enabled: Bool?
    var activeLeases: Int?
    var cause: String?
    var nativePhase: String?
    var nativeFailure: String?
    var outputDevice: UInt32?
    var sampleRate: Double?
    var fault: UInt32?
    var defaultInput: AudioDeviceDiagnostic?
    var defaultOutput: AudioDeviceDiagnostic?
}

/// Numeric native layout facts only; no message, draft or provider content.
struct PanelLayoutDiagnostic: Codable, Sendable, Equatable {
    let rawCount: Int
    let renderedCount: Int
    let loading: Bool
    let viewportWidth: Double
    let viewportHeight: Double
    let settingsPresented: Bool
    let greetingVisible: Bool
}

/// Fixed operation labels and validated failure metadata only. JS, MCP frames,
/// capabilities, selectors, URLs and target contents never enter ordinary traces.
struct ComputerUseExecutionDiagnostic: Codable, Sendable, Equatable {
    enum Operation: String, Codable, Sendable {
        case tool, bootstrap, initialize, begin, js, reset, end, status, close, unknown
    }
    enum Channel: String, Codable, Sendable { case mcp, host }
    enum Delivery: String, Codable, Sendable { case notDispatched = "not_dispatched", dispatched, unknown }
    enum Cleanup: String, Codable, Sendable { case notRequired = "not_required", pending, confirmed, unconfirmed }
    let operation: Operation
    var channel: Channel?
    var failureCorrelationID: UUID?
    var delivery: Delivery?
    var cleanup: Cleanup?
}

/// Application identity is native-observed metadata. No labels, field contents,
/// clipboard bytes, credential tokens, observation paths or arbitrary errors.
struct ControlExecutionDiagnostic: Codable, Sendable, Equatable {
    enum Operation: String, Codable, Sendable {
        case doctor, apps, windows, snapshot, screenshot, menus, act, click, edit, key, type, paste, scroll, menu
    }
    let operation: Operation?
    let applicationBundleID: String?
    let macOSVersion: String
    let mechanism: String
    let dispatchedUnits: Int
}

/// Fixed provider labels and supported effort only; no arbitrary model names.
struct AgentLatencyDiagnostic: Codable, Sendable, Equatable {
    var model: String = AgentRuntimeSettings.model
    let effort: AgentReasoningEffort?
    var warm: Bool?
}

struct DiagnosticRecord: Codable, Sendable {
    var schemaVersion = 2
    let timestamp: Date
    let elapsedMilliseconds: Int
    let sequence: UInt64
    let context: DiagnosticContext
    let subsystem: DiagnosticSubsystem
    let event: String // Only static call-site literals or TraceEvent.rawValue.
    let details: DiagnosticDetails
    let failure: TraceFailure?
}

struct DiagnosticComponentSnapshot: Codable, Sendable {
    let observedAt: Date
    let context: DiagnosticContext
    let details: DiagnosticDetails
    let event: String
}

struct DiagnosticHealth: Codable, Sendable {
    var droppedRecords = 0
    var droppedContentBytes = 0
    var encodingFailures = 0
    var writeFailures = 0
    var rotationFailures = 0
    var exportFailures = 0
    var omissions = 0
}

struct DiagnosticBuild: Codable, Sendable, Equatable {
    let version: String
    let bundleID: String
    let imageUUID: String?
    let osVersion: String

    static func current() -> Self {
        var imageUUID: String?
        if let header = _dyld_get_image_header(0), header.pointee.magic == MH_MAGIC_64 {
            let base = UnsafeRawPointer(header)
            let full = base.load(as: mach_header_64.self)
            var offset = MemoryLayout<mach_header_64>.size
            let end = offset + Int(full.sizeofcmds)
            for _ in 0..<full.ncmds {
                guard offset + MemoryLayout<load_command>.size <= end else { break }
                let command = base.advanced(by: offset).load(as: load_command.self)
                guard command.cmdsize >= MemoryLayout<load_command>.size,
                      offset + Int(command.cmdsize) <= end else { break }
                if command.cmd == LC_UUID, command.cmdsize >= MemoryLayout<uuid_command>.size {
                    imageUUID = UUID(uuid: base.advanced(by: offset).load(as: uuid_command.self).uuid).uuidString
                    break
                }
                offset += Int(command.cmdsize)
            }
        }
        return .init(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                     bundleID: Bundle.main.bundleIdentifier ?? "unknown", imageUUID: imageUUID,
                     osVersion: ProcessInfo.processInfo.operatingSystemVersionString)
    }
}

struct DiagnosticSnapshot: Codable, Sendable {
    var schemaVersion = 2
    let launchID: UUID
    let generatedAt: Date
    let writerHeartbeat: Date
    let mainActorHeartbeat: Date?
    let build: DiagnosticBuild
    let health: DiagnosticHealth
    let components: [String: DiagnosticComponentSnapshot]
    let capture: DiagnosticCaptureSummary?
}

struct DiagnosticCaptureSummary: Codable, Sendable {
    enum State: String, Codable, Sendable { case capturing, finalizing, complete, incomplete }
    let id: UUID
    var state: State
    let startedAt: Date
    let expiresAt: Date
    var endedAt: Date?
    var bytes = 0
    var droppedBytes = 0
    var reason: String? // Fixed collection reason, never arbitrary error text.
}

struct DiagnosticArtifact: Codable, Sendable {
    let id: String
    let kind: String
    let file: String
    let context: DiagnosticContext
    var committedBytes = 0
    var contexts: [DiagnosticContext]?
    var contextsTruncated: Bool?
    var complete = false
    var frameOffset: Int?
    var frameCount: Int?
    var gap = false
}

struct DiagnosticCaptureManifest: Codable, Sendable {
    var schemaVersion = 2
    let launchID: UUID
    var capture: DiagnosticCaptureSummary
    var artifacts: [DiagnosticArtifact] = []
}

struct DiagnosticLimits: Sendable {
    var records = 2_048
    var backlogBytes = 4 * 1_024 * 1_024
    var segmentBytes = 1_024 * 1_024
    var metadataBytes = 16 * 1_024 * 1_024
    var metadataAge: TimeInterval = 7 * 24 * 3_600
    var ledgerSegmentBytes = 1_024 * 1_024
    var ledgerBytes = 32 * 1_024 * 1_024
    var ledgerAge: TimeInterval = 90 * 24 * 3_600
    var captureBytes = 64 * 1_024 * 1_024
    // Automatic bounded rollover, not a user-facing capture window.
    var captureSeconds: TimeInterval = 60 * 60
    var contentBytes = 256 * 1_024 * 1_024
    var contentAge: TimeInterval = 24 * 3_600
}

/// App-only classified metadata. Raw stacks, paths and exception prose stay in .ips files.
struct DiagnosticCrashEvidence: Encodable, Sendable {
    struct Report: Encodable, Sendable {
        let timestamp: String?
        let imageUUID: String?
        let exception: String?
        let readable: Bool
    }
    let scanned: Bool
    let reports: [Report]
    static func collect(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports")) -> Self {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return .init(scanned: false, reports: []) }
        // Older installs wrote reports under the previous executable name.
        let executableNames = ["Oko", "MacVoiceCompanion"]
        let selected = files.filter { file in
            file.pathExtension == "ips" && executableNames.contains { file.lastPathComponent.hasPrefix($0 + "-") }
        }
        // macOS uses <executable>-<date>.ips. Sort by the date suffix across names.
        .sorted { $0.lastPathComponent.drop(while: { $0 != "-" }) >
                  $1.lastPathComponent.drop(while: { $0 != "-" }) }.prefix(5)
        let reports = selected.map { file -> Report in
            guard let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  properties.isRegularFile == true, properties.isSymbolicLink != true,
                  let handle = try? FileHandle(forReadingFrom: file) else {
                return .init(timestamp: nil, imageUUID: nil, exception: nil, readable: false)
            }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 2 * 1_024 * 1_024) else {
                return .init(timestamp: nil, imageUUID: nil, exception: nil, readable: false)
            }
            let pieces = data.split(separator: 10, maxSplits: 1).map(Data.init)
            let header = pieces.first.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let body = pieces.count == 2 ? (try? JSONSerialization.jsonObject(with: pieces[1]) as? [String: Any]) : header
            guard let body else { return .init(timestamp: nil, imageUUID: nil, exception: nil, readable: false) }
            let bundle = (body["bundleInfo"] as? [String: Any])?["CFBundleIdentifier"] as? String
            guard bundle.map({ $0 == "dev.macvoicecompanion.prototype" }) ??
                    executableNames.contains(body["procName"] as? String ?? "") else {
                return .init(timestamp: nil, imageUUID: nil, exception: nil, readable: false)
            }
            let images = body["usedImages"] as? [[String: Any]] ?? []
            let image = images.first { executableNames.contains($0["name"] as? String ?? "") }
            let imageUUID = (image?["uuid"] as? String).flatMap(UUID.init(uuidString:))?.uuidString
            let type = (body["exception"] as? [String: Any])?["type"] as? String
            let exception = type.flatMap { ["EXC_BAD_ACCESS", "EXC_CRASH", "EXC_RESOURCE", "EXC_GUARD", "EXC_BREAKPOINT", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC"].contains($0) ? $0 : nil }
            let time = header?["timestamp"] as? String
            let timestamp = time.flatMap { ISO8601DateFormatter().date(from: $0) }.map { ISO8601DateFormatter().string(from: $0) }
            return .init(timestamp: timestamp, imageUUID: imageUUID, exception: exception, readable: true)
        }
        return .init(scanned: true, reports: reports)
    }
}
