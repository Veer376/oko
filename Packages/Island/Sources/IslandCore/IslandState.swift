import Foundation

public enum IslandDisplayKind: Equatable, Sendable { case physicalNotch, notchless }
public enum IslandPresentation: Equatable, Sendable { case hidden, compact, attention, details }
public enum AgentActivityPhase: String, Equatable, Sendable, CaseIterable {
    case idle, preparing, preparingMicrophone, listening, transcribing, connecting, working, awaitingInput, preparingSpeech, speaking, stopping, waiting, completed, interrupted, failed

    public var isActive: Bool {
        switch self {
        case .preparing, .preparingMicrophone, .listening, .transcribing, .connecting, .working, .awaitingInput, .preparingSpeech, .speaking, .stopping, .waiting: true
        default: false
        }
    }
}

/// A display projection, never a second owner of microphone, speech or agent work.
/// Revision is monotonic across interactions. The host invalidates stale producers
/// before publishing; the reducer also rejects delayed snapshots and notifications.
public struct IslandWorkActivity: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let command: String
    public let symbol: String
    public let status: String
    public init(id: String, title: String, command: String = "", symbol: String = "gearshape", status: String = "inProgress") {
        self.id = id; self.title = title; self.command = command; self.symbol = symbol; self.status = status
    }
}

/// One turn's grouped tool activity in the notch timeline: live while working,
/// collapsed and inspectable once streaming starts or the turn ends.
public struct IslandActivityBlock: Equatable, Sendable, Identifiable {
    public enum Status: String, Equatable, Sendable {
        case working, completed, failed, interrupted
    }
    public let id: String
    public let status: Status
    public let items: [IslandWorkActivity]
    public let activeTitle: String?
    public let settledTitle: String?
    /// Optional header icon symbol while `.working` (defaults to `SignatureIcon.Name.thinking`).
    public let activeSymbol: String?
    public init(id: String, status: Status, items: [IslandWorkActivity] = [],
                activeTitle: String? = nil, settledTitle: String? = nil,
                activeSymbol: String? = nil) {
        self.id = id; self.status = status; self.items = items
        self.activeTitle = activeTitle; self.settledTitle = settledTitle
        self.activeSymbol = activeSymbol
    }
}

/// A right-justified echo of a desktop action the user completed in response to `wait_for`.
/// An automated event echoed in the conversation. `desktop` is something the user did
/// (a matched `wait_for` step), shown on the user's side; `command` is a background command
/// that ended, shown on Oko's side.
public struct IslandUserAction: Equatable, Sendable {
    public enum Origin: Equatable, Sendable { case desktop, command }
    public let verb: String
    public let target: String?
    public let appName: String?
    public let origin: Origin
    public init(verb: String, target: String? = nil, appName: String? = nil, origin: Origin = .desktop) {
        self.verb = verb; self.target = target; self.appName = appName; self.origin = origin
    }
}

/// Reference to a canvas kept open after a turn (`keep: true`) so the user can refocus it.
public struct IslandCanvasRef: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public init(id: String, title: String) {
        self.id = id; self.title = title
    }
}

/// The readable answer keeps its original request and message identity even
/// when a later attempt fails before it can produce an answer of its own.
public struct IslandResponse: Equatable, Sendable, Identifiable {
    public let id: String
    public let requestID: String
    public let request: String
    public let text: String
    public let canSpeak: Bool

    public init(id: String, requestID: String, request: String, text: String, canSpeak: Bool = true) {
        self.id = id; self.requestID = requestID; self.request = request; self.text = text
        self.canSpeak = canSpeak
    }
}

/// Text an answer carries for the field the user was typing in, with what the host did with it.
/// It is plain text, shown as written and never spoken.
public struct IslandDraft: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case inserted, unconfirmed, failed

        public var symbol: String {
            switch self {
            case .inserted: "checkmark.circle"
            case .unconfirmed: "exclamationmark.triangle"
            case .failed: "exclamationmark.circle"
            }
        }
    }
    public let text: String
    /// The host's outcome, for example "Inserted in Mail". Nil when the host did nothing.
    public let status: String?
    public let outcome: Outcome?
    public init(text: String, status: String? = nil, outcome: Outcome? = nil) {
        self.text = text; self.status = status; self.outcome = outcome
    }
}

/// Read-only conversation rows. IDs come from the host's submitted timeline.
public struct IslandMessage: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable { case user, assistant, notice, failure, activity, userAction }
    public let id: String
    public let kind: Kind
    public let text: String
    public var detail: String?
    public var canSpeak: Bool
    public var status: IslandMessageStatus?
    public var draft: IslandDraft?
    public var activity: IslandActivityBlock?
    public var userAction: IslandUserAction?
    public var keptCanvases: [IslandCanvasRef]
    public init(id: String, kind: Kind, text: String, detail: String? = nil, canSpeak: Bool = false,
                status: IslandMessageStatus? = nil, draft: IslandDraft? = nil, activity: IslandActivityBlock? = nil,
                userAction: IslandUserAction? = nil, keptCanvases: [IslandCanvasRef] = []) {
        self.id = id; self.kind = kind; self.text = text; self.detail = detail; self.canSpeak = canSpeak
        self.status = status; self.draft = draft; self.activity = activity
        self.userAction = userAction; self.keptCanvases = keptCanvases
    }
}

/// A presentation deadline, independent of the canonical transport state.
public struct IslandMessageStatus: Equatable, Sendable {
    public enum Indicator: Equatable, Sendable {
        /// Plain text label.
        case text
        /// Pending clock — queued locally, not yet sent to the model.
        case pending
        /// Single tick — accepted / delivered to the runtime.
        case delivered
        /// Double tick — recorded / ingested in the active turn.
        case ingested
    }
    public let text: String
    public let indicator: Indicator
    public let expiresAt: Date?
    public init(text: String, indicator: Indicator = .text, expiresAt: Date? = nil) {
        self.text = text; self.indicator = indicator; self.expiresAt = expiresAt
    }
    public func isVisible(at date: Date) -> Bool { expiresAt.map { date < $0 } ?? true }
}

public struct IslandActivitySnapshot: Equatable, Sendable {
    public let id: String
    public let revision: UInt64
    public let phase: AgentActivityPhase
    public let title: String
    public let detail: String
    public let responsePreview: String
    public let responseText: String
    public let request: String
    public let requestID: String
    public let response: IslandResponse?
    public let work: [IslandWorkActivity]
    public let worked: String?
    public let canNavigate: Bool
    public let greeting: String
    public let speechFailure: String?
    public let speechNote: String?
    public let inputStatus: String?
    public let inputLevel: Float
    public let microphoneActive: Bool
    public let playbackActive: Bool
    public let elapsed: TimeInterval
    public let canStop: Bool
    public let queuedCount: Int
    public let diagnosticCaptureActive: Bool
    public let requestPrompt: IslandInteractionRequest?
    public let requestReceipt: IslandMessage?
    public let conversationID: String
    public let messages: [IslandMessage]
    /// The answer's own first line, or empty. The host leaves it empty while the
    /// conversation panel is open or the line can still change.
    public let answerLine: String
    /// Active ```oko stage or desktop action driving the compact right wing.
    public let stageActivity: IslandWorkActivity?

    public init(id: String = "idle", revision: UInt64 = 0, phase: AgentActivityPhase = .idle,
                title: String = "Ready", detail: String = "", responsePreview: String = "",
                inputLevel: Float = 0, microphoneActive: Bool = false, canStop: Bool = false,
                queuedCount: Int = 0, diagnosticCaptureActive: Bool = false,
                responseText: String? = nil, request: String = "", work: [IslandWorkActivity] = [],
                worked: String? = nil, canNavigate: Bool = true,
                greeting: String = "Hi, how can I help you?", speechFailure: String? = nil, speechNote: String? = nil, inputStatus: String? = nil,
                requestPrompt: IslandInteractionRequest? = nil, requestID: String? = nil,
                response: IslandResponse? = nil, playbackActive: Bool? = nil, elapsed: TimeInterval = 0,
                conversationID: String? = nil, messages: [IslandMessage] = [], requestReceipt: IslandMessage? = nil,
                answerLine: String = "", stageActivity: IslandWorkActivity? = nil) {
        self.id = id; self.revision = revision; self.phase = phase
        self.title = String(title.prefix(100)); self.detail = String(detail.prefix(240))
        self.responsePreview = String(responsePreview.prefix(240))
        let text = response?.text ?? responseText ?? responsePreview
        self.responseText = text
        self.request = request; self.requestID = requestID ?? id
        self.response = response ?? (text.isEmpty ? nil : .init(id: "\(id):response", requestID: requestID ?? id, request: request, text: text))
        self.work = Array(work.prefix(2))
        self.worked = worked; self.canNavigate = canNavigate; self.greeting = greeting
        self.speechFailure = speechFailure; self.speechNote = speechNote; self.inputStatus = inputStatus
        self.inputLevel = inputLevel.isFinite ? min(1, max(0, inputLevel)) : 0
        self.microphoneActive = microphoneActive; self.playbackActive = playbackActive ?? (phase == .speaking)
        self.elapsed = elapsed.isFinite ? max(0, elapsed) : 0
        self.canStop = canStop
        self.queuedCount = max(0, queuedCount); self.diagnosticCaptureActive = diagnosticCaptureActive
        self.requestPrompt = requestPrompt
        self.requestReceipt = requestReceipt
        self.conversationID = conversationID ?? id
        self.messages = messages
        self.answerLine = String(answerLine.prefix(IslandAnswerLine.maximumLength))
        self.stageActivity = stageActivity
    }

    /// Internal finalization retains the draft presentation but has no visible
    /// "Transcribing" cue. Capture indication follows microphoneActive instead.
    public var isVoiceDraft: Bool { [.preparing, .preparingMicrophone, .listening, .transcribing].contains(phase) }

    public var lastAnswer: IslandMessage? {
        messages.last { $0.kind == .assistant && !$0.text.isEmpty }
            ?? response.map { .init(id: $0.id, kind: .assistant, text: $0.text, canSpeak: $0.canSpeak) }
    }
}

public enum IslandNotificationSeverity: Int, Equatable, Sendable {
    case progress, completion, failure
}
public struct IslandNotification: Equatable, Identifiable, Sendable {
    public let id: String
    public let interactionID: String
    public let title: String
    public let detail: String
    public let severity: IslandNotificationSeverity
    public let indicator: IslandCueIndicator
    public let requiresAttention: Bool
    public let warns: Bool
    public let requestID: String?
    public let duration: Duration?
    public init(id: String, interactionID: String, title: String, detail: String, severity: IslandNotificationSeverity,
                indicator: IslandCueIndicator? = nil, requiresAttention: Bool = false, warns: Bool = false,
                requestID: String? = nil, duration: Duration? = nil) {
        self.id = id; self.interactionID = interactionID
        self.title = String(title.prefix(100)); self.detail = String(detail.prefix(160)); self.severity = severity
        self.requiresAttention = requiresAttention
        self.warns = warns
        self.requestID = requestID
        self.duration = duration
        self.indicator = indicator ?? {
            switch severity {
            case .progress: .symbol("info.circle")
            case .completion: .symbol("text.bubble")
            case .failure: .symbol("exclamationmark.circle.fill")
            }
        }()
    }
}

/// A single header projection is shared by compact wings and the expanded
/// top band. Rendering never decides which competing event owns those slots.
public enum IslandCueIndicator: Equatable, Sendable {
    case symbol(String)
    case application(bundleID: String, processID: Int32, launchedAt: String)
    case wake

    public var fallbackSymbol: String {
        switch self {
        case .symbol(let name): name
        case .application: "arrow.down"
        case .wake: ""
        }
    }
}

public struct IslandHeaderCue: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    public let indicator: IslandCueIndicator
    public let severity: IslandNotificationSeverity
    public let requiresAttention: Bool
    public let warns: Bool

    public init(id: String, title: String, detail: String = "", indicator: IslandCueIndicator,
                severity: IslandNotificationSeverity = .progress, requiresAttention: Bool = false, warns: Bool = false) {
        self.id = id; self.title = title; self.detail = detail; self.indicator = indicator; self.severity = severity
        self.requiresAttention = requiresAttention
        self.warns = warns
    }
}
/// Ongoing activity has the canonical interaction's lifetime, independent of
/// notification expiry. Views may animate its symbol without owning work state.
public enum IslandLiveActivityKind: Hashable, Sendable {
    case preparingMicrophone, working, tool, attention, waitingForUser, listening, speaking, stopping, voiceSetup
}
public struct IslandLiveActivity: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let symbol: String
    public let kind: IslandLiveActivityKind
    public var requiresAttention: Bool { kind == .attention }

    public init(id: String, title: String, symbol: String, kind: IslandLiveActivityKind) {
        self.id = id; self.title = title; self.symbol = symbol; self.kind = kind
    }

    /// A setup question the person put away: Oko waits for them to come back to it.
    public static let finishSetup = IslandLiveActivity(id: "setup:later", title: "Finish setup",
                                                       symbol: "wait.cursor", kind: .waitingForUser)
}

public enum IslandPermissionChoice: Equatable, Sendable { case notNow, thisChat, always }
public struct IslandInteractionRequest: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case access, question

        public var symbol: String { self == .access ? "lock.shield" : "questionmark.bubble" }
    }
    public let id: String
    public let title: String
    public let detail: String
    public let count: Int
    public let blocking: Bool
    public let kind: Kind
    public init(id: String, title: String, detail: String, count: Int = 1, blocking: Bool = true, kind: Kind = .access) {
        self.id = String(id.prefix(128)); self.title = String(title.prefix(100))
        self.detail = String(detail.prefix(1000)); self.count = max(1, count); self.blocking = blocking
        self.kind = kind
    }
}
public enum IslandHostAction: Equatable, Sendable {
    case openConversation, stop, newConversation, settings, permissionDetails
    case addContext, history, clearNotchCommand
    case permissionDecision(requestID: String, choice: IslandPermissionChoice)
    case copyResponse(messageID: String), speakResponse(messageID: String)
    case copyDraft(messageID: String)
    case focusCanvas(id: String)
}

/// Who holds the notch while setup runs.
///
///   none                 the everyday rules
///   required             setup asks a question in its card; the card stays open until
///                        the person puts it away (`setupPutAway`). Then it folds into
///                        the notch showing “Finish setup”, peeks on hover, and comes back
///                        on a click or ⌃Space, or when setup moves to or from a wait.
///   waiting(activity)    setup waits on something outside its card (the voice download,
///                        the browser, System Settings): the card explains itself, folds
///                        into the notch showing `activity`, and opens again on hover or
///                        when setup changes to `required`. A press without the pointer
///                        keeps it open until it is put away or the pointer arrives.
public enum IslandSetupMode: Equatable, Sendable {
    case none, required
    case waiting(IslandLiveActivity)

    /// What setup is waiting for, while it waits.
    public var waitingActivity: IslandLiveActivity? {
        if case .waiting(let activity) = self { activity } else { nil }
    }
    var isWaiting: Bool { waitingActivity != nil }
}

public struct IslandViewState: Equatable, Sendable {
    public var displayKind: IslandDisplayKind
    public var presentation: IslandPresentation
    public var snapshot = IslandActivitySnapshot()
    public var attention: IslandNotification?
    public var queuedNotifications: [IslandNotification] = []
    // Bounded replay protection lives with notification ownership, not in views.
    var seenNotificationIDs: [String] = []
    public var hovered = false
    public var pinnedByShortcut = false
    public var generation: UInt64 = 0
    public var attentionToken: UInt64?
    public var dwellToken: UInt64?
    public var exitToken: UInt64?
    public var setupMode: IslandSetupMode = .none
    public var setupToken: UInt64?
    /// The person put the setup question away. Only `.required` sets it; a mode change clears it.
    public var setupPutAway = false
    /// The answer line now shown under the compact notch. The reducer owns its lifetime.
    public var answerLine: String?
    public var answerLineToken: UInt64?
    // Only an interaction seen at work may show a line, and only once.
    var answerLineArmed = false
    var answerLineSpent = false
    public init(displayKind: IslandDisplayKind) {
        self.displayKind = displayKind
        self.presentation = displayKind == .physicalNotch ? .compact : .hidden
    }
    public var defaultPresentation: IslandPresentation {
        if (setupMode == .required && !setupPutAway) || (setupMode.isWaiting && setupToken != nil) { return .details }
        return setupFolds || displayKind == .physicalNotch || headerCue != nil || liveActivity != nil
            || compactAnswerLine != nil ? .compact : .hidden
    }

    /// Setup is folded into the notch: it waits on something, or its question was put away.
    public var setupFolds: Bool { setupMode.isWaiting || setupPutAway }

    /// The line a compact surface draws. Setup owns the shell while it runs.
    public var compactAnswerLine: String? { setupMode == .none ? answerLine : nil }

    /// A notification temporarily occupies the header. Its expiry never owns
    /// the lifetime of capture, playback, work or unresolved host requests.
    public var headerCue: IslandHeaderCue? {
        guard !setupFolds, let attention else { return nil }
        return .init(id: attention.id, title: attention.title, detail: attention.detail,
                     indicator: attention.indicator, severity: attention.severity,
                     requiresAttention: attention.requiresAttention, warns: attention.warns)
    }

    /// What setup waits for, else what the turn is doing, else a put-away setup question:
    /// a shortcut held while the question is put away still reads as listening.
    public var liveActivity: IslandLiveActivity? {
        setupMode.waitingActivity ?? turnActivity ?? (setupPutAway ? .finishSetup : nil)
    }

    private var turnActivity: IslandLiveActivity? {
        if snapshot.microphoneActive {
            return .init(id: "\(snapshot.id):listening", title: "Listening", symbol: "waveform", kind: .listening)
        }
        if snapshot.phase == .stopping {
            return .init(id: "\(snapshot.id):stopping", title: "Stopping", symbol: "stop.circle", kind: .stopping)
        }
        if let request = snapshot.requestPrompt {
            return .init(id: "\(snapshot.id):request:\(request.id)",
                         title: request.title.isEmpty ? "Input needed" : request.title,
                         symbol: snapshot.work.last?.symbol ?? "lock.shield", kind: .attention)
        }
        if snapshot.phase == .awaitingInput {
            return .init(id: "\(snapshot.id):awaiting-input", title: "Input needed", symbol: "lock.shield", kind: .attention)
        }
        if let stage = snapshot.stageActivity {
            if stage.symbol == "wait.cursor" {
                return .init(id: stage.id, title: stage.title, symbol: stage.symbol, kind: .waitingForUser)
            }
            if stage.symbol == "speaker.wave.2" {
                return .init(id: stage.id, title: stage.title, symbol: stage.symbol, kind: .speaking)
            }
            return .init(id: stage.id, title: stage.title, symbol: stage.symbol, kind: .tool)
        }
        if snapshot.playbackActive {
            return .init(id: "\(snapshot.id):speaking", title: "Speaking", symbol: "speaker.wave.2", kind: .speaking)
        }
        switch snapshot.phase {
        case .preparingMicrophone:
            return .init(id: "\(snapshot.id):microphone-preparing", title: "Preparing microphone", symbol: "circle.dotted", kind: .preparingMicrophone)
        case .preparing, .transcribing:
            return .init(id: "\(snapshot.id):working", title: "Working", symbol: "circle.dotted", kind: .working)
        case .working, .connecting:
            if let work = snapshot.work.last {
                return .init(id: work.id, title: work.title, symbol: work.symbol, kind: .tool)
            }
            return .init(id: "\(snapshot.id):working", title: snapshot.phase == .connecting ? "Connecting" : "Working",
                         symbol: "circle.dotted", kind: .working)
        case .preparingSpeech:
            return .init(id: "\(snapshot.id):preparing-speech", title: "Preparing speech", symbol: "circle.dotted", kind: .working)
        default:
            return nil
        }
    }
}
