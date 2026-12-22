import Foundation

/// A company whose models Oko reaches with the person's own API key: what Oko calls it, the
/// file its key is kept in, and how a key is checked. Each member is declared beside its
/// provider; `all` is the one list Settings and the first start read, in their order.
struct KeyedProvider: Sendable, Identifiable {
    enum KeyCheck: Equatable, Sendable { case accepted, rejected, unknown }

    static let all: [KeyedProvider] = [.claude, .openAI]

    let id: String
    let name: String
    /// Who receives the key and sends the bill.
    let company: String
    let keyFile: String
    /// Where the person makes a key.
    let keyPage: URL
    /// The model the first start chooses: the lightest, for the quickest first answer.
    let starterModel: String
    /// Its models answer sooner than the other ways to give Oko a mind.
    var isFastest = false
    /// When Oko uses the key, for a company that can also be reached another way.
    var rule: String?
    let check: @Sendable (String) async -> KeyCheck

    /// Asks a free endpoint whether a key works. Anything but a clear yes or no is unknown:
    /// no network, a busy server, or a key that may not list models.
    static func verdict(_ url: URL, headers: [String: String], refused: Set<Int>,
                        session: URLSession = .shared) async -> KeyCheck {
        var request = URLRequest(url: url, timeoutInterval: 10)
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        guard let (_, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return .unknown }
        return http.statusCode == 200 ? .accepted : refused.contains(http.statusCode) ? .rejected : .unknown
    }
}
