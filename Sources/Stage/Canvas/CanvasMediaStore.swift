import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import PDFKit
import Security
import UniformTypeIdentifiers

/// Session-scoped media broker for Oko's canvas web view.
///
/// `WKWebView` stays strictly zero-egress (blackhole proxy + `img-src oko-canvas:`). When a DSL
/// statement references a local file, active screen snapshot, or provenance-approved `https://`
/// image/SVG, `CanvasMediaRewriter` calls `register(rawSource:crop:)` synchronously to mint an
/// opaque `oko-canvas://app/media/<32-hex>` URL and kick off background loading without stalling
/// voice-beat pacing. `CanvasAppFiles` then awaits `load(token:)` asynchronously on demand.
@MainActor
final class CanvasMediaStore {
    nonisolated static let maxLocalFileBytes = 50 * 1024 * 1024
    nonisolated static let maxRemoteBytes = 10 * 1024 * 1024
    nonisolated static let maxCacheBytes = 50 * 1024 * 1024
    nonisolated static let maxPixelSide = 20_000
    nonisolated static let maxTotalPixels = 100_000_000
    nonisolated static let maxRenderedEdge = 2400
    nonisolated static let maxRedirects = 5

    struct MediaPayload: Sendable {
        let data: Data
        let mimeType: String
    }

    struct CropRect: Hashable, Sendable {
        let x: Double
        let y: Double
        let w: Double
        let h: Double

        init?(array: [Double]) {
            guard array.count == 4 else { return nil }
            let x = array[0], y = array[1], w = array[2], h = array[3]
            guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
            guard x >= 0, y >= 0, x < 1, y < 1, w > 0, h > 0,
                  x + w <= 1.0001, y + h <= 1.0001 else { return nil }
            self.x = max(0, min(1, x))
            self.y = max(0, min(1, y))
            self.w = max(0, min(1 - self.x, w))
            self.h = max(0, min(1 - self.y, h))
            guard self.w > 0, self.h > 0 else { return nil }
        }
    }

    enum MediaSource: Hashable, Sendable {
        case localFile(path: String, pdfPage: Int?)
        case remoteHTTPS(URL)
        case screenSnapshot(id: String?)
    }

    enum Failure: Error, Equatable, Sendable {
        case unknownToken
        case unauthorizedRemoteURL
        case forbiddenLocalPath
        case nonRegularFile
        case fileTooLarge
        case unreadableFile
        case invalidRemoteURL
        case blockedRemoteIP
        case tooManyRedirects
        case remoteTooLarge
        case httpError(Int)
        case unsupportedMediaType
        case imageBomb
        case decodeFailed
        case encryptedPDF
        case invalidPDFPage
        case missingSnapshot
        case staleGeneration
    }

    struct LocalPathPolicy: Sendable {
        let carveOutRoots: [URL]
        let allowedRoots: [URL]
        let deniedRoots: [URL]

        static func standard(extraAllowedRoots: [URL] = []) -> LocalPathPolicy {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let canon: (URL) -> URL = { $0.resolvingSymlinksInPath().standardizedFileURL }

            let carveOuts: [URL] = [
                canon(AgentRuntimeSettings.standard.scratch),
                canon(URL(fileURLWithPath: "/tmp", isDirectory: true)),
                canon(FileManager.default.temporaryDirectory),
            ] + extraAllowedRoots.map(canon)

            let allowedNames = ["Desktop", "Downloads", "Pictures", "Documents", "Projects"]
            let allowed = allowedNames.map { canon(home.appendingPathComponent($0, isDirectory: true)) }

            let denied: [URL] = [
                canon(home.appendingPathComponent("Library", isDirectory: true)),
                canon(home.appendingPathComponent("Library/Keychains", isDirectory: true)),
                canon(URL(fileURLWithPath: "/System", isDirectory: true)),
                canon(URL(fileURLWithPath: "/etc", isDirectory: true)),
                canon(URL(fileURLWithPath: "/private/etc", isDirectory: true)),
                canon(URL(fileURLWithPath: "/var", isDirectory: true)),
            ]

            return LocalPathPolicy(carveOutRoots: carveOuts, allowedRoots: allowed, deniedRoots: denied)
        }

        func isAllowed(_ resolvedURL: URL) -> Bool {
            let candidate = resolvedURL.resolvingSymlinksInPath().standardizedFileURL
            let comps = candidate.pathComponents

            // Always reject sensitive filenames regardless of location.
            let nameLower = candidate.lastPathComponent.lowercased()
            if nameLower.hasPrefix(".env") || nameLower.hasSuffix(".pem") || nameLower.hasSuffix(".key")
                || nameLower.contains("credentials") || nameLower.contains("secret") {
                return false
            }

            // Explicit Oko storage & temp carve-outs (e.g. ~/.oko/scratch) are evaluated before
            // dotdir/Library/var denies, while still rejecting hidden entries *below* the carve-out root.
            // Use the most specific matching carve-out so nested roots (e.g. a .oko/scratch inside tmp)
            // evaluate hidden components relative to the nested carve-out rather than a broader ancestor.
            if let carveOut = carveOutRoots
                .filter({ Self.isWithin(candidate: comps, root: $0.pathComponents) })
                .max(by: { $0.pathComponents.count < $1.pathComponents.count }) {
                let relative = comps.dropFirst(carveOut.pathComponents.count)
                return !relative.contains(where: { $0.hasPrefix(".") && $0 != "." && $0 != ".." })
            }

            // Block dotfiles and dotdirs (e.g. .ssh, .aws, .gnupg, .config).
            if comps.contains(where: { $0.hasPrefix(".") && $0 != "." && $0 != ".." }) {
                return false
            }

            // Block denied roots (~/Library, /System, /etc, /private/etc, /var).
            if deniedRoots.contains(where: { Self.isWithin(candidate: comps, root: $0.pathComponents) }) {
                return false
            }

            return allowedRoots.contains(where: { Self.isWithin(candidate: comps, root: $0.pathComponents) })
        }

        private static func isWithin(candidate: [String], root: [String]) -> Bool {
            guard candidate.count >= root.count else { return false }
            return zip(candidate, root).allSatisfy(==)
        }
    }

    private struct CacheKey: Hashable {
        let source: MediaSource
        let crop: CropRect?
    }

    private struct MediaDescriptor {
        let source: MediaSource
        let crop: CropRect?
        let generation: UInt64
    }

    typealias SnapshotPathProvider = @Sendable (String?) async -> URL?

    private let pathPolicy: LocalPathPolicy
    private let snapshotPathProvider: SnapshotPathProvider?
    private let remoteFetcher: @Sendable (URL) async throws -> Data

    private var generation: UInt64 = 1
    private var allowedRemoteURLs: Set<String> = []
    private var descriptors: [String: MediaDescriptor] = [:]
    private var keyToToken: [CacheKey: String] = [:]
    private var byteCache: [String: MediaPayload] = [:]
    private var lruOrder: [String] = []
    private var cachedBytes = 0
    private var inFlight: [String: Task<MediaPayload, Error>] = [:]

    init(
        pathPolicy: LocalPathPolicy = .standard(),
        snapshotPathProvider: SnapshotPathProvider? = nil,
        remoteFetcher: (@Sendable (URL) async throws -> Data)? = nil
    ) {
        self.pathPolicy = pathPolicy
        self.snapshotPathProvider = snapshotPathProvider
        self.remoteFetcher = remoteFetcher ?? { url in
            try await HardenedRemoteFetcher.fetch(url: url)
        }
    }

    // MARK: - Provenance Allowlist

    func allowRemoteURL(_ url: URL) {
        guard let normalized = Self.canonicalHTTPSString(url) else { return }
        allowedRemoteURLs.insert(normalized)
    }

    /// Extracts `https://` URLs from trusted user prompts or tool outputs and registers them for
    /// this session so `CanvasMediaRewriter` can serve them without allowing arbitrary egress.
    func allowRemoteURLs(from text: String) {
        guard text.contains("https://") || text.contains("HTTPS://") else { return }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            guard let url = match.url else { continue }
            allowRemoteURL(url)
        }
    }

    func isRemoteURLAllowed(_ url: URL) -> Bool {
        guard let normalized = Self.canonicalHTTPSString(url) else { return false }
        return allowedRemoteURLs.contains(normalized)
    }

    // MARK: - Registration & Async Loading

    /// Synchronously validates and registers a media source, returning an opaque
    /// `oko-canvas://app/media/<32-hex>` URL and starting background prefetch immediately.
    func register(rawSource: String, crop: [Double]? = nil) -> URL? {
        guard let source = parseSource(rawSource) else { return nil }
        let parsedCrop = crop.flatMap(CropRect.init(array:))

        if case .remoteHTTPS(let url) = source, !isRemoteURLAllowed(url) {
            return nil
        }
        if case .localFile(let path, _) = source {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            guard pathPolicy.isAllowed(resolved) else { return nil }
        }

        let key = CacheKey(source: source, crop: parsedCrop)
        if let existing = keyToToken[key] {
            return URL(string: "\(CanvasAppFiles.scheme)://app/media/\(existing)")
        }

        let token = Self.randomToken()
        let desc = MediaDescriptor(source: source, crop: parsedCrop, generation: generation)
        descriptors[token] = desc
        keyToToken[key] = token

        // Kick off background loading immediately so the asset is often warm before WebKit asks.
        _ = startOrReuseTask(token: token, descriptor: desc)
        return URL(string: "\(CanvasAppFiles.scheme)://app/media/\(token)")
    }

    func load(token: String) async throws -> MediaPayload {
        if let cached = byteCache[token] {
            touchLRU(token)
            return cached
        }
        guard let descriptor = descriptors[token] else {
            throw Failure.unknownToken
        }
        let task = startOrReuseTask(token: token, descriptor: descriptor)
        return try await task.value
    }

    func clear() {
        generation &+= 1
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        descriptors.removeAll()
        keyToToken.removeAll()
        byteCache.removeAll()
        lruOrder.removeAll()
        cachedBytes = 0
        allowedRemoteURLs.removeAll()
    }

    // MARK: - Internal Loading & Two-Tier LRU

    private func startOrReuseTask(token: String, descriptor: MediaDescriptor) -> Task<MediaPayload, Error> {
        if let existing = inFlight[token] { return existing }

        let policy = self.pathPolicy
        let snapshotProvider = self.snapshotPathProvider
        let fetcher = self.remoteFetcher
        let expectedGen = descriptor.generation

        let worker = Task.detached(priority: .userInitiated) {
            try await Self.resolveAndProcess(
                descriptor: descriptor,
                pathPolicy: policy,
                snapshotProvider: snapshotProvider,
                remoteFetcher: fetcher
            )
        }

        let coordinating = Task<MediaPayload, Error> { @MainActor [weak self] in
            defer {
                if let self, self.generation == expectedGen {
                    self.inFlight[token] = nil
                }
            }
            let payload = try await worker.value
            guard let self, self.generation == expectedGen else {
                throw Failure.staleGeneration
            }
            self.storeInLRU(token: token, payload: payload)
            return payload
        }
        inFlight[token] = coordinating
        return coordinating
    }

    private func touchLRU(_ token: String) {
        if let idx = lruOrder.firstIndex(of: token) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(token)
    }

    private func storeInLRU(token: String, payload: MediaPayload) {
        guard payload.data.count <= Self.maxCacheBytes else { return }
        if let old = byteCache[token] {
            cachedBytes -= old.data.count
        }
        byteCache[token] = payload
        cachedBytes += payload.data.count
        touchLRU(token)

        while cachedBytes > Self.maxCacheBytes, !lruOrder.isEmpty {
            let victim = lruOrder.removeFirst()
            if victim == token {
                lruOrder.append(victim)
                break
            }
            if let removed = byteCache.removeValue(forKey: victim) {
                cachedBytes -= removed.data.count
            }
        }
    }

    // MARK: - Source Parsing

    private func parseSource(_ raw: String) -> MediaSource? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("screen:") {
            let suffix = String(trimmed.dropFirst("screen:".count))
            return .screenSnapshot(id: suffix.isEmpty ? nil : suffix)
        }

        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            switch scheme {
            case "https":
                guard url.host != nil else { return nil }
                return .remoteHTTPS(url)
            case "file":
                let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let page = Self.parsePageFragment(comps?.fragment)
                return .localFile(path: url.path, pdfPage: page)
            default:
                // Reject http://, data:, javascript:, ftp:, etc.
                return nil
            }
        }

        // Local filesystem path (~/... or /...)
        let expanded: String
        if trimmed.hasPrefix("~/") {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            expanded = home + String(trimmed.dropFirst(1))
        } else if trimmed.hasPrefix("/") {
            expanded = trimmed
        } else {
            return nil
        }

        // Only strip trailing `#page=N` if the literal path does not exist on disk.
        if FileManager.default.fileExists(atPath: expanded) {
            return .localFile(path: expanded, pdfPage: nil)
        }
        if let range = expanded.range(of: #"#page=(\d+)$"#, options: .regularExpression) {
            let basePath = String(expanded[..<range.lowerBound])
            let fragment = String(expanded[expanded.index(after: range.lowerBound)...])
            return .localFile(path: basePath, pdfPage: Self.parsePageFragment(fragment))
        }
        return .localFile(path: expanded, pdfPage: nil)
    }

    private static func parsePageFragment(_ fragment: String?) -> Int? {
        guard let fragment, fragment.lowercased().hasPrefix("page=") else { return nil }
        return Int(fragment.dropFirst(5))
    }

    private static func canonicalHTTPSString(_ url: URL) -> String? {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.scheme?.lowercased() == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        comps.scheme = "https"
        comps.host = host.lowercased()
        comps.fragment = nil
        return comps.url?.absoluteString
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Background Resolution & Processing

    private static func resolveAndProcess(
        descriptor: MediaDescriptor,
        pathPolicy: LocalPathPolicy,
        snapshotProvider: SnapshotPathProvider?,
        remoteFetcher: @Sendable (URL) async throws -> Data
    ) async throws -> MediaPayload {
        try Task.checkCancellation()

        switch descriptor.source {
        case .localFile(let path, let pdfPage):
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            guard pathPolicy.isAllowed(resolved) else { throw Failure.forbiddenLocalPath }
            let rawData = try readRegularFile(at: resolved.path, maxBytes: maxLocalFileBytes)
            return try processBytes(rawData, crop: descriptor.crop, pdfPage: pdfPage)

        case .screenSnapshot(let id):
            guard let snapshotProvider, let url = await snapshotProvider(id) else {
                throw Failure.missingSnapshot
            }
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            let rawData = try readRegularFile(at: resolved.path, maxBytes: maxLocalFileBytes)
            return try processBytes(rawData, crop: descriptor.crop, pdfPage: nil)

        case .remoteHTTPS(let url):
            let rawData = try await remoteFetcher(url)
            try Task.checkCancellation()
            return try processBytes(rawData, crop: descriptor.crop, pdfPage: nil)
        }
    }

    /// Opens a canonicalized path with `O_RDONLY | O_NOFOLLOW`, verifies `S_ISREG` and size ceiling,
    /// and reads directly from the descriptor to prevent FIFO hangs, OOM, and symlink TOCTOU.
    private static func readRegularFile(at path: String, maxBytes: Int) throws -> Data {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.unreadableFile }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else { throw Failure.unreadableFile }
        guard (st.st_mode & S_IFMT) == S_IFREG else { throw Failure.nonRegularFile }
        guard st.st_size >= 0, st.st_size <= Int64(maxBytes) else { throw Failure.fileTooLarge }

        let size = Int(st.st_size)
        guard size > 0 else { throw Failure.unreadableFile }
        var data = Data(count: size)
        let bytesRead = data.withUnsafeMutableBytes { buf -> Int in
            guard let base = buf.baseAddress else { return -1 }
            var total = 0
            while total < size {
                let n = read(fd, base.advanced(by: total), size - total)
                if n <= 0 { return total }
                total += n
            }
            return total
        }
        guard bytesRead == size else { throw Failure.unreadableFile }
        return data
    }

    // MARK: - Magic-Byte Sniffing & Transcoding

    enum SniffedFormat: Equatable {
        case png, jpeg, gif, webp, tiff, heic, bmp, pdf, svg
    }

    static func sniffFormat(_ data: Data) -> SniffedFormat? {
        guard data.count >= 4 else { return nil }
        let b = [UInt8](data.prefix(16))

        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47,
           b[4] == 0x0D, b[5] == 0x0A, b[6] == 0x1A, b[7] == 0x0A { return .png }
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return .jpeg }
        if b.count >= 6, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46, b[3] == 0x38,
           (b[4] == 0x37 || b[4] == 0x39), b[5] == 0x61 { return .gif }
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return .webp }
        if (b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0x00) ||
           (b[0] == 0x4D && b[1] == 0x4D && b[2] == 0x00 && b[3] == 0x2A) { return .tiff }
        if b[0] == 0x42, b[1] == 0x4D { return .bmp }
        if b.count >= 5, b[0] == 0x25, b[1] == 0x50, b[2] == 0x44, b[3] == 0x46, b[4] == 0x2D { return .pdf }
        if b.count >= 12, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1", "avif"].contains(brand) { return .heic }
        }
        if looksLikeSVG(data) { return .svg }
        return nil
    }

    /// Detects SVG payloads after skipping optional UTF-8 BOM, whitespace, `<?xml ...?>`, and XML comments.
    private static func looksLikeSVG(_ data: Data) -> Bool {
        let slice = data.prefix(4096)
        guard var text = String(data: slice, encoding: .utf8) else { return false }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        var idx = text.startIndex
        func skipWS() {
            while idx < text.endIndex, text[idx].isWhitespace {
                idx = text.index(after: idx)
            }
        }
        skipWS()
        if text[idx...].hasPrefix("<?xml"), let end = text[idx...].range(of: "?>") {
            idx = end.upperBound
            skipWS()
        }
        while text[idx...].hasPrefix("<!--"), let end = text[idx...].range(of: "-->") {
            idx = end.upperBound
            skipWS()
        }
        let head = text[idx...].prefix(5).lowercased()
        return head.hasPrefix("<svg") && (head.count == 4 || {
            let c = head[head.index(head.startIndex, offsetBy: 4)]
            return c.isWhitespace || c == ">" || c == "/"
        }())
    }

    private static func processBytes(_ rawData: Data, crop: CropRect?, pdfPage: Int?) throws -> MediaPayload {
        guard let format = sniffFormat(rawData) else {
            throw Failure.unsupportedMediaType
        }

        switch format {
        case .svg:
            // Crop is intentionally ignored on SVGs in v1.
            let clean = try CanvasSVGSanitizer.sanitize(rawData)
            return MediaPayload(data: clean, mimeType: "image/svg+xml")

        case .pdf:
            return try renderPDF(rawData, pageNumber: pdfPage ?? 1, crop: crop)

        case .png, .jpeg, .gif, .webp, .tiff, .heic, .bmp:
            return try processRaster(rawData, format: format, crop: crop)
        }
    }

    private static func processRaster(_ rawData: Data, format: SniffedFormat, crop: CropRect?) throws -> MediaPayload {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            throw Failure.decodeFailed
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else { throw Failure.decodeFailed }

        // Pre-check pixel dimensions before decoding to block decompression bombs.
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelW = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let pixelH = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard pixelW > 0, pixelH > 0,
              pixelW <= maxPixelSide, pixelH <= maxPixelSide,
              Int64(pixelW) * Int64(pixelH) <= Int64(maxTotalPixels) else {
            throw Failure.imageBomb
        }

        // Pass through already web-safe small rasters (including animated GIF/WebP) when no crop/transform needed.
        if crop == nil, orientation == 1, max(pixelW, pixelH) <= maxRenderedEdge {
            switch format {
            case .png: return MediaPayload(data: rawData, mimeType: "image/png")
            case .jpeg: return MediaPayload(data: rawData, mimeType: "image/jpeg")
            case .gif: return MediaPayload(data: rawData, mimeType: "image/gif")
            case .webp: return MediaPayload(data: rawData, mimeType: "image/webp")
            default: break
            }
        }

        let finalImage: CGImage
        if let crop {
            // Decode + EXIF-orient at full resolution first, then crop, then downsample if > 2400px.
            guard let oriented = createOrientedFullImage(source: source, maxEdge: max(pixelW, pixelH)) else {
                throw Failure.decodeFailed
            }
            let imgW = Double(oriented.width)
            let imgH = Double(oriented.height)
            let rect = CGRect(
                x: floor(crop.x * imgW),
                y: floor(crop.y * imgH),
                width: max(1, round(crop.w * imgW)),
                height: max(1, round(crop.h * imgH))
            ).intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))
            guard rect.width >= 1, rect.height >= 1, let cropped = oriented.cropping(to: rect) else {
                throw Failure.decodeFailed
            }
            finalImage = downsampleIfNeeded(cropped, maxEdge: maxRenderedEdge)
        } else {
            // Fast-path thumbnail decode directly to <= 2400px with EXIF transform to avoid peak RAM spikes.
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: min(maxRenderedEdge, max(pixelW, pixelH)),
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
                throw Failure.decodeFailed
            }
            finalImage = thumb
        }

        return try encodeCGImage(finalImage)
    }

    private static func createOrientedFullImage(source: CGImageSource, maxEdge: Int) -> CGImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
    }

    private static func downsampleIfNeeded(_ image: CGImage, maxEdge: Int) -> CGImage {
        let w = image.width, h = image.height
        let longest = max(w, h)
        guard longest > maxEdge else { return image }
        let scale = Double(maxEdge) / Double(longest)
        let newW = max(1, Int(round(Double(w) * scale)))
        let newH = max(1, Int(round(Double(h) * scale)))
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage() ?? image
    }

    private static func renderPDF(_ data: Data, pageNumber: Int, crop: CropRect?) throws -> MediaPayload {
        guard let doc = PDFDocument(data: data) else { throw Failure.decodeFailed }
        guard !doc.isLocked else { throw Failure.encryptedPDF }
        guard pageNumber >= 1, pageNumber <= doc.pageCount,
              let page = doc.page(at: pageNumber - 1) else {
            throw Failure.invalidPDFPage
        }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { throw Failure.decodeFailed }
        let scale = min(2.0, Double(maxRenderedEdge) / Double(max(bounds.width, bounds.height)))
        let w = max(1, Int(round(Double(bounds.width) * scale)))
        let h = max(1, Int(round(Double(bounds.height) * scale)))

        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw Failure.decodeFailed }

        // Opaque white background so dark PDF text stays readable on dark canvases.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: ctx)

        guard var cgImage = ctx.makeImage() else { throw Failure.decodeFailed }
        if let crop {
            let imgW = Double(cgImage.width), imgH = Double(cgImage.height)
            let rect = CGRect(
                x: floor(crop.x * imgW),
                y: floor(crop.y * imgH),
                width: max(1, round(crop.w * imgW)),
                height: max(1, round(crop.h * imgH))
            ).intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))
            if rect.width >= 1, rect.height >= 1, let cropped = cgImage.cropping(to: rect) {
                cgImage = cropped
            }
        }
        return try encodeCGImage(cgImage)
    }

    private static func encodeCGImage(_ image: CGImage) throws -> MediaPayload {
        let hasAlpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        let uti = hasAlpha ? UTType.png.identifier : UTType.jpeg.identifier
        let mime = hasAlpha ? "image/png" : "image/jpeg"
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, uti as CFString, 1, nil) else {
            throw Failure.decodeFailed
        }
        let props: [CFString: Any] = hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.decodeFailed }
        return MediaPayload(data: out as Data, mimeType: mime)
    }
}

// MARK: - Hardened Remote HTTPS Fetcher (SSRF, Redirect, & Peer-IP Verification)

enum HardenedRemoteFetcher {
    static func fetch(url: URL) async throws -> Data {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else {
            throw CanvasMediaStore.Failure.invalidRemoteURL
        }
        try verifyHostResolvesPublic(host)

        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12

        let delegate = FetchDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue("OkoCanvasMedia/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("image/png,image/jpeg,image/webp,image/gif,image/svg+xml;q=0.9,*/*;q=0.1", forHTTPHeaderField: "Accept")

        return try await delegate.run(request: request, on: session)
    }

    static func verifyHostResolvesPublic(_ host: String) throws {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let head = res else {
            throw CanvasMediaStore.Failure.blockedRemoteIP
        }
        defer { freeaddrinfo(head) }

        var sawAny = false
        var ptr: UnsafeMutablePointer<addrinfo>? = head
        while let current = ptr {
            if let sa = current.pointee.ai_addr {
                sawAny = true
                if !isGlobalUnicast(sockaddr: sa) {
                    throw CanvasMediaStore.Failure.blockedRemoteIP
                }
            }
            ptr = current.pointee.ai_next
        }
        guard sawAny else { throw CanvasMediaStore.Failure.blockedRemoteIP }
    }

    static func isGlobalUnicast(ipString: String) -> Bool {
        var addr4 = in_addr()
        if inet_pton(AF_INET, ipString, &addr4) == 1 {
            return isGlobalUnicastIPv4(UInt32(bigEndian: addr4.s_addr))
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, ipString, &addr6) == 1 {
            return isGlobalUnicastIPv6(addr6)
        }
        return false
    }

    private static func isGlobalUnicast(sockaddr sa: UnsafePointer<sockaddr>) -> Bool {
        switch Int32(sa.pointee.sa_family) {
        case AF_INET:
            let sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            return isGlobalUnicastIPv4(UInt32(bigEndian: sin.sin_addr.s_addr))
        case AF_INET6:
            let sin6 = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
            return isGlobalUnicastIPv6(sin6.sin6_addr)
        default:
            return false
        }
    }

    static func isGlobalUnicastIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        let c = (ip >> 8) & 0xFF
        if a == 0 { return false }                          // 0.0.0.0/8
        if a == 10 { return false }                         // 10.0.0.0/8
        if a == 100 && (b >= 64 && b <= 127) { return false } // 100.64.0.0/10 (CGNAT)
        if a == 127 { return false }                        // 127.0.0.0/8 (loopback)
        if a == 169 && b == 254 { return false }            // 169.254.0.0/16 (link-local/metadata)
        if a == 172 && (b >= 16 && b <= 31) { return false } // 172.16.0.0/12
        if a == 192 && b == 0 && c == 0 { return false }    // 192.0.0.0/24
        if a == 192 && b == 168 { return false }            // 192.168.0.0/16
        if a == 198 && (b == 18 || b == 19) { return false } // 198.18.0.0/15
        if a >= 224 { return false }                        // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved
        return true
    }

    static func isGlobalUnicastIPv6(_ addr: in6_addr) -> Bool {
        let bytes: [UInt8] = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return false }
        // ::/128 (unspecified) and ::1/128 (loopback)
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && (bytes[15] == 0 || bytes[15] == 1) { return false }
        // ::ffff:0:0/96 (IPv4-mapped IPv6)
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isGlobalUnicastIPv4(v4)
        }
        if (bytes[0] & 0xFE) == 0xFC { return false }       // fc00::/7 (ULA)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false } // fe80::/10 (link-local)
        if bytes[0] == 0xFF { return false }                // ff00::/8 (multicast)
        return true
    }

    private final class FetchDelegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Error>?
        private var buffer = Data()
        private var redirectCount = 0
        private var verifiedPeerIP = false
        private var failedError: Error?

        func run(request: URLRequest, on session: URLSession) async throws -> Data {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { cont in
                    lock.lock()
                    self.continuation = cont
                    lock.unlock()
                    session.dataTask(with: request).resume()
                }
            } onCancel: {
                session.invalidateAndCancel()
            }
        }

        private func finish(_ result: Result<Data, Error>) {
            lock.lock()
            let cont = continuation
            continuation = nil
            lock.unlock()
            cont?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            lock.lock()
            redirectCount += 1
            let count = redirectCount
            lock.unlock()

            guard count <= CanvasMediaStore.maxRedirects else {
                lock.lock(); failedError = CanvasMediaStore.Failure.tooManyRedirects; lock.unlock()
                completionHandler(nil)
                return
            }
            guard let url = request.url, url.scheme?.lowercased() == "https", let host = url.host else {
                lock.lock(); failedError = CanvasMediaStore.Failure.invalidRemoteURL; lock.unlock()
                completionHandler(nil)
                return
            }
            do {
                try HardenedRemoteFetcher.verifyHostResolvesPublic(host)
                completionHandler(request)
            } catch {
                lock.lock(); failedError = error; lock.unlock()
                completionHandler(nil)
            }
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                lock.lock(); failedError = CanvasMediaStore.Failure.httpError(http.statusCode); lock.unlock()
                completionHandler(.cancel)
                return
            }
            if response.expectedContentLength > Int64(CanvasMediaStore.maxRemoteBytes) {
                lock.lock(); failedError = CanvasMediaStore.Failure.remoteTooLarge; lock.unlock()
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.lock()
            if buffer.count + data.count > CanvasMediaStore.maxRemoteBytes {
                failedError = CanvasMediaStore.Failure.remoteTooLarge
                lock.unlock()
                dataTask.cancel()
                return
            }
            buffer.append(data)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let last = metrics.transactionMetrics.last,
                  let peerIP = last.remoteAddress,
                  HardenedRemoteFetcher.isGlobalUnicast(ipString: peerIP) else {
                lock.lock()
                verifiedPeerIP = false
                if failedError == nil { failedError = CanvasMediaStore.Failure.blockedRemoteIP }
                lock.unlock()
                return
            }
            lock.lock()
            verifiedPeerIP = true
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            let err = failedError ?? error
            let okPeer = verifiedPeerIP
            let data = buffer
            lock.unlock()

            if let err {
                finish(.failure(err))
            } else if !okPeer {
                finish(.failure(CanvasMediaStore.Failure.blockedRemoteIP))
            } else {
                finish(.success(data))
            }
        }
    }
}
