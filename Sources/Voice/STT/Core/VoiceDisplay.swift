import Foundation

enum VoicePhase: Equatable, Sendable {
    case idle
    case demo
    case preparing
    case listening
    case finalizing
    case ready
    case failed
}

enum VoiceFailureCategory: Equatable, Sendable {
    case microphonePermission, microphoneInput, transcription, localTranscription

    var guidance: String {
        switch self {
        case .microphonePermission: "Allow microphone access in System Settings"
        case .microphoneInput: "Check the selected input device and try again"
        case .transcription: "Check your connection or retry transcription"
        case .localTranscription: "Check the local model setup or retry transcription"
        }
    }

    static func forFailure(_ reason: TraceFailure) -> Self {
        switch reason {
        case .localModelMissing, .localModelLoad, .localInference, .localTimeout, .localBacklog: .localTranscription
        case .microphoneDenied: .microphonePermission
        case .microphoneUnavailable, .microphoneNoSamples, .microphoneNoSignal,
             .microphoneInterrupted, .microphoneOverloaded, .microphoneTimeout,
             .microphoneStartupFailed, .recordingLimit: .microphoneInput
        default: .transcription
        }
    }
}

struct VoiceDisplay: Equatable, Sendable {
    var phase: VoicePhase = .idle
    var transcript = ""
    var warning: String?
    var failureCategory: VoiceFailureCategory?
    var elapsed: TimeInterval = 0
    var provisional = false
    var signalLevel: Float = 0
    var microphoneActive = false
    var streaming = false

    var title: String {
        switch phase {
        case .idle: "Ready"
        case .demo: "Pill preview"
        case .preparing: "Preparing voice"
        case .listening: "Listening"
        case .finalizing: "Transcribing"
        case .ready: "Transcript ready"
        case .failed: "Voice unavailable"
        }
    }

    var subtitle: String {
        switch phase {
        case .idle: "Hold shortcut to speak"
        case .demo: "No microphone active"
        case .preparing: microphoneActive ? "Microphone active; preparing transcription" : "Checking microphone input"
        case .listening: "Release to finish"
        case .finalizing: "Microphone is off"
        case .ready: "Microphone is off"
        case .failed: "Microphone is off"
        }
    }

    var isVisible: Bool { phase != .idle }
}
