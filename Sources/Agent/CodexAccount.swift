import Foundation

extension Notification.Name {
    static let codexAccountChanged = Self("okoCodexAccountChanged")
}

/// Read account metadata in its own short-lived Codex app-server process.
/// The active conversation may have an in-flight
/// turn, or retire its worker. None of those should change ChatGPT sign-in.
/// Uses the SAME isolated CODEX_HOME, never the desktop CLI credential home.
@MainActor
enum CodexAccountReader {
    static func identity(settings: CodexRuntimeSettings = .standard) async throws -> CodexAccountSnapshot {
        try await withClient(settings: settings) { try await $0.accountIdentity() }
    }

    static func snapshot(settings: CodexRuntimeSettings = .standard) async throws -> CodexAccountSnapshot {
        try await withClient(settings: settings) { try await $0.accountSnapshot() }
    }

    private static func withClient(
        settings: CodexRuntimeSettings,
        _ operation: (CodexClient) async throws -> CodexAccountSnapshot
    ) async throws -> CodexAccountSnapshot {
        // A freshly initialized app-server emits account/updated, even when
        // the account has not changed. Never echo a read into another refresh.
        let client = CodexClient(settings: settings, diagnostics: nil,
                                 emitsAccountChangeNotifications: false)
        return try await withTaskCancellationHandler {
            do {
                let value = try await operation(client)
                await client.close()
                try Task.checkCancellation()
                return value
            } catch { await client.close(); throw error }
        } onCancel: { Task { await client.close() } }
    }
}

/// Display-only metadata shared by the account feature. Native account payloads
/// are translated here; the harness supplies its own typed summary.
struct CodexAccountSnapshot: Sendable, Equatable {
    struct Window: Sendable, Equatable {
        let usedPercent: Double
        let durationMinutes: Int?
        let resetsAt: Date?

        init?(_ value: CodexJSON) {
            guard let percentage = value["usedPercent"].double, percentage.isFinite else { return nil }
            usedPercent = min(100, max(0, percentage))
            durationMinutes = value["windowDurationMins"].int
            resetsAt = value["resetsAt"].double.map(Date.init(timeIntervalSince1970:))
        }

        var title: String {
            guard let durationMinutes else { return "Usage window" }
            if durationMinutes % 1_440 == 0 { return "\(durationMinutes / 1_440)-day window" }
            if durationMinutes % 60 == 0 { return "\(durationMinutes / 60)-hour window" }
            return "\(durationMinutes)-minute window"
        }
    }

    let email: String?
    let authType: String?
    let plan: String?
    let requiresOpenAIAuth: Bool
    let primary: Window?
    let secondary: Window?
    let credits: String?
    let lifetimeTokens: Int?
    let dailyBucketCount: Int?
    let usageWarning: String?
    let fetchedAt: Date
    var harness: ChatGPTAccountSummary? = nil

    var connected: Bool { authType != nil }

    init(harness: ChatGPTAccountSummary, fetchedAt: Date = Date()) {
        self.harness = harness; self.fetchedAt = fetchedAt
        email = harness.email; authType = harness.signedIn && !harness.signingIn ? "chatgpt" : nil
        requiresOpenAIAuth = !harness.permitsInference; plan = nil; primary = nil; secondary = nil
        credits = nil; lifetimeTokens = nil; dailyBucketCount = nil; usageWarning = nil
    }

    init(account: CodexJSON, limits: CodexJSON?, usage: CodexJSON?,
         usageWarning: String? = nil, fetchedAt: Date = Date()) {
        let identity = account["account"]
        authType = identity["type"].string
        email = identity["email"].string
        requiresOpenAIAuth = account["requiresOpenaiAuth"] == .bool(true)
        let activeLimits: CodexJSON = {
            guard let limits else { return .null }
            let named = limits["rateLimitsByLimitId"]["codex"]
            return named == .null ? limits["rateLimits"] : named
        }()
        plan = identity["planType"].string ?? activeLimits["planType"].string
        primary = Window(activeLimits["primary"])
        secondary = Window(activeLimits["secondary"])
        let credit = activeLimits["credits"]
        credits = credit["unlimited"] == .bool(true) ? "Unlimited" : credit["balance"].string
        lifetimeTokens = usage?["summary"]["lifetimeTokens"].int
        if let buckets = usage?["dailyUsageBuckets"], case .array(let entries) = buckets {
            dailyBucketCount = entries.count
        } else {
            dailyBucketCount = nil
        }
        self.usageWarning = usageWarning
        self.fetchedAt = fetchedAt
    }
}

extension CodexJSON {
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
