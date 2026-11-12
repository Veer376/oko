import Foundation

extension Notification.Name {
    static let companionCodexAccountChanged = Self("companionCodexAccountChanged")
}

/// Read account metadata in its own short-lived Codex app-server process.
/// The active conversation may run a custom model provider, have an in-flight
/// turn, or retire its worker. None of those should change ChatGPT sign-in.
/// Uses the SAME isolated CODEX_HOME, never the desktop CLI credential home.
@MainActor
enum CodexAccountReader {
    static func identity(settings: CodexRuntimeSettings = .standard) async throws -> CodexAccountSnapshot {
        try await withClient(settings: settings) { try await $0.accountIdentity() }
    }

    static func setupIdentity(settings: CodexRuntimeSettings = .standard) async throws -> CodexAccountSnapshot {
        try await withClient(settings: settings) { client in
            let account = try await client.accountSnapshot()
            guard account.authType == "chatgpt" else { throw CodexAgentError.turnFailed("Connect a ChatGPT account to continue.") }
            if let balance = account.credits.flatMap(Double.init), balance <= 0,
               let exhausted = [account.primary, account.secondary].compactMap({ $0 }).first(where: {
                   $0.usedPercent >= 100 && ($0.resetsAt.map { $0 > Date() } ?? true)
               }) {
                let reset = exhausted.resetsAt.map { " Try again " + $0.formatted(date: .abbreviated, time: .shortened) + "." } ?? " Try again after it resets."
                throw CodexAgentError.turnFailed("Your Codex usage limit has been reached." + reset)
            }
            guard !(try await client.listModels()).isEmpty else { throw CodexAgentError.turnFailed("No Codex models are available for this account.") }
            return account
        }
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
        do {
            let value = try await operation(client)
            await client.close()
            return value
        } catch {
            await client.close()
            throw error
        }
    }
}

/// Display-only metadata from Companion's isolated Codex app-server.
/// Credentials remain with Codex; the desktop CLI's auth.json is never read.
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

    var connected: Bool { authType != nil }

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
