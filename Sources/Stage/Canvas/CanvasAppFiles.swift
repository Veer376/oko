import Foundation
import WebKit

/// Serves the canvas page, its static styles/fonts, and session-scoped media under `oko-canvas://app/`,
/// and nothing else. Every request is recorded, served or refused, so a test can see whether anything
/// in a canvas asked for a file beyond the page's own assets and registered media.
///
///   /Design/present/canvas/native.html   the page, with the content security policy as a header
///   /Design/oko.css, /Design/present/canvas/canvas.css
///   /Website/assets/fonts/<Geist>.ttf    → the same fonts IslandUI bundles
///   /vendor/katex/…                      → <build>/vendor/katex/…  (bundle.mjs)
///   /media/<32-hex-token>                → CanvasMediaStore (async, zero-egress brokered media)
@MainActor
final class CanvasAppFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "oko-canvas"
    static let page = URL(string: "oko-canvas://app/Design/present/canvas/native.html")!

    struct Request: Codable, Equatable, Sendable {
        let url: String
        let served: Bool
    }

    private enum Source {
        case bundle(URL)
        case repository(repo: URL, build: URL)
    }

    private(set) var requests: [Request] = []
    private let source: Source
    private let policy: String?
    private let mediaStore: CanvasMediaStore?
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    private static let pageFiles: Set<String> = [
        "/Design/present/canvas/native.html", "/Design/oko.css", "/Design/present/canvas/canvas.css",
    ]
    private static let fonts: Set<String> = [
        "Geist-Regular.ttf", "Geist-Medium.ttf", "Geist-SemiBold.ttf", "GeistMono-Regular.ttf",
    ]

    /// Production initializer: serves from the app bundle's `CanvasWeb` resource directory.
    init(bundle: URL, policy: String? = CanvasWebView.policy, mediaStore: CanvasMediaStore? = nil) {
        self.source = .bundle(bundle)
        self.policy = policy
        self.mediaStore = mediaStore
    }

    /// Repository/proof initializer: `policy` is sent as the page's Content-Security-Policy header; nil sends none.
    init(repository: URL, build: URL, policy: String?, mediaStore: CanvasMediaStore? = nil) {
        self.source = .repository(repo: repository, build: build)
        self.policy = policy
        self.mediaStore = mediaStore
    }

    func file(for url: URL) -> URL? {
        guard url.scheme == Self.scheme, url.host == "app", !url.path.contains("..") else { return nil }
        let path = url.path
        switch source {
        case .bundle(let root):
            if Self.pageFiles.contains(path) {
                return root.appendingPathComponent(url.lastPathComponent)
            }
            if path.hasPrefix("/Website/assets/fonts/"), Self.fonts.contains(url.lastPathComponent) {
                return root.appendingPathComponent("fonts/\(url.lastPathComponent)")
            }
            if path.hasPrefix("/vendor/katex/") {
                return root.appendingPathComponent(String(path.dropFirst()))
            }
            return nil
        case .repository(let repository, let build):
            if Self.pageFiles.contains(path) { return repository.appendingPathComponent(String(path.dropFirst())) }
            if path.hasPrefix("/Website/assets/fonts/"), Self.fonts.contains(url.lastPathComponent) {
                return repository.appendingPathComponent("Packages/Island/Sources/IslandUI/Resources/\(url.lastPathComponent)")
            }
            if path.hasPrefix("/vendor/katex/") { return build.appendingPathComponent(String(path.dropFirst())) }
            return nil
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        // Handle brokered media asynchronously under /media/<32-hex-token>.
        if url.scheme == Self.scheme, url.host == "app", url.path.hasPrefix("/media/") {
            startMediaTask(url: url, urlSchemeTask: urlSchemeTask)
            return
        }

        guard let file = file(for: url), var data = try? Data(contentsOf: file) else {
            requests.append(Request(url: url.absoluteString, served: false))
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        requests.append(Request(url: url.absoluteString, served: true))
        var headers = ["Content-Type": Self.type(of: file), "Content-Length": "\(data.count)", "Cache-Control": "no-store"]
        if url == Self.page, let policy { headers["Content-Security-Policy"] = policy }
        // Without a policy the page's own meta policy goes too, so an open page really is open.
        if url == Self.page, policy == nil, let page = String(data: data, encoding: .utf8) {
            data = Data(page.replacingOccurrences(of: #"<meta http-equiv="Content-Security-Policy"[^>]*>"#, with: "", options: .regularExpression).utf8)
            headers["Content-Length"] = "\(data.count)"
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            urlSchemeTask.didFailWithError(URLError(.cannotParseResponse))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks.removeValue(forKey: taskID)?.cancel()
    }

    private func startMediaTask(url: URL, urlSchemeTask: any WKURLSchemeTask) {
        guard CanvasMediaRewriter.isMediaTokenURL(url.absoluteString), let mediaStore else {
            requests.append(Request(url: url.absoluteString, served: false))
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let token = String(url.path.dropFirst("/media/".count))
        let taskID = ObjectIdentifier(urlSchemeTask)

        let task = Task { @MainActor [weak self] in
            do {
                let payload = try await mediaStore.load(token: token)
                // Zero suspension points after removing from activeTasks: prevents WebKit
                // NSInternalInconsistencyException if webView(_:stop:) already ran.
                guard let self, self.activeTasks.removeValue(forKey: taskID) != nil else { return }
                var headers: [String: String] = [
                    "Content-Type": payload.mimeType,
                    "Content-Length": "\(payload.data.count)",
                    "Cache-Control": "no-store",
                    "X-Content-Type-Options": "nosniff",
                ]
                if payload.mimeType == "image/svg+xml" {
                    headers["Content-Security-Policy"] = "default-src 'none'; sandbox"
                }
                guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    self.requests.append(Request(url: url.absoluteString, served: false))
                    urlSchemeTask.didFailWithError(URLError(.cannotParseResponse))
                    return
                }
                self.requests.append(Request(url: url.absoluteString, served: true))
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(payload.data)
                urlSchemeTask.didFinish()
            } catch {
                guard let self, self.activeTasks.removeValue(forKey: taskID) != nil else { return }
                self.requests.append(Request(url: url.absoluteString, served: false))
                urlSchemeTask.didFailWithError(URLError(.cannotLoadFromNetwork))
            }
        }
        activeTasks[taskID] = task
    }

    private static func type(of file: URL) -> String {
        switch file.pathExtension {
        case "html": "text/html; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "ttf": "font/ttf"
        case "woff2": "font/woff2"
        default: "application/octet-stream"
        }
    }
}
