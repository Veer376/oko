import Foundation

/// Retry only transport failures before any response event has been delivered.
/// Backoff is bounded; each network attempt retains the transport's own timeout.
struct ModelRetryPolicy: Sendable {
    var delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(8), .seconds(8)]
    var window: Duration = .seconds(45)
    static let disabled = Self(delays: [])

    func next(error: Error, retries: Int, elapsed: Duration, responseStarted: Bool) -> ModelRetry? {
        guard !responseStarted, delays.indices.contains(retries) else { return nil }
        let code: Int
        if case ModelError.transport(let value) = error { code = value }
        else if let error = error as? URLError { code = error.code.rawValue }
        else { return nil }
        let transient: Set<Int> = [URLError.notConnectedToInternet.rawValue, URLError.networkConnectionLost.rawValue,
            URLError.timedOut.rawValue, URLError.cannotFindHost.rawValue, URLError.cannotConnectToHost.rawValue,
            URLError.dnsLookupFailed.rawValue]
        let delay = delays[retries]
        guard transient.contains(code), delay >= .zero, elapsed + delay < window else { return nil }
        let parts = delay.components
        return .init(attempt: retries + 1, delayMS: Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000), code: code)
    }
}

struct ModelRetry: Sendable, Equatable {
    let attempt: Int
    let delayMS: Int
    let code: Int
}
