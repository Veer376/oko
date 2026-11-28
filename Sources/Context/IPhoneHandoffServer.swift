// File: IPhoneHandoffServer.swift
// Local LAN HTTP/1.1 receiver for iPhone Back Tap screenshot handoff over Bonjour.
// It runs only while the user has it switched on, and answers only callers on a local network.

import Foundation
import Network
import Security

/// Persisted connection configuration written to `~/.oko/handoff.json` (0600).
struct IPhoneHandoffConfig: Codable, Sendable, Equatable {
    let port: UInt16
    let bonjourHost: String
    let endpoint: String
    let healthEndpoint: String
    let token: String
    /// Whether Oko listens at all. A new installation starts off; the setup window turns it on.
    var enabled = true

    static let defaultPort: UInt16 = 48721
    static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".oko", isDirectory: true)
    static let defaultURL = defaultDirectory.appendingPathComponent("handoff.json")

    static func loadOrCreate(
        url: URL = defaultURL,
        port: UInt16 = defaultPort,
        hostName: String = ProcessInfo.processInfo.hostName
    ) -> IPhoneHandoffConfig {
        let normalizedHost = normalizeBonjourHost(hostName)
        let endpoint = "http://\(normalizedHost):\(port)/handoff/screenshot"
        let healthEndpoint = "http://\(normalizedHost):\(port)/handoff/health"

        //   no file yet ─────────────────────► new token, off
        //   file from before the switch existed ─► same token, on   (that Mac already has a phone set up)
        //   file with "enabled" ───────────────► same token, as saved
        var existingToken: String?
        var enabled = false
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(IPhoneHandoffConfig.self, from: data),
           decoded.token.count >= 16 {
            existingToken = decoded.token
            enabled = decoded.enabled
        }

        let token = existingToken ?? generateToken()
        let config = IPhoneHandoffConfig(
            port: port,
            bonjourHost: normalizedHost,
            endpoint: endpoint,
            healthEndpoint: healthEndpoint,
            token: token,
            enabled: enabled
        )
        persist(config, to: url)
        return config
    }

    static func normalizeBonjourHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "localhost" }
        if trimmed.hasSuffix(".local") { return trimmed }
        if trimmed.contains(".") { return trimmed }
        return trimmed + ".local"
    }

    /// Saves the switch and returns the settings with it applied.
    static func setEnabled(_ enabled: Bool, in config: IPhoneHandoffConfig, url: URL = defaultURL) -> IPhoneHandoffConfig {
        var next = config
        next.enabled = enabled
        persist(next, to: url)
        return next
    }

    static func regenerate(
        url: URL = defaultURL,
        port: UInt16 = defaultPort,
        hostName: String = ProcessInfo.processInfo.hostName,
        enabled: Bool = true
    ) -> IPhoneHandoffConfig {
        let normalizedHost = normalizeBonjourHost(hostName)
        let config = IPhoneHandoffConfig(
            port: port,
            bonjourHost: normalizedHost,
            endpoint: "http://\(normalizedHost):\(port)/handoff/screenshot",
            healthEndpoint: "http://\(normalizedHost):\(port)/handoff/health",
            token: generateToken(),
            enabled: enabled
        )
        persist(config, to: url)
        return config
    }

    static func generateToken(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    private static func persist(_ config: IPhoneHandoffConfig, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

extension IPhoneHandoffConfig {
    private enum CodingKeys: String, CodingKey { case port, bonjourHost, endpoint, healthEndpoint, token, enabled }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(port: try values.decode(UInt16.self, forKey: .port),
                  bonjourHost: try values.decode(String.self, forKey: .bonjourHost),
                  endpoint: try values.decode(String.self, forKey: .endpoint),
                  healthEndpoint: try values.decode(String.self, forKey: .healthEndpoint),
                  token: try values.decode(String.self, forKey: .token),
                  enabled: try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true)
    }
}

/// Pure HTTP/1.1 framing, auth, chunked decoding, and multipart extraction utilities.
enum IPhoneHandoffHTTP {
    /// Whether a caller's address is on a network next to this Mac, not out on the Internet.
    ///
    ///     192.168.1.20, 10.0.0.5, 172.20.10.2 (iPhone hotspot), 169.254.x.x ──► true    private IPv4
    ///     100.64.0.0 to 100.127.255.255 ───────────────────────────────────────► true    Tailscale
    ///     ::1, fe80::…, fd00::… ───────────────────────────────────────────────► true    this Mac, link-local, private IPv6
    ///     8.8.8.8, 2001:db8::1, a host name ───────────────────────────────────► false
    ///
    /// A Mac on IPv6 usually has an address the whole Internet can reach, so the listener checks every caller.
    static func isLocalPeer(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return isLocalIPv4(Array(address.rawValue))
        case .ipv6(let address):
            if let mapped = address.asIPv4 { return isLocalIPv4(Array(mapped.rawValue)) }
            let bytes = Array(address.rawValue)
            guard bytes.count == 16 else { return false }
            if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true } // ::1
            if bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80 { return true }                 // fe80::/10
            return bytes[0] & 0xfe == 0xfc                                                 // fc00::/7
        default: return false
        }
    }

    private static func isLocalIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        switch (bytes[0], bytes[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }

    static let maxHeaderBytes = 16 * 1024
    static let maxBodyBytes = 15 * 1024 * 1024

    struct RequestHead: Sendable, Equatable {
        let method: String
        let path: String
        let headers: [String: String]
        let bodyStartOffset: Int

        var normalizedPath: String {
            let withoutQuery = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path
            if withoutQuery.count > 1, withoutQuery.hasSuffix("/") {
                return String(withoutQuery.dropLast())
            }
            return withoutQuery
        }

        var queryItems: [String: String] {
            guard let components = URLComponents(string: "http://localhost" + path),
                  let items = components.queryItems else { return [:] }
            var result: [String: String] = [:]
            for item in items {
                result[item.name] = item.value ?? ""
            }
            return result
        }

        var contentLength: Int? {
            guard let raw = headers["content-length"]?.trimmingCharacters(in: .whitespaces) else { return nil }
            return Int(raw)
        }

        var isChunked: Bool {
            headers["transfer-encoding"]?.lowercased().contains("chunked") == true
        }

        var expectsContinue: Bool {
            headers["expect"]?.lowercased().contains("100-continue") == true
        }

        var contentType: String {
            headers["content-type"] ?? ""
        }

        var authToken: String? {
            if let token = headers["x-oko-token"]?.trimmingCharacters(in: .whitespaces), !token.isEmpty {
                return token
            }
            if let auth = headers["authorization"]?.trimmingCharacters(in: .whitespaces),
               auth.lowercased().hasPrefix("bearer ") {
                let token = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                return token.isEmpty ? nil : token
            }
            return nil
        }
    }

    enum HeadParseResult: Sendable, Equatable {
        case incomplete
        case parsed(RequestHead)
        case invalid(status: Int, code: String)
    }

    enum ChunkedDecodeResult: Sendable, Equatable {
        case incomplete
        case complete(Data)
        case payloadTooLarge
        case invalid
    }

    static func parseHead(_ buffer: Data) -> HeadParseResult {
        let crlfDelimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let lfDelimiter = Data([0x0A, 0x0A])

        let headerEnd: Int
        let bodyStart: Int
        if let range = buffer.range(of: crlfDelimiter) {
            headerEnd = range.lowerBound
            bodyStart = range.upperBound
        } else if let range = buffer.range(of: lfDelimiter) {
            headerEnd = range.lowerBound
            bodyStart = range.upperBound
        } else {
            if buffer.count > maxHeaderBytes {
                return .invalid(status: 431, code: "headers_too_large")
            }
            return .incomplete
        }

        guard headerEnd <= maxHeaderBytes else {
            return .invalid(status: 431, code: "headers_too_large")
        }

        guard let headerString = String(data: buffer.subdata(in: 0..<headerEnd), encoding: .utf8)
                ?? String(data: buffer.subdata(in: 0..<headerEnd), encoding: .isoLatin1) else {
            return .invalid(status: 400, code: "invalid_headers")
        }

        let lines = headerString
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first else {
            return .invalid(status: 400, code: "empty_request")
        }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return .invalid(status: 400, code: "malformed_request_line")
        }

        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            if let existing = headers[key] {
                headers[key] = existing + ", " + value
            } else {
                headers[key] = value
            }
        }

        if let rawLength = headers["content-length"]?.trimmingCharacters(in: .whitespaces) {
            guard let parsed = Int(rawLength), parsed >= 0 else {
                return .invalid(status: 400, code: "invalid_content_length")
            }
        }

        return .parsed(RequestHead(method: method, path: path, headers: headers, bodyStartOffset: bodyStart))
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    static func decodeChunkedBody(_ data: Data, maxBytes: Int = maxBodyBytes) -> ChunkedDecodeResult {
        var output = Data()
        var index = data.startIndex
        let end = data.endIndex
        let crlf = Data([0x0D, 0x0A])

        while true {
            guard let lineRange = data.range(of: crlf, in: index..<end) else {
                return .incomplete
            }
            guard let sizeLine = String(data: data.subdata(in: index..<lineRange.lowerBound), encoding: .ascii) else {
                return .invalid
            }
            let sizeToken = sizeLine.split(separator: ";", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard !sizeToken.isEmpty, let chunkSize = Int(sizeToken, radix: 16), chunkSize >= 0 else {
                return .invalid
            }

            index = lineRange.upperBound

            if chunkSize == 0 {
                // Terminal CRLF or trailers ending with CRLFCRLF.
                if end - index >= 2, data[index] == 0x0D, data[index + 1] == 0x0A {
                    return .complete(output)
                }
                let trailerEnd = Data([0x0D, 0x0A, 0x0D, 0x0A])
                if data.range(of: trailerEnd, in: index..<end) != nil {
                    return .complete(output)
                }
                return .incomplete
            }

            if output.count + chunkSize > maxBytes {
                return .payloadTooLarge
            }

            guard end - index >= chunkSize + 2 else {
                return .incomplete
            }

            output.append(data.subdata(in: index..<(index + chunkSize)))
            let afterChunk = index + chunkSize
            guard data[afterChunk] == 0x0D, data[afterChunk + 1] == 0x0A else {
                return .invalid
            }
            index = afterChunk + 2
        }
    }

    /// Extracts image bytes from either a raw image body or a `multipart/form-data` payload.
    static func extractImagePayload(body: Data, contentType: String) -> Data {
        guard contentType.lowercased().contains("multipart/form-data"),
              let boundary = parseMultipartBoundary(contentType) else {
            return body
        }
        let delimiter = Data(("--" + boundary).utf8)
        let crlfCrlf = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let lfLf = Data([0x0A, 0x0A])

        var searchStart = body.startIndex
        var fallbackPart: Data?

        while let boundaryRange = body.range(of: delimiter, in: searchStart..<body.endIndex) {
            var partStart = boundaryRange.upperBound
            if partStart + 2 <= body.endIndex,
               body[partStart] == UInt8(ascii: "-"),
               body[partStart + 1] == UInt8(ascii: "-") {
                break
            }
            if partStart + 2 <= body.endIndex, body[partStart] == 0x0D, body[partStart + 1] == 0x0A {
                partStart += 2
            } else if partStart + 1 <= body.endIndex, body[partStart] == 0x0A {
                partStart += 1
            }

            let nextBoundary = body.range(of: delimiter, in: partStart..<body.endIndex)
            let partEndRaw = nextBoundary?.lowerBound ?? body.endIndex
            var partEnd = partEndRaw
            if partEnd >= partStart + 2, body[partEnd - 2] == 0x0D, body[partEnd - 1] == 0x0A {
                partEnd -= 2
            } else if partEnd >= partStart + 1, body[partEnd - 1] == 0x0A {
                partEnd -= 1
            }

            if partStart < partEnd {
                let partData = body.subdata(in: partStart..<partEnd)
                let headerSplit = partData.range(of: crlfCrlf) ?? partData.range(of: lfLf)
                if let split = headerSplit {
                    let partHeaders = String(data: partData.subdata(in: 0..<split.lowerBound), encoding: .utf8)?.lowercased() ?? ""
                    let payload = partData.subdata(in: split.upperBound..<partData.endIndex)
                    if !payload.isEmpty {
                        if partHeaders.contains("content-type: image/") || partHeaders.contains("filename=") {
                            return payload
                        }
                        if fallbackPart == nil {
                            fallbackPart = payload
                        }
                    }
                }
            }

            guard let next = nextBoundary else { break }
            searchStart = next.lowerBound
        }

        return fallbackPart ?? body
    }

    static func parseMultipartBoundary(_ contentType: String) -> String? {
        for segment in contentType.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("boundary=") else { continue }
            var value = String(trimmed.dropFirst("boundary=".count)).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    static func buildJSONResponse(
        status: Int,
        reason: String,
        body: [String: Any],
        extraHeaders: [String: String] = [:]
    ) -> Data {
        let jsonData = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
        var lines = [
            "HTTP/1.1 \(status) \(reason)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(jsonData.count)",
            "Connection: close"
        ]
        for (key, value) in extraHeaders.sorted(by: { $0.key < $1.key }) {
            lines.append("\(key): \(value)")
        }
        var response = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        response.append(jsonData)
        return response
    }
}

enum IPhoneHandoffOutcome: Sendable, Equatable {
    case accepted
    case updatedExisting
    case invalidImage
    case busy
    case unavailable
}

/// Local LAN HTTP listener that receives iPhone screenshots and serves signed shortcut downloads.
final class IPhoneHandoffServer: @unchecked Sendable {
    typealias ScreenshotHandler = @Sendable (Data) async -> IPhoneHandoffOutcome
    typealias ShortcutDownloadHandler = @Sendable (String, String) async throws -> Data
    typealias ListeningStateHandler = @Sendable (Bool) -> Void

    private let configLock = NSLock()
    private var _config: IPhoneHandoffConfig
    var config: IPhoneHandoffConfig { configLock.withLock { _config } }

    private let queue = DispatchQueue(label: "dev.macvoicecompanion.iphone-handoff", qos: .userInitiated)
    private let onScreenshot: ScreenshotHandler
    private let onShortcutDownload: ShortcutDownloadHandler?
    private let onListeningStateChanged: ListeningStateHandler?
    private var listener: NWListener?
    private var activeSessions: [ObjectIdentifier: ConnectionSession] = [:]
    private var isStopped = true
    private var restartWorkItem: DispatchWorkItem?

    init(
        config: IPhoneHandoffConfig = .loadOrCreate(),
        onListeningStateChanged: ListeningStateHandler? = nil,
        onShortcutDownload: ShortcutDownloadHandler? = nil,
        onScreenshot: @escaping ScreenshotHandler
    ) {
        self._config = config
        self.onListeningStateChanged = onListeningStateChanged
        self.onShortcutDownload = onShortcutDownload
        self.onScreenshot = onScreenshot
    }

    func updateConfig(_ next: IPhoneHandoffConfig) {
        configLock.withLock { _config = next }
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = false
            self.startListenerLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            self.listener?.stateUpdateHandler = nil
            self.listener?.newConnectionHandler = nil
            self.listener?.cancel()
            self.listener = nil
            let sessions = Array(self.activeSessions.values)
            self.activeSessions.removeAll()
            sessions.forEach { $0.forceClose() }
            self.onListeningStateChanged?(false)
        }
    }

    private func startListenerLocked() {
        guard !isStopped else { return }
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil

        guard let nwPort = NWEndpoint.Port(rawValue: config.port) else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        do {
            let newListener = try NWListener(using: params, on: nwPort)
            newListener.service = NWListener.Service(
                name: Host.current().localizedName ?? "Oko",
                type: "_oko-handoff._tcp"
            )
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.onListeningStateChanged?(true)
                    DiagnosticStore.shared.emit(
                        "iphoneHandoffListening",
                        subsystem: .app,
                        details: .init(outcome: .started, code: Int(self.config.port))
                    )
                case .failed:
                    self.onListeningStateChanged?(false)
                    DiagnosticStore.shared.emit(
                        "iphoneHandoffListenerFailed",
                        subsystem: .app,
                        details: .init(outcome: .failed, code: Int(self.config.port))
                    )
                    self.scheduleRestartLocked()
                case .cancelled:
                    self.onListeningStateChanged?(false)
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                guard let self, !self.isStopped else {
                    connection.cancel()
                    return
                }
                guard IPhoneHandoffHTTP.isLocalPeer(connection.endpoint) else {
                    connection.cancel()
                    DiagnosticStore.shared.emit("iphoneHandoffRejected", subsystem: .app,
                                                details: .init(outcome: .rejected, code: 403))
                    return
                }
                let activeConfig = self.config
                let session = ConnectionSession(
                    connection: connection,
                    queue: self.queue,
                    expectedToken: activeConfig.token,
                    defaultEndpoint: activeConfig.endpoint,
                    port: activeConfig.port,
                    onShortcutDownload: self.onShortcutDownload,
                    onScreenshot: self.onScreenshot
                )
                let id = ObjectIdentifier(session)
                self.activeSessions[id] = session
                session.onClose = { [weak self] in
                    self?.activeSessions.removeValue(forKey: id)
                }
                session.start()
            }
            listener = newListener
            newListener.start(queue: queue)
        } catch {
            DiagnosticStore.shared.emit(
                "iphoneHandoffListenerFailed",
                subsystem: .app,
                details: .init(outcome: .failed, code: Int(config.port))
            )
            scheduleRestartLocked()
        }
    }

    private func scheduleRestartLocked() {
        guard !isStopped else { return }
        restartWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.startListenerLocked()
        }
        restartWorkItem = work
        queue.asyncAfter(deadline: .now() + 2.0, execute: work)
    }
}

private final class ConnectionSession: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let expectedToken: String
    private let defaultEndpoint: String
    private let port: UInt16
    private let onShortcutDownload: IPhoneHandoffServer.ShortcutDownloadHandler?
    private let onScreenshot: IPhoneHandoffServer.ScreenshotHandler

    private var buffer = Data()
    var onClose: (() -> Void)?
    private var parsedHead: IPhoneHandoffHTTP.RequestHead?
    private var sentContinue = false
    private var finished = false
    private var timeoutWork: DispatchWorkItem?

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        expectedToken: String,
        defaultEndpoint: String,
        port: UInt16,
        onShortcutDownload: IPhoneHandoffServer.ShortcutDownloadHandler?,
        onScreenshot: @escaping IPhoneHandoffServer.ScreenshotHandler
    ) {
        self.connection = connection
        self.queue = queue
        self.expectedToken = expectedToken
        self.defaultEndpoint = defaultEndpoint
        self.port = port
        self.onShortcutDownload = onShortcutDownload
        self.onScreenshot = onScreenshot
    }

    func start() {
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, !self.finished else { return }
            self.sendAndClose(status: 408, reason: "Request Timeout", body: ["ok": false, "error": "timeout"])
        }
        timeoutWork = timeout
        queue.asyncAfter(deadline: .now() + 12.0, execute: timeout)

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receiveNext()
            case .failed, .cancelled:
                self.cleanup()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receiveNext() {
        guard !finished else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self, !self.finished else { return }
            if let content, !content.isEmpty {
                self.buffer.append(content)
            }
            if error != nil {
                self.cleanup()
                return
            }
            self.processBuffer(eof: isComplete)
        }
    }

    private func processBuffer(eof: Bool) {
        if parsedHead == nil {
            switch IPhoneHandoffHTTP.parseHead(buffer) {
            case .incomplete:
                if eof {
                    sendAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "incomplete_headers"])
                } else {
                    receiveNext()
                }
                return
            case .invalid(let status, let code):
                sendAndClose(status: status, reason: reasonPhrase(for: status), body: ["ok": false, "error": code])
                return
            case .parsed(let head):
                parsedHead = head
                if !validateHeadBeforeBody(head) {
                    return
                }
                if head.expectsContinue && !sentContinue {
                    sentContinue = true
                    let continueBytes = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)
                    connection.send(content: continueBytes, completion: .contentProcessed { _ in })
                }
            }
        }

        guard let head = parsedHead else { return }

        if head.normalizedPath == "/handoff/health" {
            sendAndClose(
                status: 200,
                reason: "OK",
                body: ["ok": true, "app": "Oko", "port": Int(port)]
            )
            return
        }

        if head.normalizedPath == "/handoff/shortcut" {
            handleShortcutDownload(head: head)
            return
        }

        let bodySlice = buffer.subdata(in: head.bodyStartOffset..<buffer.count)

        if head.isChunked {
            switch IPhoneHandoffHTTP.decodeChunkedBody(bodySlice, maxBytes: IPhoneHandoffHTTP.maxBodyBytes) {
            case .incomplete:
                if eof {
                    sendAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "incomplete_chunked_body"])
                } else {
                    receiveNext()
                }
            case .payloadTooLarge:
                sendAndClose(status: 413, reason: "Payload Too Large", body: ["ok": false, "error": "payload_too_large"])
            case .invalid:
                sendAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "invalid_chunked_body"])
            case .complete(let decoded):
                handleCompletedBody(decoded, head: head)
            }
            return
        }

        if let expectedLength = head.contentLength {
            if bodySlice.count >= expectedLength {
                let exactBody = bodySlice.subdata(in: 0..<expectedLength)
                handleCompletedBody(exactBody, head: head)
            } else if eof {
                sendAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "truncated_body"])
            } else {
                receiveNext()
            }
            return
        }

        // Neither Content-Length nor chunked: read until EOF up to maxBodyBytes.
        if bodySlice.count > IPhoneHandoffHTTP.maxBodyBytes {
            sendAndClose(status: 413, reason: "Payload Too Large", body: ["ok": false, "error": "payload_too_large"])
            return
        }
        if eof {
            handleCompletedBody(bodySlice, head: head)
        } else {
            receiveNext()
        }
    }

    private func validateHeadBeforeBody(_ head: IPhoneHandoffHTTP.RequestHead) -> Bool {
        let path = head.normalizedPath
        if path == "/handoff/health" {
            if head.method == "GET" || head.method == "HEAD" {
                return true
            }
            sendAndClose(
                status: 405,
                reason: "Method Not Allowed",
                body: ["ok": false, "error": "method_not_allowed"],
                extraHeaders: ["Allow": "GET"]
            )
            return false
        }

        if path == "/handoff/shortcut" {
            guard head.method == "GET" else {
                sendAndClose(
                    status: 405,
                    reason: "Method Not Allowed",
                    body: ["ok": false, "error": "method_not_allowed"],
                    extraHeaders: ["Allow": "GET"]
                )
                return false
            }
            let provided = head.authToken ?? head.queryItems["token"]
            guard let provided, IPhoneHandoffHTTP.constantTimeEquals(provided, expectedToken) else {
                sendAndClose(status: 401, reason: "Unauthorized", body: ["ok": false, "error": "unauthorized"])
                return false
            }
            return true
        }

        guard path == "/handoff/screenshot" else {
            sendAndClose(status: 404, reason: "Not Found", body: ["ok": false, "error": "not_found"])
            return false
        }

        guard head.method == "POST" else {
            sendAndClose(
                status: 405,
                reason: "Method Not Allowed",
                body: ["ok": false, "error": "method_not_allowed"],
                extraHeaders: ["Allow": "POST"]
            )
            return false
        }

        guard let providedToken = head.authToken,
              IPhoneHandoffHTTP.constantTimeEquals(providedToken, expectedToken) else {
            DiagnosticStore.shared.emit(
                "iphoneHandoffRejected",
                subsystem: .app,
                details: .init(outcome: .rejected, code: 401)
            )
            sendAndClose(status: 401, reason: "Unauthorized", body: ["ok": false, "error": "unauthorized"])
            return false
        }

        if let length = head.contentLength {
            if length > IPhoneHandoffHTTP.maxBodyBytes {
                sendAndClose(status: 413, reason: "Payload Too Large", body: ["ok": false, "error": "payload_too_large"])
                return false
            }
            if length == 0 {
                sendAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "empty_body"])
                return false
            }
        }

        return true
    }

    private func handleShortcutDownload(head: IPhoneHandoffHTTP.RequestHead) {
        guard let downloader = onShortcutDownload else {
            sendAndClose(status: 503, reason: "Service Unavailable", body: ["ok": false, "error": "shortcut_export_unavailable"])
            return
        }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil

        let requestedEndpoint = head.queryItems["endpoint"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetEndpoint: String
        if let requestedEndpoint, requestedEndpoint.hasPrefix("http://") || requestedEndpoint.hasPrefix("https://") {
            targetEndpoint = requestedEndpoint
        } else if let hostHeader = head.headers["host"]?.trimmingCharacters(in: .whitespacesAndNewlines), !hostHeader.isEmpty {
            targetEndpoint = "http://\(hostHeader)/handoff/screenshot"
        } else {
            targetEndpoint = defaultEndpoint
        }
        let token = expectedToken

        Task { [weak self] in
            do {
                let shortcutData = try await downloader(targetEndpoint, token)
                guard let self else { return }
                self.queue.async {
                    let headers = [
                        "HTTP/1.1 200 OK",
                        "Content-Type: application/octet-stream",
                        "Content-Disposition: attachment; filename=\"Ask Oko.shortcut\"",
                        "Content-Length: \(shortcutData.count)",
                        "Cache-Control: no-store",
                        "Connection: close"
                    ].joined(separator: "\r\n") + "\r\n\r\n"
                    var packet = Data(headers.utf8)
                    packet.append(shortcutData)
                    self.connection.send(content: packet, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
                        self?.cleanup()
                    })
                }
            } catch {
                guard let self else { return }
                self.queue.async {
                    self.sendResponseAndClose(status: 500, reason: "Internal Server Error", body: ["ok": false, "error": "shortcut_signing_failed"])
                }
            }
        }
    }

    private func handleCompletedBody(_ rawBody: Data, head: IPhoneHandoffHTTP.RequestHead) {
        let payload = IPhoneHandoffHTTP.extractImagePayload(body: rawBody, contentType: head.contentType)
        guard !payload.isEmpty else {
            sendAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "empty_body"])
            return
        }

        // Prevent further reads while handling.
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil

        let handler = onScreenshot
        Task { [weak self] in
            let outcome = await handler(payload)
            guard let self else { return }
            self.queue.async {
                self.finishWithOutcome(outcome, byteCount: payload.count)
            }
        }
    }

    private func finishWithOutcome(_ outcome: IPhoneHandoffOutcome, byteCount: Int) {
        switch outcome {
        case .accepted:
            DiagnosticStore.shared.emit(
                "iphoneHandoffAccepted",
                subsystem: .app,
                details: .init(outcome: .completed, code: 200, byteCount: byteCount)
            )
            sendResponseAndClose(status: 200, reason: "OK", body: ["ok": true, "status": "listening"])
        case .updatedExisting:
            DiagnosticStore.shared.emit(
                "iphoneHandoffUpdated",
                subsystem: .app,
                details: .init(outcome: .completed, code: 200, byteCount: byteCount)
            )
            sendResponseAndClose(status: 200, reason: "OK", body: ["ok": true, "status": "updated"])
        case .invalidImage:
            DiagnosticStore.shared.emit(
                "iphoneHandoffRejected",
                subsystem: .app,
                details: .init(outcome: .rejected, code: 400, byteCount: byteCount)
            )
            sendResponseAndClose(status: 400, reason: "Bad Request", body: ["ok": false, "error": "invalid_image"])
        case .busy:
            DiagnosticStore.shared.emit(
                "iphoneHandoffRejected",
                subsystem: .app,
                details: .init(outcome: .rejected, code: 409, byteCount: byteCount)
            )
            sendResponseAndClose(status: 409, reason: "Conflict", body: ["ok": false, "error": "recording_in_progress"])
        case .unavailable:
            DiagnosticStore.shared.emit(
                "iphoneHandoffRejected",
                subsystem: .app,
                details: .init(outcome: .rejected, code: 503, byteCount: byteCount)
            )
            sendResponseAndClose(status: 503, reason: "Service Unavailable", body: ["ok": false, "error": "oko_not_ready"])
        }
    }

    private func sendAndClose(
        status: Int,
        reason: String,
        body: [String: Any],
        extraHeaders: [String: String] = [:]
    ) {
        guard !finished else { return }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        sendResponseAndClose(status: status, reason: reason, body: body, extraHeaders: extraHeaders)
    }

    func forceClose() {
        cleanup()
    }

    private func sendResponseAndClose(
        status: Int,
        reason: String,
        body: [String: Any],
        extraHeaders: [String: String] = [:]
    ) {
        let data = IPhoneHandoffHTTP.buildJSONResponse(status: status, reason: reason, body: body, extraHeaders: extraHeaders)
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cleanup()
        })
    }

    private func cleanup() {
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        let close = onClose
        onClose = nil
        close?()
    }

    private func reasonPhrase(for status: Int) -> String {
        switch status {
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 409: "Conflict"
        case 413: "Payload Too Large"
        case 431: "Request Header Fields Too Large"
        case 503: "Service Unavailable"
        default: "Error"
        }
    }
}
