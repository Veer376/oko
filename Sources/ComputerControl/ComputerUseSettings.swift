import Foundation

/// Per-submission availability. Application grants own the native access scope.
struct ComputerControlPolicy: Codable, Equatable, Sendable {
    var enabled = true
}

enum ComputerUseFailure: Error, Equatable, LocalizedError {
    case unavailable, invalidResponse, timedOut, retired, cleanupUnconfirmed
    var errorDescription: String? {
        switch self {
        case .cleanupUnconfirmed:
            return "Computer-use cleanup is unconfirmed. Ordinary chat remains available; do not replay input."
        case .unavailable:
            return "Computer use is unavailable. Check the bundled driver and macOS permissions."
        case .invalidResponse:
            return "Computer use returned an invalid response. Do not replay uncertain input."
        case .timedOut:
            return "Computer-use request timed out."
        case .retired:
            return "This computer-use turn has ended. Start a fresh request with fresh observations."
        }
    }
}
