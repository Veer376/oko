import Foundation
import Darwin

/// Revocation is synchronous and never waits for an external AX call. Work past
/// the dispatch checkpoint may finish; subsequent units must check this lease.
final class ControlLease: @unchecked Sendable {
    let runID: UUID
    let policy: ComputerControlPolicy
    private let lock = NSLock()
    private var state = "active"
    init(runID: UUID, policy: ComputerControlPolicy) { self.runID = runID; self.policy = policy }
    func revoke() { lock.lock(); state = "revoked"; lock.unlock() }
    func pause() { lock.lock(); if state == "active" { state = "paused" }; lock.unlock() }
    func check(foreground: Bool = false, mutation: Bool = false) throws {
        lock.lock(); let current = state; lock.unlock()
        guard current == "active" || (current == "paused" && !mutation) else { throw ControlFailure(current, "Control session is \(current); no more input will be dispatched.") }
        guard !foreground || policy.foregroundAllowed else {
            throw ControlFailure("foreground_not_allowed", "Foreground control was not enabled for this accepted request.")
        }
    }
}

/// The journal is independent from connection lifetime. A lost response never
/// turns the same operation ID into permission to execute a second time.
final class ComputerControlService: @unchecked Sendable {
    static let shared = ComputerControlService(diagnostics: .shared)
    typealias Handler = @Sendable (ControlRequest, ControlLease) throws -> ControlReply
    private struct Entry { let request: ControlRequest; var result: ControlReply }
    private struct SessionEntry { let session: ControlSession; let lease: ControlLease }
    private let lock = NSLock()
    private let execution = DispatchQueue(label: "companion.control.execution", qos: .userInitiated)
    private let connections = DispatchQueue(label: "companion.control.connections", attributes: .concurrent)
    private let handler: Handler
    private let root: URL
    private let diagnostics: DiagnosticStore?
    private var sessions: [UUID: SessionEntry] = [:]
    private var journal: [UUID: [UUID: Entry]] = [:]
    private var sessionOrder: [UUID] = []
    private var listener: Int32 = -1
    private var listenerGeneration = UUID()
    private var socketDirectory: URL?
    private var endpoint = ""
    private var clients: Set<Int32> = []

    init(root: URL = CodexRuntimeSettings.standard.scratch.appendingPathComponent("ControlSessions"),
         diagnostics: DiagnosticStore? = nil, handler: Handler? = nil) {
        self.root = root; self.diagnostics = diagnostics
        if let handler { self.handler = handler }
        else {
            let native = NativeComputerControl(root: root)
            self.handler = { request, lease in try native.perform(request, lease: lease) }
        }
    }

    /// Called only for a dispatched turn, never for queued/preparing submissions.
    func begin(runID: UUID, policy: ComputerControlPolicy) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        guard sessions[runID] == nil else { throw ControlFailure("session_exists", "A control run identity cannot be reused.") }
        sessions.values.forEach { $0.lease.revoke() }
        if listener < 0 { try startLocked() }
        let token = UUID().uuidString + UUID().uuidString
        let session = ControlSession(runID: runID, token: token, socketPath: endpoint)
        let directory = root.appendingPathComponent(runID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("session.json")
        try JSONEncoder().encode(session).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        sessions[runID] = .init(session: session, lease: .init(runID: runID, policy: policy))
        journal[runID] = [:]; sessionOrder.append(runID)
        // Bounded in-memory recovery journal. Files follow the existing 24h scratch retention.
        while sessionOrder.count > 32 {
            let old = sessionOrder.removeFirst(); sessions.removeValue(forKey: old); journal.removeValue(forKey: old)
        }
        pruneLocked(excluding: [runID])
        return file
    }
    func revoke(_ runID: UUID) {
        lock.lock(); let lease = sessions[runID]?.lease; lock.unlock(); lease?.revoke()
    }
    func revokeAll() {
        lock.lock(); let leases = sessions.values.map(\.lease); lock.unlock(); leases.forEach { $0.revoke() }
    }
    func shutdown() {
        lock.lock()
        sessions.values.forEach { $0.lease.revoke() }
        let fd = listener; listener = -1; listenerGeneration = UUID()
        // serve() removes/closes descriptors under this same lock. Shutdown while
        // holding it prevents a completed client's FD being recycled before use.
        for client in clients { Darwin.shutdown(client, SHUT_RDWR) }
        let directory = socketDirectory; socketDirectory = nil
        lock.unlock()
        if fd >= 0 { Darwin.shutdown(fd, SHUT_RDWR); Darwin.close(fd) }
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }
    deinit { shutdown() }

    /// Also used by deterministic tests; peer UID is obtained by getpeereid in the server.
    func accept(_ request: ControlRequest, peerUID: uid_t, completion: @escaping @Sendable (ControlReply) -> Void) {
        lock.lock()
        guard peerUID == getuid(), let entry = sessions[request.session.runID],
              entry.session.token == request.session.token, entry.session.socketPath == request.session.socketPath else {
            lock.unlock(); completion(.refused("unauthorized", "Invalid control session or peer user.")); return
        }
        if request.command == "status" {
            let id = request.arguments["operationID"].text.flatMap(UUID.init(uuidString:))
            let result = id.flatMap { journal[entry.session.runID]?[$0]?.result } ?? .refused("unknown_operation", "No journal record. Do not infer that the action did not happen.")
            lock.unlock(); completion(result); return
        }
        if let prior = journal[entry.session.runID]?[request.operationID] {
            lock.unlock()
            completion(prior.request == request ? prior.result : .refused("operation_conflict", "Operation ID is already bound to different input.")); return
        }
        // Read-only status remains available after revocation, but no new operation does.
        do { try entry.lease.check() } catch {
            lock.unlock(); completion(Self.failure(error)); return
        }
        guard (journal[entry.session.runID]?.count ?? 0) < 1024 else {
            lock.unlock(); completion(.refused("operation_limit", "Start another request; this session's journal is full.")); return
        }
        journal[entry.session.runID]?[request.operationID] = Entry(request: request, result: .init(outcome: .running, code: "running", message: "Operation admitted. Query status; do not repeat with a new ID."))
        lock.unlock()
        execution.async { [self] in
            var result: ControlReply
            do { try entry.lease.check(); result = try handler(request, entry.lease) }
            catch { result = Self.failure(error) }
            if case .object(var evidence) = result.data {
                evidence["operation"] = .string(request.command)
                evidence["macOSVersion"] = .string(ComputerControlResources.macOSVersion)
                result.data = .object(evidence)
            }
            lock.lock(); journal[entry.session.runID]?[request.operationID]?.result = result; lock.unlock()
            diagnostics?.emit("controlOperation", subsystem: .control, context: .init(launchID: diagnostics?.launchID ?? UUID(), runID: entry.session.runID),
                              details: .init(outcome: result.outcome == .verified ? .completed : result.outcome == .refused ? .rejected : .incomplete,
                                  control: .init(operation: ControlExecutionDiagnostic.Operation(rawValue: request.command),
                                      applicationBundleID: result.data["target"]["bundleID"].text.map { String($0.prefix(256)) },
                                      macOSVersion: ComputerControlResources.macOSVersion, mechanism: result.mechanism,
                                      dispatchedUnits: result.dispatchedUnits)))
            completion(result)
        }
    }
    private static func failure(_ error: Error) -> ControlReply {
        if let error = error as? ControlFailure {
            return .init(outcome: error.possibleDispatch ? .indeterminate : .refused, code: error.code,
                         message: error.message, dispatchedUnits: error.possibleDispatch ? 1 : 0)
        }
        return .refused("control_failed", "Control operation failed before dispatch.")
    }
    private func startLocked() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cc-\(getuid())-\(UUID().uuidString.prefix(12))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("control.sock").path
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            try? FileManager.default.removeItem(at: directory)
            throw ControlFailure("socket_failed", "Could not create control socket.")
        }
        do {
            ControlSocketIO.configure(fd)
            guard try ControlSocketIO.withAddress(path, { Darwin.bind(fd, $0, $1) }) == 0, listen(fd, 8) == 0 else {
                throw ControlFailure("socket_failed", "Could not bind control socket.")
            }
            chmod(path, 0o600)
        } catch { Darwin.close(fd); try? FileManager.default.removeItem(at: directory); throw error }
        let generation = UUID()
        listenerGeneration = generation; listener = fd; endpoint = path; socketDirectory = directory
        connections.async { [weak self] in
            while true {
                guard self?.isServing(fd, generation: generation) == true else { return }
                let client = Darwin.accept(fd, nil, nil)
                guard client >= 0 else { if errno == EINTR { continue }; return }
                guard let self else { Darwin.close(client); return }
                lock.lock()
                guard listener == fd, listenerGeneration == generation, clients.count < 16 else { lock.unlock(); Darwin.close(client); continue }
                clients.insert(client); lock.unlock()
                connections.async { [weak self] in self?.serve(client) }
            }
        }
    }
    private func isServing(_ fd: Int32, generation: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }; return listener == fd && listenerGeneration == generation
    }
    private func serve(_ fd: Int32) {
        defer { lock.lock(); clients.remove(fd); lock.unlock(); Darwin.close(fd) }
        ControlSocketIO.configure(fd)
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return }
        do {
            let data = try ControlSocketIO.read(fd, limit: ControlSocketIO.requestLimit)
            let request = try JSONDecoder().decode(ControlRequest.self, from: data)
            let box = ControlReplyBox()
            accept(request, peerUID: uid) { box.finish($0) }
            // Connection timeout does not cancel admitted work or erase its journal.
            let result = box.wait(seconds: 25) ?? .init(outcome: .running, code: "running", message: "Operation continues; query status with the original operation ID.")
            try ControlSocketIO.write(JSONEncoder().encode(result), to: fd)
        } catch {
            try? ControlSocketIO.write(JSONEncoder().encode(Self.failure(error)), to: fd)
        }
    }
    private func pruneLocked(excluding active: Set<UUID>) {
        let manager = FileManager.default
        for url in (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey, .isSymbolicLinkKey])) ?? [] {
            guard let id = UUID(uuidString: url.lastPathComponent), !active.contains(id),
                  let v = try? url.resourceValues(forKeys: [.creationDateKey, .isSymbolicLinkKey]), v.isSymbolicLink != true,
                  let created = v.creationDate, Date().timeIntervalSince(created) > SceneArtifactStore.retention else { continue }
            try? manager.removeItem(at: url)
        }
    }
}

private final class ControlReplyBox: @unchecked Sendable {
    private let lock = NSLock(), ready = DispatchSemaphore(value: 0)
    private var value: ControlReply?
    func finish(_ value: ControlReply) { lock.lock(); self.value = value; lock.unlock(); ready.signal() }
    func wait(seconds: Double) -> ControlReply? {
        guard ready.wait(timeout: .now() + seconds) == .success else { return nil }
        lock.lock(); defer { lock.unlock() }; return value
    }
}
