import AppKit
import Combine
import Darwin
import Foundation

struct ResourcePermissionContext: Equatable, Sendable {
    let conversationID: UUID
    let runID: UUID
    let threadID: String
    let turnID: String
    let connectionID: UUID
}

/// `once` answers a request that offers it (`ResourcePermissionDurations.once`) and saves nothing.
enum ResourcePermissionDecision: String, Sendable { case notNow, once, thisChat, always }

/// The choices a request offers besides Not now. Folder, file and network access last for a chat or
/// always; one clipboard read or one website open is allowed once or always.
enum ResourcePermissionDurations: Sendable { case chat, once }

enum ResourcePermissionDenial: String, Error, Codable, Sendable {
    case userDeclined, timedOut, cancelled, staleRequest, restrictedResource, invalidRequest, storageFailure, revoked
    var message: String {
        switch self {
        case .userDeclined: "The user declined the requested resource access. Continue with available resources; do not work around this refusal or repeat the request unless the user asks."
        case .timedOut: "The permission request expired without a decision. No additional access was granted; this was not a user refusal."
        case .cancelled: "The permission request was cancelled. No additional access was granted."
        case .staleRequest: "The permission request no longer belongs to the current execution. No additional access was granted."
        case .restrictedResource: "The app's resource policy rejected this target. No additional access was granted; do not bypass the restriction."
        case .invalidRequest: "The app could not safely represent this permission request or its target changed. No additional access was granted."
        case .storageFailure: "The app could not save the requested grant. No additional access was granted; this was a technical failure, not a user refusal."
        case .revoked: "Access to this app was revoked. Do not request it again in this turn."
        }
    }
}

enum ResourcePermissionResult: Equatable, Sendable {
    case granted([ResourcePermissionResource]), applicationGranted(ResourcePermissionLease), denied(ResourcePermissionDenial)
    var denial: ResourcePermissionDenial? {
        if case .denied(let reason) = self { return reason }
        return nil
    }
}

/// Cancellation fences consent synchronously, before a MainActor cleanup hop.
final class ResourcePermissionLease: @unchecked Sendable, Equatable {
    static func == (lhs: ResourcePermissionLease, rhs: ResourcePermissionLease) -> Bool { lhs === rhs }
    private let lock = NSLock()
    private var valid = true
    private var observers: [UUID: @Sendable () -> Void] = [:]
    var isValid: Bool { lock.lock(); defer { lock.unlock() }; return valid }
    func invalidate() {
        let callbacks = lock.withLock { valid = false; let old = observers; observers.removeAll(); return old }
        for callback in callbacks.values { callback() }
    }
    func onInvalidation(_ callback: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        let registered = lock.withLock { if valid { observers[id] = callback }; return valid }
        if !registered { callback() }
        return id
    }
    func removeObserver(_ id: UUID) { _ = lock.withLock { observers.removeValue(forKey: id) } }
    func whileValid<Value>(_ operation: () throws -> Value) rethrows -> Value? {
        lock.lock(); defer { lock.unlock() }
        guard valid else { return nil }
        return try operation()
    }
}

enum ResourcePermissionAccess: String, Codable, Hashable, Sendable {
    case read, write
    var title: String { self == .read ? "Read" : "Read and edit" }
}

enum ResourcePermissionScope: Codable, Equatable, Sendable {
    case chat(UUID), always
    var title: String { if case .always = self { "Always" } else { "This chat" } }
}

struct ResourcePermissionResource: Codable, Hashable, Sendable {
    /// `clipboard` is reading the clipboard; `website` is opening one site, its host in `path`.
    /// Neither reaches commands: only files, folders and the network are in the runner's snapshot.
    enum Kind: String, Codable, Sendable { case file, folder, network, application, clipboard, website }
    let kind: Kind
    let path: String
    let resolvedPath: String
    let access: ResourcePermissionAccess
    private(set) var bundleID: String? = nil
    var isFileSystem: Bool { kind == .file || kind == .folder }
    /// Granted to commands through the runner's snapshot; revoking one stops running commands.
    var reachesCommands: Bool { isFileSystem || kind == .network }
    var durations: ResourcePermissionDurations { kind == .clipboard || kind == .website ? .once : .chat }
    var title: String {
        switch kind {
        case .network: return "Network access"
        case .clipboard: return "Read your clipboard"
        case .website: return "Open \(path)"
        case .application:
            guard let bundleID else { break }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.deletingPathExtension().lastPathComponent ?? bundleID
        case .file, .folder: break
        }
        return URL(fileURLWithPath: path).lastPathComponent.nonempty ?? path
    }
    var detail: String {
        switch kind {
        case .application: "Read and operate this app’s windows; actions may bring it to the foreground · \(bundleID ?? "")"
        case .network: "Internet and local network services for internal commands"
        case .clipboard: "\(AppBrand.displayName) will see the text or files you last copied."
        case .website: "In your browser."
        case .file, .folder: "\(access.title) · \(path)"
        }
    }
    /// The card's question, in the person's words: "Read your clipboard?", "Open withoko.com?".
    var ask: String { durations == .once ? title + "?" : "Allow access to \(title)?" }

    static let clipboard = Self(kind: .clipboard, path: "", resolvedPath: "", access: .read)

    /// One site, by its host name as the address spells it, without a leading `www.`.
    static func website(_ host: String) throws -> Self {
        var name = host.lowercased()
        if name.hasPrefix("www.") { name.removeFirst(4) }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard !name.isEmpty, name.utf8.count <= 253, name.unicodeScalars.allSatisfy(allowed.contains),
              !name.hasPrefix("."), !name.hasSuffix("."), !name.contains("..") else {
            throw ResourcePermissionError.invalidRequest
        }
        return .init(kind: .website, path: name, resolvedPath: name, access: .read)
    }

    static func application(bundleID: String) throws -> Self {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !bundleID.isEmpty, bundleID.utf8.count <= 255,
              bundleID.components(separatedBy: ".").allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }) else {
            throw ResourcePermissionError.invalidRequest
        }
        return .init(kind: .application, path: "", resolvedPath: "", access: .write, bundleID: bundleID)
    }

    static func file(_ url: URL, access: ResourcePermissionAccess) throws -> Self {
        guard url.isFileURL else { throw ResourcePermissionError.invalidRequest }
        let logical = url.standardizedFileURL
        // Normalize the existing parent before appending a possibly absent leaf. Foundation
        // otherwise changes /private/var to /var only after the file has been created.
        let path = logical.path == "/" ? "/" :
            logical.deletingLastPathComponent().standardizedFileURL.appendingPathComponent(logical.lastPathComponent).path
        guard path.hasPrefix("/"), path.utf8.count <= 8192, !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw ResourcePermissionError.invalidRequest
        }
        var info = stat()
        let kind: Kind, resolved: String
        if stat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG || info.st_mode & S_IFMT == S_IFDIR,
                  let physical = realpath(path, nil) else { throw ResourcePermissionError.invalidRequest }
            defer { free(physical) }
            kind = info.st_mode & S_IFMT == S_IFDIR ? .folder : .file
            // Preserve the registry's Foundation spelling of macOS aliases across upgrades.
            resolved = URL(fileURLWithPath: String(cString: physical)).standardizedFileURL.path
        } else {
            // Only an absent leaf is a file grant. Never follow a dangling link or grant its parent.
            let missing = errno == ENOENT
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
            guard missing, lstat(path, &info) != 0, errno == ENOENT,
                  stat(parent.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  let physical = realpath(parent.path, nil) else { throw ResourcePermissionError.invalidRequest }
            defer { free(physical) }
            kind = .file
            resolved = URL(fileURLWithPath: String(cString: physical)).standardizedFileURL.appendingPathComponent(url.lastPathComponent).path
        }
        return .init(kind: kind, path: path, resolvedPath: resolved, access: access)
    }

    static let network = Self(kind: .network, path: "", resolvedPath: "", access: .write)

}

struct ResourcePermissionGrant: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let resource: ResourcePermissionResource
    let scope: ResourcePermissionScope
    var title: String { resource.title }
    var detail: String { resource.detail }
    var scopeLabel: String { scope.title }
}

struct ResourcePermissionSnapshot: Equatable, Sendable {
    let revision: UInt64
    let resources: [ResourcePermissionResource]
    var protectedReadOnly: [String] = []
    var protectedDenied: [String] = []
    var networkAllowed: Bool { resources.contains(.network) }
}

struct ResourcePermissionRequest: Sendable {
    let id: UUID
    let context: ResourcePermissionContext
    let lease: ResourcePermissionLease
    let resources: [ResourcePermissionResource]
    let reason: String?
    let command: String?
    /// Set for a one-time yes or no about one command: it names no resource and nothing is saved.
    let question: String?
    /// The full web address behind a website request, shown on request. The grant names only its site.
    let address: String?
    let targetIsCurrent: @MainActor @Sendable () -> Bool
    var durations: ResourcePermissionDurations { resources.count == 1 ? resources[0].durations : .chat }

    init(confirming question: String, command: String, context: ResourcePermissionContext) {
        id = UUID(); resources = []; self.context = context; lease = .init(); targetIsCurrent = { true }
        reason = nil; self.command = String(command.prefix(8192)); self.question = String(question.prefix(200)); address = nil
    }

    init(resources: [ResourcePermissionResource], reason: String? = nil, command: String? = nil, address: String? = nil,
         context: ResourcePermissionContext, lease: ResourcePermissionLease = .init(),
         targetIsCurrent: @escaping @MainActor @Sendable () -> Bool = { true }) throws {
        var seen = Set<ResourcePermissionResource>()
        let unique = resources.filter { seen.insert($0).inserted }
        // An app, the clipboard or a website is asked about on a card of its own.
        guard !unique.isEmpty, unique.count <= 32,
              unique.count == 1 || !unique.contains(where: { $0.kind == .application || $0.durations == .once }) else {
            throw ResourcePermissionError.invalidRequest
        }
        self.id = UUID(); self.resources = unique; self.context = context; self.lease = lease
        self.targetIsCurrent = targetIsCurrent
        self.reason = reason.map { String($0.prefix(1000)) }; self.command = command.map { String($0.prefix(8192)) }
        self.address = address.map { String($0.prefix(2048)) }
        question = nil
    }
}

struct PendingResourcePermission: Identifiable, Equatable, Sendable {
    let id: UUID
    let context: ResourcePermissionContext
    let title: String
    let detail: String
    let resourcesSummary: String
    let reason: String?
    let command: String?
    /// The question of a one-time confirmation; nil for an access request.
    var question: String? = nil
    /// What the card asks, such as "Read your clipboard?".
    var ask: String = ""
    var durations: ResourcePermissionDurations = .chat
    var address: String? = nil
}

enum ResourcePermissionError: Error, LocalizedError, Equatable {
    case invalidRequest, protectedResource, storage
    var errorDescription: String? {
        switch self {
        case .invalidRequest: "This access request cannot be represented safely."
        case .protectedResource: "\(AppBrand.displayName)'s permission and credential files are protected."
        case .storage: "Saved access could not be updated. No additional access was granted."
        }
    }
}

/// The authoritative grant registry. Native session grants are replaceable caches.
@MainActor
final class ResourcePermissionStore: ObservableObject {
    let interactions = InteractionRequestStore()
    @Published private(set) var pending: [PendingResourcePermission] = [] {
        didSet { interactions.syncPermissions(pending) }
    }
    @Published private(set) var grants: [ResourcePermissionGrant] = []
    @Published private(set) var error: String?
    private(set) var revision: UInt64 = 0
    var onChange: (() -> Void)?
    var onRevocation: (() -> Void)?
    var isContextCurrent: ((ResourcePermissionContext) -> Bool)?
    let storageURL: URL
    // Revocation is ordered with the runner's final spawn admission, even off the main actor.
    private(set) var executionLease = ResourcePermissionLease()
    private var applicationLeases: [UUID: ResourcePermissionLease] = [:]
    private let protectedPaths: Set<String>
    private let protectedReadablePaths: Set<String>
    private let promptTimeout: TimeInterval
    private struct Registry: Codable { let version: Int; let grants: [ResourcePermissionGrant] }
    private struct Waiter {
        let request: ResourcePermissionRequest
        let displayed: [ResourcePermissionResource]
        let continuation: CheckedContinuation<ResourcePermissionResult, Never>
        let timeout: Task<Void, Never>
    }
    private var waiters: [UUID: Waiter] = [:]

    static var defaultStorageURL: URL {
        AppDirectories.root.appendingPathComponent("permissions/grants.json")
    }
    /// Oko's own stores and logins, current and legacy. No grant may name them, even under a broad parent folder.
    static func protectedFolders(agentHome: URL, userHome: URL) -> [URL] {
        let support = agentHome.deletingLastPathComponent()
        // The old stores are not loaded or migrated, but must remain private under a broad parent grant.
        let previousOkoSupport = userHome.appendingPathComponent("Library/Application Support/Oko")
        let previousSupport = userHome.appendingPathComponent("Library/Application Support/MacVoiceCompanion")
        let codexLegacy = support.appendingPathComponent("Codex")
        let primary = agentHome.standardizedFileURL == codexLegacy.standardizedFileURL ? [agentHome] : [agentHome, codexLegacy]
        return primary + [
                support.appendingPathComponent("permissions"),
                support.appendingPathComponent("harness"),
                support.appendingPathComponent("voice-models"),
                support.appendingPathComponent("Permissions"),
                support.appendingPathComponent("Harness"),
                support.appendingPathComponent("APIConnections"),
                support.appendingPathComponent("CLIProxyAPI"),
                userHome.appendingPathComponent(".codex"),
                userHome.appendingPathComponent("Library/Application Support/CompanionComputerUse"),
            ] +
            ["Codex", "Permissions", "Harness", "APIConnections", "CLIProxyAPI"].map { previousOkoSupport.appendingPathComponent($0) } +
            ["Codex", "Permissions", "Harness", "APIConnections", "CLIProxyAPI"].map { previousSupport.appendingPathComponent($0) }
    }

    static var defaultProtectedPaths: [URL] {
        let settings = AgentRuntimeSettings.standard, home = FileManager.default.homeDirectoryForCurrentUser
        // macOS names the preferences file after the bundle ID, which each builder chooses.
        let preferences = Bundle.main.bundleIdentifier.map { home.appendingPathComponent("Library/Preferences/\($0).plist") }
        return protectedFolders(agentHome: settings.home, userHome: home) + [preferences].compactMap { $0 }
    }

    static var defaultProtectedReadablePaths: [URL] {
        [Bundle.main.bundleURL]
    }

    init(storageURL: URL = ResourcePermissionStore.defaultStorageURL,
         protectedPaths: [URL] = ResourcePermissionStore.defaultProtectedPaths,
         protectedReadablePaths: [URL] = ResourcePermissionStore.defaultProtectedReadablePaths,
         promptTimeout: TimeInterval = 300) {
        self.storageURL = storageURL; self.promptTimeout = max(0.01, promptTimeout)
        self.protectedPaths = Set((protectedPaths + [storageURL.deletingLastPathComponent()]).flatMap {
            [$0.standardizedFileURL.path, $0.resolvingSymlinksInPath().standardizedFileURL.path]
        })
        self.protectedReadablePaths = Set(protectedReadablePaths.flatMap {
            [$0.standardizedFileURL.path, $0.resolvingSymlinksInPath().standardizedFileURL.path]
        })
        load()
    }

    func snapshot(conversationID: UUID) -> ResourcePermissionSnapshot {
        // This snapshot feeds command runners. App access is only usable at the native window boundary,
        // and clipboard and website grants only by the tools that ask for them.
        let effective = grants.filter { $0.resource.reachesCommands && ($0.scope == .always || $0.scope == .chat(conversationID)) && Self.validStoredResource($0.resource) }
        return .init(revision: revision, resources: effective.map(\.resource),
                     protectedReadOnly: protectedReadablePaths.subtracting(protectedPaths).sorted(), protectedDenied: protectedPaths.sorted())
    }

    func request(_ request: ResourcePermissionRequest) async -> ResourcePermissionResult {
        defer { request.lease.invalidate() }
        guard !Task.isCancelled, request.lease.isValid else { return .denied(.cancelled) }
        guard current(request.context) else { return .denied(.staleRequest) }
        guard request.targetIsCurrent() else { return .denied(.invalidRequest) }
        guard request.resources.allSatisfy(isPermittedTarget) else { return .denied(targetDenial(request)) }
        let missing = request.resources.filter { !covers($0, conversationID: request.context.conversationID) }
        if missing.isEmpty && request.question == nil { return granted(request) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, request.lease.isValid else { continuation.resume(returning: .denied(.cancelled)); return }
                guard current(request.context) else { continuation.resume(returning: .denied(.staleRequest)); return }
                let timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(self?.promptTimeout ?? 300)) } catch { return }
                    self?.finish(request.id, response: .denied(.timedOut))
                }
                waiters[request.id] = .init(request: request, displayed: missing, continuation: continuation, timeout: timer)
                let summary = missing.map(\.detail).joined(separator: "\n")
                if let question = request.question {
                    pending.append(.init(id: request.id, context: request.context, title: question, detail: "",
                        resourcesSummary: "", reason: nil, command: request.command, question: question, ask: question))
                } else if request.durations == .once {
                    // One thing, named as the person would say it. Nothing to expand but a website's address.
                    pending.append(.init(id: request.id, context: request.context, title: missing[0].title,
                        detail: missing[0].detail, resourcesSummary: "", reason: request.reason, command: nil,
                        ask: missing[0].ask, durations: .once, address: request.address))
                } else {
                pending.append(.init(id: request.id, context: request.context,
                    title: missing.count == 1 ? missing[0].title : "Resource access",
                    detail: missing.count == 1 ? missing[0].detail : "Access to \(missing.count) resources" +
                        (missing.contains(.network) ? " · Internet and local network" : ""),
                    resourcesSummary: summary, reason: request.reason, command: request.command,
                    ask: missing.count == 1 ? missing[0].ask : "Allow access to Resource access?"))
                }
                onChange?()
            }
        } onCancel: {
            request.lease.invalidate()
            Task { @MainActor [weak self] in self?.finish(request.id, response: .denied(.cancelled)) }
        }
    }

    func resolve(_ id: UUID, decision: ResourcePermissionDecision) {
        guard let waiter = waiters[id], interactions.latest?.id == id else { return }
        guard waiter.request.lease.isValid else { finish(id, response: .denied(.cancelled)); return }
        guard current(waiter.request.context) else { finish(id, response: .denied(.staleRequest)); return }
        guard waiter.request.targetIsCurrent() else { finish(id, response: .denied(.invalidRequest)); return }
        guard decision != .notNow else {
            let receipt = waiter.request.question != nil ? "Not done" : waiter.request.durations == .once ? "Not allowed" : "Access declined"
            finish(id, response: .denied(.userDeclined), receipt: receipt); return
        }
        if waiter.request.question != nil { finish(id, response: .granted([]), receipt: "Allowed"); return }
        // A once request is answered here and saves nothing. A chat request never offers Once.
        if waiter.request.durations == .once && decision != .always {
            guard waiter.request.resources.allSatisfy(isPermittedTarget) else {
                finish(id, response: .denied(targetDenial(waiter.request))); return
            }
            finish(id, response: .granted(waiter.request.resources), receipt: "Allowed once"); return
        }
        let decision = decision == .once ? ResourcePermissionDecision.thisChat : decision
        do {
            let committed = try waiter.request.lease.whileValid {
                guard waiter.request.resources.allSatisfy(isPermittedTarget) else { throw ResourcePermissionError.invalidRequest }
                let missing = waiter.request.resources.filter { !covers($0, conversationID: waiter.request.context.conversationID) }
                // Never promote an existing chat grant or grant a resource that wasn't on this card.
                guard Set(missing).isSubset(of: Set(waiter.displayed)) else { throw ResourcePermissionError.invalidRequest }
                try commit(missing, scope: decision == .always ? .always : .chat(waiter.request.context.conversationID), notify: false)
                return true
            } ?? false
            guard committed else { finish(id, response: .denied(.cancelled)); return }
            finish(id, response: granted(waiter.request), receipt: decision == .always ? "Always allowed" : "Allowed for this chat")
            resolveCoveredWaiters()
        } catch {
            self.error = error.localizedDescription
            finish(id, response: .denied((error as? ResourcePermissionError) == .storage ? .storageFailure : targetDenial(waiter.request)))
        }
    }

    func cancel(runID: UUID? = nil) {
        let ids = pending.filter { runID == nil || $0.context.runID == runID }.map(\.id)
        for id in ids { finish(id, response: .denied(.cancelled)) }
    }

    func addFile(_ url: URL, access: ResourcePermissionAccess, conversationID: UUID, decision: ResourcePermissionDecision) throws {
        guard decision != .notNow else { return }
        try commit([.file(url, access: access)], scope: decision == .always ? .always : .chat(conversationID))
    }

    func revoke(grantID: UUID) {
        guard let grant = grants.first(where: { $0.id == grantID }) else { return }
        let updated = grants.filter { $0.id != grantID }
        do {
            try persist(updated)
            if grant.resource.reachesCommands {
                executionLease.invalidate(); executionLease = .init()
                grants = updated; revision &+= 1; error = nil
                cancel(); onRevocation?()
            } else {
                // An app, the clipboard or a website: only requests about it are affected, never commands.
                applicationLeases.removeValue(forKey: grantID)?.invalidate()
                grants = updated; error = nil
                for id in waiters.values.filter({ $0.request.resources.contains(grant.resource) &&
                    (grant.scope == .always || grant.scope == .chat($0.request.context.conversationID)) }).map(\.request.id) {
                    finish(id, response: .denied(.revoked))
                }
            }
            onChange?()
        } catch {
            self.error = "Saved access could not be revoked. This grant remains active."
            if grant.resource.reachesCommands { cancel(); onRevocation?() }
            onChange?()
        }
    }

    // Bind the exact grant at decision time, before resuming the held call.
    // A later regrant of the same bundle cannot resurrect that call.
    private func granted(_ request: ResourcePermissionRequest) -> ResourcePermissionResult {
        if let app = request.resources.first, app.kind == .application {
            return applicationLease(for: app, context: request.context).map(ResourcePermissionResult.applicationGranted) ?? .denied(.revoked)
        }
        return .granted(request.resources)
    }

    private func applicationLease(for resource: ResourcePermissionResource, context: ResourcePermissionContext) -> ResourcePermissionLease? {
        guard resource.kind == .application, current(context),
              let grant = grants.first(where: { $0.resource == resource && ($0.scope == .always || $0.scope == .chat(context.conversationID)) }) else { return nil }
        if let lease = applicationLeases[grant.id] { return lease }
        let lease = ResourcePermissionLease(); applicationLeases[grant.id] = lease
        return lease
    }

    func current(_ context: ResourcePermissionContext) -> Bool { isContextCurrent?(context) ?? true }

    func allowsApplication(_ bundleID: String, context: ResourcePermissionContext) -> Bool {
        guard let resource = try? ResourcePermissionResource.application(bundleID: bundleID) else { return false }
        return allows(resource, context: context)
    }

    /// Whether a saved grant already covers this resource, so a request would not show a card.
    func allows(_ resource: ResourcePermissionResource, context: ResourcePermissionContext) -> Bool {
        current(context) && covers(resource, conversationID: context.conversationID)
    }

    private func targetDenial(_ request: ResourcePermissionRequest) -> ResourcePermissionDenial {
        request.resources.contains { resource in resource.isFileSystem && protectedPaths.union(protectedReadablePaths).contains {
            Self.contains($0, resource.path) || Self.contains($0, resource.resolvedPath)
        } } ? .restrictedResource : .invalidRequest
    }

    private func isPermittedTarget(_ resource: ResourcePermissionResource) -> Bool {
        guard Self.validStoredResource(resource) else { return false }
        return !resource.isFileSystem || !protectedPaths.union(protectedReadablePaths).contains { root in
            Self.contains(root, resource.path) || Self.contains(root, resource.resolvedPath)
        }
    }

    private func covers(_ resource: ResourcePermissionResource, conversationID: UUID) -> Bool {
        guard isPermittedTarget(resource) else { return false }
        return grants.contains { grant in
            guard (grant.scope == .always || grant.scope == .chat(conversationID)), Self.validStoredResource(grant.resource) else { return false }
            if !resource.isFileSystem { return grant.resource == resource }
            guard grant.resource.isFileSystem,
                  grant.resource.access == .write || resource.access == .read else { return false }
            let root = grant.resource.resolvedPath, path = resource.resolvedPath
            return grant.resource.kind == .folder ? Self.contains(root, path) : root == path
        }
    }

    private static func contains(_ root: String, _ path: String) -> Bool { root == "/" || path == root || path.hasPrefix(root + "/") }

    private func commit(_ resources: [ResourcePermissionResource], scope: ResourcePermissionScope, notify: Bool = true) throws {
        guard resources.allSatisfy(isPermittedTarget) else { throw ResourcePermissionError.protectedResource }
        var updated = grants
        for resource in resources where !updated.contains(where: { $0.scope == scope && $0.resource == resource }) {
            updated.append(.init(id: UUID(), resource: resource, scope: scope))
        }
        guard updated != grants else { return }
        try persist(updated)
        grants = updated; error = nil
        if resources.contains(where: \.reachesCommands) { revision &+= 1 }
        if notify { onChange?() }
    }

    private func finish(_ id: UUID, response: ResourcePermissionResult, receipt: String? = nil) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        if let receipt { interactions.recordReceipt(id, title: receipt) }
        waiter.request.lease.invalidate()
        waiter.timeout.cancel(); pending.removeAll { $0.id == id }
        waiter.continuation.resume(returning: response); onChange?()
    }

    private func resolveCoveredWaiters() {
        for id in pending.map(\.id) {
            guard let waiter = waiters[id], waiter.request.question == nil else { continue } // A grant never answers a question.
            guard waiter.request.lease.isValid else { finish(id, response: .denied(.cancelled)); continue }
            guard current(waiter.request.context) else { finish(id, response: .denied(.staleRequest)); continue }
            guard waiter.request.targetIsCurrent() else { finish(id, response: .denied(.invalidRequest)); continue }
            guard waiter.request.resources.allSatisfy(isPermittedTarget) else { finish(id, response: .denied(targetDenial(waiter.request))); continue }
            if waiter.request.resources.allSatisfy({ covers($0, conversationID: waiter.request.context.conversationID) }) {
                finish(id, response: granted(waiter.request))
            }
        }
    }

    private func persist(_ values: [ResourcePermissionGrant]) throws {
        let persistent = values.filter { $0.scope == .always }
        // A chat-only change must not depend on creating or rewriting disk state.
        guard persistent != grants.filter({ $0.scope == .always }) else { return }
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var info = stat()
            guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { throw ResourcePermissionError.storage }
            if lstat(storageURL.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { throw ResourcePermissionError.storage }
            }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(Registry(version: 1, grants: persistent)).write(to: storageURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch { throw ResourcePermissionError.storage }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let descriptor = open(storageURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { throw ResourcePermissionError.storage }
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
                  info.st_size > 0, info.st_size <= 1024 * 1024 else { throw ResourcePermissionError.storage }
            guard let data = try file.read(upToCount: 1024 * 1024 + 1), data.count <= 1024 * 1024 else { throw ResourcePermissionError.storage }
            let value = try JSONDecoder().decode(Registry.self, from: data)
            guard value.version == 1, value.grants.count <= 1024,
                  value.grants.allSatisfy({ $0.scope == .always && isPermittedTarget($0.resource) && Self.validStoredResource($0.resource) }) else { throw ResourcePermissionError.storage }
            grants = value.grants
        } catch { self.error = "Saved access could not be loaded. No saved access was restored." }
    }

    private static func validStoredResource(_ resource: ResourcePermissionResource) -> Bool {
        if resource.kind == .application {
            guard let id = resource.bundleID, let app = try? ResourcePermissionResource.application(bundleID: id) else { return false }
            return resource == app
        }
        guard resource.bundleID == nil else { return false }
        if resource.kind == .network { return resource == .network }
        if resource.kind == .clipboard { return resource == .clipboard }
        if resource.kind == .website { return (try? ResourcePermissionResource.website(resource.path)) == resource }
        guard let current = try? ResourcePermissionResource.file(URL(fileURLWithPath: resource.path), access: resource.access) else { return false }
        return current.resolvedPath == resource.resolvedPath && current.path == resource.path && current.kind == resource.kind
    }
}

private extension String { var nonempty: String? { isEmpty ? nil : self } }
