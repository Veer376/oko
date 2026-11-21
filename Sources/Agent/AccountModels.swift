import Foundation

/// Display-only metadata shared by the account feature.
struct AccountSnapshot: Sendable, Equatable {
    let email: String?
    let authType: String?
    let requiresOpenAIAuth: Bool
    let fetchedAt: Date
    var summary: ChatGPTAccountSummary

    var connected: Bool { authType != nil }

    init(summary: ChatGPTAccountSummary, fetchedAt: Date = Date()) {
        self.summary = summary
        self.fetchedAt = fetchedAt
        email = summary.email
        authType = summary.signedIn && !summary.signingIn ? "chatgpt" : nil
        requiresOpenAIAuth = !summary.permitsInference
    }
}

extension JSONValue {
    var double: Double? {
        switch self {
        case .number(let value): value
        case .integer(let value): Double(value)
        default: nil
        }
    }
    var int: Int? {
        switch self {
        case .integer(let value): value
        case .number(let value) where value.isFinite && value >= Double(Int.min) && value <= Double(Int.max): Int(value)
        default: nil
        }
    }
}
