import Foundation

public enum IslandDisplayKind: Equatable, Sendable { case physicalNotch, notchless }
public enum IslandPresentation: Equatable, Sendable { case hidden, compact, attention, details }
public enum AgentActivityPhase: String, Equatable, Sendable, CaseIterable {
    case idle, preparing, listening, transcribing, connecting, working, awaitingInput, preparingSpeech, speaking, stopping, waiting, completed, interrupted, failed

    public var isActive: Bool {
        switch self {
        case .preparing, .listening, .transcribing, .connecting, .working, .awaitingInput, .preparingSpeech, .speaking, .stopping, .waiting: true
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
    public init(id: String, title: String, command: String = "") {
        self.id = id; self.title = title; self.command = command
    }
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
    public let work: [IslandWorkActivity]
    public let worked: String?
    public let canNavigate: Bool
    public let greeting: String
    public let speechFailure: String?
    public let speechNote: String?
    public let inputStatus: String?
    public let inputLevel: Float
    public let microphoneActive: Bool
    public let canStop: Bool
    public let queuedCount: Int
    public let diagnosticCaptureActive: Bool
    public let requestPrompt: IslandInteractionRequest?

    public init(id: String = "idle", revision: UInt64 = 0, phase: AgentActivityPhase = .idle,
                title: String = "Ready", detail: String = "", responsePreview: String = "",
                inputLevel: Float = 0, microphoneActive: Bool = false, canStop: Bool = false,
                queuedCount: Int = 0, diagnosticCaptureActive: Bool = false,
                responseText: String? = nil, request: String = "", work: [IslandWorkActivity] = [],
                worked: String? = nil, canNavigate: Bool = true,
                greeting: String = "Hi, how can I help you?", speechFailure: String? = nil, speechNote: String? = nil, inputStatus: String? = nil,
                requestPrompt: IslandInteractionRequest? = nil) {
        self.id = id; self.revision = revision; self.phase = phase
        self.title = String(title.prefix(100)); self.detail = String(detail.prefix(240))
        self.responsePreview = String(responsePreview.prefix(240))
        self.responseText = responseText ?? responsePreview
        self.request = String(request.prefix(240)); self.work = Array(work.prefix(2))
        self.worked = worked; self.canNavigate = canNavigate; self.greeting = greeting
        self.speechFailure = speechFailure; self.speechNote = speechNote; self.inputStatus = inputStatus
        self.inputLevel = inputLevel.isFinite ? min(1, max(0, inputLevel)) : 0
        self.microphoneActive = microphoneActive; self.canStop = canStop
        self.queuedCount = max(0, queuedCount); self.diagnosticCaptureActive = diagnosticCaptureActive
        self.requestPrompt = requestPrompt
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
    public init(id: String, interactionID: String, title: String, detail: String, severity: IslandNotificationSeverity) {
        self.id = id; self.interactionID = interactionID
        self.title = String(title.prefix(100)); self.detail = String(detail.prefix(160)); self.severity = severity
    }
}
public enum IslandPermissionChoice: Equatable, Sendable { case notNow, thisChat, always }
public struct IslandInteractionRequest: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    public let count: Int
    public let blocking: Bool
    public init(id: String, title: String, detail: String, count: Int = 1, blocking: Bool = true) {
        self.id = String(id.prefix(128)); self.title = String(title.prefix(100))
        self.detail = String(detail.prefix(1000)); self.count = max(1, count); self.blocking = blocking
    }
}
public enum IslandHostAction: Equatable, Sendable {
    case openConversation, stop, newConversation, settings, permissionDetails
    case permissionDecision(requestID: String, choice: IslandPermissionChoice)
}

public struct IslandViewState: Equatable, Sendable {
    public var displayKind: IslandDisplayKind
    public var presentation: IslandPresentation
    public var snapshot = IslandActivitySnapshot()
    public var attention: IslandNotification?
    public var queuedNotifications: [IslandNotification] = []
    public var hovered = false
    public var generation: UInt64 = 0
    public var attentionToken: UInt64?
    public var dwellToken: UInt64?
    public var exitToken: UInt64?
    public init(displayKind: IslandDisplayKind) {
        self.displayKind = displayKind
        self.presentation = displayKind == .physicalNotch ? .compact : .hidden
    }
    public var defaultPresentation: IslandPresentation {
        displayKind == .physicalNotch || snapshot.phase.isActive || snapshot.diagnosticCaptureActive ? .compact : .hidden
    }
}
