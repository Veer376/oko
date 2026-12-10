import AppKit
import Network
import QuartzCore
import WebKit

/// Where the page says everything landed. Rects are page points from the web view's top-left.
struct CanvasLayout: Decodable, Equatable, Sendable {
    struct Part: Decodable, Equatable, Sendable {
        let id: String?
        let kind: String
        let x, y, w, h: Double
    }

    struct ElementID: Decodable, Equatable, Sendable {
        let part: String?
        let id: String
        let x, y, w, h: Double
    }

    struct Canvas: Decodable, Equatable, Sendable {
        let id: String
        let title: String?
        let collapsed: Bool?
        let x, y, w, h: Double
        let parts: [Part]
        let ids: [ElementID]
        var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }

        init(id: String, title: String? = nil, collapsed: Bool? = nil, x: Double, y: Double, w: Double, h: Double, parts: [Part], ids: [ElementID]) {
            self.id = id
            self.title = title
            self.collapsed = collapsed
            self.x = x
            self.y = y
            self.w = w
            self.h = h
            self.parts = parts
            self.ids = ids
        }
    }

    struct Issue: Decodable, Equatable, Sendable {
        let index: String?
        let message: String
    }

    let seq: Int
    let width: Double
    let height: Double
    let viewportWidth: Double?
    let viewportHeight: Double?
    let canvases: [Canvas]
    let issues: [Issue]

    init(seq: Int, width: Double, height: Double, viewportWidth: Double? = nil, viewportHeight: Double? = nil, canvases: [Canvas], issues: [Issue]) {
        self.seq = seq
        self.width = width
        self.height = height
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.canvases = canvases
        self.issues = issues
    }
}

/// What `okoCanvas.apply` returns for one statement.
struct CanvasApplied: Decodable, Sendable {
    let seq: Int
    let ms: Double
    let issues: [String]
}

/// A canvas column drawn by the JS renderer (Design/present/canvas/native.js) in a locked-down
/// WKWebView. Swift sends statements and reads back where everything landed:
///
///   apply(statement) ── callAsyncJavaScript, "oko-canvas" world ──► okoCanvas.apply
///   page ── postMessage("oko") ──► ready · layout · painted · blocked · library · ask · openLink
///
/// The lockdown follows Design/present/canvas/README.md ("In native Oko"):
///   - the page's own JavaScript is off; the renderer and its libraries run as user scripts in
///     their own content world, so nothing the model writes can run as script
///   - a content rule list blocks every load except the app's own page, styles and fonts
///   - the page's content security policy, sent as a header and repeated in the page, allows only those
///   - a non-persistent data store with a dead-port proxy blocks non-custom-scheme connections;
///     the page can't navigate, open windows or go full screen
/// Mermaid (2.5 MB) and Lucide are each injected the first time the page asks for them, unless
/// `eager` names them.
@MainActor
final class CanvasWebView: NSObject {
    struct Lockdown: Sendable {
        var pageScripts = false
        var ruleList = true
        var policy = true

        static let full = Lockdown()
        static let open = Lockdown(pageScripts: true, ruleList: false, policy: false)
    }

    enum Failure: Error {
        case missing(String)
        case navigation(String)
        case timeout(String)
        case unexpected(String)
    }

    /// The policy the page carries in its meta tag too (Design/present/canvas/native.html).
    static let policy = "default-src 'none'; style-src oko-canvas: 'unsafe-inline'; font-src oko-canvas:; img-src oko-canvas:; base-uri 'none'; form-action 'none'"

    /// Blocks every load, then lets the app's own page, styles and fonts through.
    static let rules = """
    [
      {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^oko-canvas://app/", "resource-type": ["document", "style-sheet", "font", "image"]},
       "action": {"type": "ignore-previous-rules"}}
    ]
    """

    let webView: WKWebView
    let files: CanvasAppFiles
    let mediaStore: CanvasMediaStore
    let world = WKContentWorld.world(name: "oko-canvas")
    let lockdown: Lockdown

    /// Navigations and window opens the page attempted; all are refused after the first load.
    private(set) var refusedNavigations: [String] = []
    private(set) var blocked: [(uri: String, directive: String)] = []
    /// Asks and link opens the page sent that were not acted on, by reason only: the question or
    /// address itself is not kept.
    private(set) var refusedUserRequests: [CanvasUserRequest.Refusal] = []
    private(set) var mediaErrors: [(canvasId: String, id: String?)] = []
    private(set) var latestLayout: CanvasLayout?
    private(set) var paintedAt: [Int: CFTimeInterval] = [:]
    private(set) var libraryInjections: [(name: String, seconds: Double)] = []
    private(set) var webContentTerminations = 0
    var onLayout: ((CanvasLayout) -> Void)?
    var onPolicyBlocked: ((String, String) -> Void)?
    var onWebContentTerminated: (() -> Void)?
    var onCanvasDismissed: ((String) -> Void)?
    var onUserInteraction: ((String) -> Void)?
    var onUserRequest: ((CanvasUserRequest) -> Void)?
    var onUserRequestRefused: ((CanvasUserRequest.Refusal) -> Void)?

    private var libraries: [String: String] = [:]
    private var loaded = false
    private var loadError: String?
    private var started = false

    /// Compiling the rule list is the one asynchronous step of setting up; it is cached per process.
    private static var compiledRules: WKContentRuleList?
    private(set) static var ruleCompileSeconds: Double?

    private init(webView: WKWebView, files: CanvasAppFiles, mediaStore: CanvasMediaStore, lockdown: Lockdown) {
        self.webView = webView
        self.files = files
        self.mediaStore = mediaStore
        self.lockdown = lockdown
        super.init()
    }

    /// Production factory: loads renderer, vendor scripts, and assets from the app bundle's `CanvasWeb` directory.
    static func make(
        bundle: URL,
        lockdown: Lockdown = .full,
        eager: Set<String> = ["marked", "katex"],
        mediaStore: CanvasMediaStore? = nil
    ) async throws -> CanvasWebView {
        let store = mediaStore ?? CanvasMediaStore()
        let files = CanvasAppFiles(bundle: bundle, policy: lockdown.policy ? policy : nil, mediaStore: store)
        return try await make(scriptsRoot: bundle, files: files, mediaStore: store, lockdown: lockdown, eager: eager)
    }

    /// Repository/proof factory: loads renderer and vendor scripts from `build` (bundle.mjs output).
    static func make(
        repository: URL,
        build: URL,
        lockdown: Lockdown = .full,
        eager: Set<String> = ["marked", "katex"],
        mediaStore: CanvasMediaStore? = nil
    ) async throws -> CanvasWebView {
        let store = mediaStore ?? CanvasMediaStore()
        let files = CanvasAppFiles(repository: repository, build: build, policy: lockdown.policy ? policy : nil, mediaStore: store)
        return try await make(scriptsRoot: build, files: files, mediaStore: store, lockdown: lockdown, eager: eager)
    }

    private static func make(scriptsRoot: URL, files: CanvasAppFiles, mediaStore: CanvasMediaStore, lockdown: Lockdown, eager: Set<String>) async throws -> CanvasWebView {
        func read(_ name: String) throws -> String {
            let url = scriptsRoot.appendingPathComponent(name)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw Failure.missing(url.path) }
            return text
        }
        let renderer = try read("renderer.js")
        let vendor = [
            "marked": try read("vendor/marked.umd.js"),
            "katex": try read("vendor/katex.min.js"),
            "mermaid": try read("vendor/mermaid.min.js"),
            "lucide": try read("vendor/lucide.min.js"),
        ]

        let configuration = WKWebViewConfiguration()
        let dataStore = WKWebsiteDataStore.nonPersistent()
        if lockdown.ruleList, #available(macOS 14.0, *) {
            // Force any non-custom-scheme connection (including WebKit speculative preconnects) to a dead loopback port.
            var blackhole = ProxyConfiguration(httpCONNECTProxy: NWEndpoint.hostPort(host: .ipv4(.loopback), port: 1))
            blackhole.excludedDomains = []
            dataStore.proxyConfigurations = [blackhole]
        }
        configuration.websiteDataStore = dataStore
        configuration.setURLSchemeHandler(files, forURLScheme: CanvasAppFiles.scheme)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = lockdown.pageScripts
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        if lockdown.ruleList { configuration.userContentController.add(try await compiledRuleList()) }

        let world = WKContentWorld.world(name: "oko-canvas")
        for name in ["marked", "katex", "mermaid", "lucide"] where eager.contains(name) {
            configuration.userContentController.addUserScript(WKUserScript(source: vendor[name]!, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        }
        configuration.userContentController.addUserScript(WKUserScript(source: renderer, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 400), configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false

        let canvas = CanvasWebView(webView: webView, files: files, mediaStore: mediaStore, lockdown: lockdown)
        canvas.libraries = vendor.filter { !eager.contains($0.key) }
        let handler = MessageHandler(owner: canvas)
        configuration.userContentController.add(handler, contentWorld: world, name: "oko")
        webView.navigationDelegate = canvas
        webView.uiDelegate = canvas
        return canvas
    }

    private static func compiledRuleList() async throws -> WKContentRuleList {
        if let compiledRules { return compiledRules }
        let start = CACurrentMediaTime()
        let store = WKContentRuleListStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("oko-canvas-rules-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true))
        guard let list = try await store?.compileContentRuleList(forIdentifier: "oko-canvas", encodedContentRuleList: rules) else {
            throw Failure.unexpected("content rule list did not compile")
        }
        ruleCompileSeconds = CACurrentMediaTime() - start
        compiledRules = list
        return list
    }

    // MARK: - Driving the page

    /// Loads the page; returns once its user scripts have run.
    func load(timeout: Double = 10) async throws {
        webView.load(URLRequest(url: CanvasAppFiles.page))
        let deadline = CACurrentMediaTime() + timeout
        while !loaded {
            if let loadError { throw Failure.navigation(loadError) }
            guard CACurrentMediaTime() < deadline else { throw Failure.timeout("page load") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Starts the renderer: fonts, Markdown and math. Returns which libraries loaded.
    @discardableResult
    func start(
        spec: Any,
        format: String = "html",
        theme: String = "light",
        style: CanvasStyle = .glass,
        maxHeight: Double = 4000,
        viewportWidth: Double = 1280,
        viewportHeight: Double = 800,
        columnX: Double? = nil,
        settle: String = "measure"
    ) async throws -> [String: Bool] {
        var options: [String: Any] = [
            "spec": spec,
            "format": format,
            "theme": theme,
            "style": style.rawValue,
            "maxHeight": maxHeight,
            "viewportWidth": viewportWidth,
            "viewportHeight": viewportHeight,
            "settle": settle,
        ]
        if let columnX { options["columnX"] = columnX }
        let result = try await call("return await okoCanvas.start(options)", ["options": options])
        started = true
        return (result as? [String: Bool]) ?? [:]
    }

    func setStyle(_ style: CanvasStyle) async throws {
        _ = try await call("okoCanvas.setStyle(style)", ["style": style.rawValue])
    }

    /// A new answer began: its beats count from 0 again, and the last answer's marks come off.
    func answerStarted() async throws {
        _ = try await call("okoCanvas.answerStarted()", [:])
    }

    func setBeat(_ beat: Int) async throws {
        _ = try await call("okoCanvas.setBeat(beat)", ["beat": beat])
    }

    func setSpokenBeat(_ beat: Int?) async throws {
        _ = try await call("okoCanvas.setSpokenBeat(beat)", ["beat": beat.map { $0 as Any } ?? NSNull()])
    }

    func setTheme(_ theme: String) async throws {
        _ = try await call("okoCanvas.setTheme(theme)", ["theme": theme])
    }

    func setViewport(width: Double, height: Double, columnX: Double?) async throws {
        var payload: [String: Any] = ["width": width, "height": height]
        if let columnX { payload["columnX"] = columnX }
        _ = try await call("okoCanvas.setViewport(payload)", ["payload": payload])
    }

    /// Where the screen the model saw lies on the page, in page points (nil: no screen picture).
    /// The page draws an arrow or line from a canvas to a screen point through it.
    func setScreen(_ rect: CGRect?) async throws {
        let payload: Any = rect.map { ["x": Double($0.minX), "y": Double($0.minY), "w": Double($0.width), "h": Double($0.height)] } ?? NSNull()
        _ = try await call("okoCanvas.setScreen(rect)", ["rect": payload])
    }

    func moveCanvas(id: String, x: Double, y: Double) {
        webView.callAsyncJavaScript("okoCanvas.moveCanvas(id, x, y)", arguments: ["id": id, "x": x, "y": y], in: nil, in: world, completionHandler: nil)
    }

    func finishMove(id: String) {
        webView.callAsyncJavaScript("okoCanvas.finishMove(id)", arguments: ["id": id], in: nil, in: world, completionHandler: nil)
    }

    func resizeCanvas(id: String, x: Double, y: Double, width: Double, height: Double) {
        webView.callAsyncJavaScript(
            "okoCanvas.resizeCanvas(id, x, y, width, height)",
            arguments: ["id": id, "x": x, "y": y, "width": width, "height": height],
            in: nil, in: world, completionHandler: nil
        )
    }

    func finishResize(id: String) {
        webView.callAsyncJavaScript("okoCanvas.finishResize(id)", arguments: ["id": id], in: nil, in: world, completionHandler: nil)
    }

    func bringToFront(id: String) {
        webView.callAsyncJavaScript("okoCanvas.bringToFront(id)", arguments: ["id": id], in: nil, in: world, completionHandler: nil)
    }

    func toggleCollapse(id: String) {
        webView.callAsyncJavaScript("okoCanvas.toggleCollapse(id)", arguments: ["id": id], in: nil, in: world, completionHandler: nil)
    }

    func closeCanvas(id: String) {
        webView.callAsyncJavaScript("okoCanvas.closeCanvas(id)", arguments: ["id": id], in: nil, in: world, completionHandler: nil)
    }

    func setHover(canvasID: String?, control: String?) {
        let args: [String: Any] = [
            "canvasId": canvasID as Any? ?? NSNull(),
            "control": control as Any? ?? NSNull(),
        ]
        webView.callAsyncJavaScript("okoCanvas.setHover(canvasId, control)", arguments: args, in: nil, in: world, completionHandler: nil)
    }

    func setPointer(canvasID: String?, nx: Double, ny: Double) {
        let args: [String: Any] = [
            "canvasId": canvasID as Any? ?? NSNull(),
            "nx": nx,
            "ny": ny,
        ]
        webView.callAsyncJavaScript("okoCanvas.setPointer(canvasId, nx, ny)", arguments: args, in: nil, in: world, completionHandler: nil)
    }

    func turnCompleted() {
        webView.callAsyncJavaScript("okoCanvas.turnCompleted()", arguments: [:], in: nil, in: world, completionHandler: nil)
    }

    func interrupt() {
        webView.callAsyncJavaScript("okoCanvas.interrupt()", arguments: [:], in: nil, in: world, completionHandler: nil)
    }

    func allowRemoteMediaURLs(from text: String) {
        mediaStore.allowRemoteURLs(from: text)
    }

    func apply(_ raw: String, index: Int, beat: Int) async throws -> CanvasApplied {
        let rewritten = CanvasMediaRewriter.rewrite(raw, using: mediaStore)
        let result = try await call("return okoCanvas.apply(raw, { index, beat })", ["raw": rewritten, "index": index, "beat": beat])
        return try Self.decode(CanvasApplied.self, from: result)
    }

    /// A name's rect in page points, or nil when it doesn't resolve.
    func resolve(_ name: String) async throws -> CGRect? {
        guard let r = try await call("return okoCanvas.resolve(name)", ["name": name]) as? [String: Double],
              let x = r["x"], let y = r["y"], let w = r["w"], let h = r["h"] else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func reset() async throws {
        mediaStore.clear()
        _ = try await call("okoCanvas.reset()", [:])
    }

    /// Plays `.oko-leave` on open canvases and resolves once the leave animation finishes.
    func dismiss() async throws {
        mediaStore.clear()
        _ = try await call("return await okoCanvas.dismiss()", [:])
    }

    /// Runs JavaScript in the renderer's world; for probes and measurements.
    func call(_ body: String, _ arguments: [String: Any]) async throws -> Any? {
        try await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: world)
    }

    /// Waits until render `seq` has been painted; returns when Swift heard so.
    func painted(_ seq: Int, timeout: Double = 10) async throws -> CFTimeInterval {
        let deadline = CACurrentMediaTime() + timeout
        while CACurrentMediaTime() < deadline {
            if let t = paintedAt.filter({ $0.key >= seq }).map(\.value).min() { return t }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw Failure.timeout("painted \(seq)")
    }

    var webContentPID: pid_t? {
        guard webView.responds(to: NSSelectorFromString("_webProcessIdentifier")) else { return nil }
        let pid = (webView.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
        return pid > 0 ? pid : nil
    }

    func close() {
        mediaStore.clear()
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers(from: world)
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeAllContentRuleLists()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    // MARK: - Messages from the page

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "painted":
            if let seq = (message["seq"] as? NSNumber)?.intValue { paintedAt[seq] = CACurrentMediaTime() }
        case "layout":
            guard let layout = try? Self.decode(CanvasLayout.self, from: body) else { return }
            latestLayout = layout
            onLayout?(layout)
        case "blocked":
            let uri = message["uri"] as? String ?? ""
            let directive = message["directive"] as? String ?? ""
            blocked.append((uri: uri, directive: directive))
            onPolicyBlocked?(uri, directive)
        case "dismiss":
            if let id = message["id"] as? String { onCanvasDismissed?(id) }
        case "interact":
            if let kind = message["kind"] as? String { onUserInteraction?(kind) }
        case "mediaError":
            let canvasId = message["canvasId"] as? String ?? ""
            let id = message["id"] as? String
            mediaErrors.append((canvasId: canvasId, id: id))
        case "library":
            if let name = message["name"] as? String { Task { await inject(name) } }
        case "ask", "openLink":
            switch CanvasUserRequest.read(message) {
            case .success(let request):
                onUserRequest?(request)
            case .failure(let refusal):
                refusedUserRequests.append(refusal)
                onUserRequestRefused?(refusal)
            case nil:
                break
            }
        default:
            break
        }
    }

    private func inject(_ name: String) async {
        let start = CACurrentMediaTime()
        if let source = libraries[name] {
            _ = try? await webView.evaluateJavaScript(source, in: nil, contentWorld: world)
            libraries[name] = nil
            libraryInjections.append((name: name, seconds: CACurrentMediaTime() - start))
        }
        _ = try? await call("__okoLibraryLoaded(name)", ["name": name])
    }

    static func decode<T: Decodable>(_ type: T.Type, from value: Any?) throws -> T {
        guard let value, JSONSerialization.isValidJSONObject(value) else { throw Failure.unexpected("not JSON: \(String(describing: value))") }
        return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
}

extension CanvasWebView: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = navigationAction.request.url
        if !loaded, navigationAction.targetFrame?.isMainFrame == true, url == CanvasAppFiles.page { return .allow }
        refusedNavigations.append(url?.absoluteString ?? "(no url)")
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if !loaded { loadError = error.localizedDescription }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if !loaded { loadError = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webContentTerminations += 1
        onWebContentTerminated?()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        refusedNavigations.append("window: \(navigationAction.request.url?.absoluteString ?? "(no url)")")
        return nil
    }
}

/// Holds its owner weakly: the user content controller keeps its handlers alive.
@MainActor
private final class MessageHandler: NSObject, WKScriptMessageHandler {
    weak var owner: CanvasWebView?

    init(owner: CanvasWebView) {
        self.owner = owner
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message.body)
    }
}
