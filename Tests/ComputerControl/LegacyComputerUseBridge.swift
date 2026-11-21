import Foundation
@testable import Oko

struct TestToolOutputFailure: Error, Sendable { let content: JSONValue }

struct TestToolContext: Sendable {
    let runID: UUID
    let threadID: String
    let turnID: String
    let toolCallID: UUID
    let diagnosticContext: DiagnosticContext?
    let diagnostics: DiagnosticStore?
    let permissionContext: ResourcePermissionContext?
    init(runID: UUID, threadID: String, turnID: String, toolCallID: UUID = UUID(),
         diagnosticContext: DiagnosticContext? = nil, diagnostics: DiagnosticStore? = nil,
         permissionContext: ResourcePermissionContext? = nil) {
        self.runID = runID; self.threadID = threadID; self.turnID = turnID
        self.toolCallID = toolCallID; self.diagnosticContext = diagnosticContext
        self.diagnostics = diagnostics; self.permissionContext = permissionContext
    }
    var diagnosticEnvelope: JSONValue {
        var fields: [String: JSONValue] = ["v": .integer(1), "runID": .string(runID.uuidString),
            "toolCallID": .string(toolCallID.uuidString)]
        if let id = diagnosticContext?.interactionID { fields["interactionID"] = .string(id.uuidString) }
        if let id = diagnosticContext?.submissionID { fields["submissionID"] = .string(id.uuidString) }
        return .object(fields)
    }
}

struct TestDynamicTool: Sendable {
    struct DirectAlias: Hashable, Sendable { let namespace: String; let name: String }
    let directAlias: DirectAlias?
    let legacyDirectAliases: [DirectAlias]
    let name: String
    let legacyNames: [String]
    let description: String
    let inputSchema: JSONValue
    let invoke: @Sendable (JSONValue, TestToolContext) async throws -> JSONValue
    init(name: String, legacyNames: [String] = [], directAlias: DirectAlias? = nil, legacyDirectAliases: [DirectAlias] = [],
         description: String, inputSchema: JSONValue,
         runWithContext: @escaping @Sendable (JSONValue, TestToolContext) async throws -> JSONValue) {
        self.name = name; self.directAlias = directAlias; self.legacyDirectAliases = legacyDirectAliases
        self.legacyNames = legacyNames; self.description = description; self.inputSchema = inputSchema
        self.invoke = runWithContext
    }
    var definition: JSONValue {
        .object(["type": .string("function"), "name": .string(name),
                 "description": .string(description), "inputSchema": inputSchema])
    }
    static func definitions(_ tools: [Self]) -> [JSONValue] { tools.map(\.definition) }
}

// Historical Node bridge, retained only for legacy transport qualification until slice 6.
import Foundation
@testable import Oko

/// Local admission is revoked synchronously by AppKit Stop, before actor hops.
/// The captured object belongs to one accepted run and is never renewed.
final class LegacyComputerUseRun: @unchecked Sendable {
    let id: UUID
    private let lock = NSLock()
    private var revoked = false
    init(id: UUID) { self.id = id }
    func revoke() { lock.lock(); revoked = true; lock.unlock() }
    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if revoked { throw ComputerUseFailure.retired }
    }
}

struct LegacyComputerControlPolicy: Codable, Equatable, Sendable {
    var foregroundAllowed = false
    var visualGroundingEnabled = false
    var enabled = true
}

/// One actor owns accepted-run bindings, the host capability and MCP process.
/// No capability is placed in model-authored code, tool schemas or diagnostics.
actor LegacyComputerUseBridge {
    private struct ConnectionKey: Equatable {
        let configuration: ComputerUseConfiguration
        let revision: Data?
    }
    private struct Connection {
        let id = UUID()
        let key: ConnectionKey
        let transport: ComputerUseTransport
        var admittedTurns = 0
    }
    private struct Disconnection {
        let id = UUID()
        let task: Task<Void, Error>
    }
    private struct Session {
        let run: LegacyComputerUseRun
        var transport: ComputerUseTransport?
        var connectionID: UUID?
        var lease: String?
        var admission: Task<String, Error>?
        var beginAttempted = false
        var retirement: Task<Void, Error>?
        var retirementID: UUID?
        var trace: ComputerUseTrace?
    }
    private let configuration: ComputerUseConfiguration
    private let maximumConnectionTurns: Int
    private var connection: Connection?
    private var disconnecting: Disconnection?
    private var registered: (run: LegacyComputerUseRun, policy: LegacyComputerControlPolicy)?
    private var session: Session?
    private var closed = false
    init(configuration: ComputerUseConfiguration, maximumConnectionTurns: Int = 4095) {
        precondition((1...4095).contains(maximumConnectionTurns))
        self.configuration = configuration
        self.maximumConnectionTurns = maximumConnectionTurns
    }

    nonisolated var tools: [TestDynamicTool] {
        [TestDynamicTool(name: "cua_repl_js", legacyNames: ["companion_js"], directAlias: .init(namespace: "cua_repl", name: "js"), legacyDirectAliases: [.init(namespace: "companion_cua", name: "js")], description: "Execute persistent JavaScript for this accepted turn. Start with await cua.rewriteDocumentation() for the installed runtime's actual API contract. Use cua.getApp(name) for native AX/screenshots/actions, and nodeRepl.write(value) or nodeRepl.emitImage(bytes) for output. Observe before input. Unknown effects must not be replayed. Unsupported capabilities refuse explicitly.",
            inputSchema: .object(["type": .string("object"), "additionalProperties": .bool(false),
                "properties": .object(["code": .object(["type": .string("string")]),
                    "timeout_ms": .object(["type": .string("integer"), "minimum": .integer(1), "maximum": .integer(90000)])]),
                "required": .array([.string("code")])]), runWithContext: { [self] arguments, context in
                    try await self.executeTool("js", arguments: arguments, context: context)
                }),
         TestDynamicTool(name: "cua_repl_js_reset", legacyNames: ["companion_js_reset"], directAlias: .init(namespace: "cua_repl", name: "js_reset"), legacyDirectAliases: [.init(namespace: "companion_cua", name: "js_reset")], description: "Clear this turn's JavaScript bindings and retire pending computer-use work. Already delivered effects may be unknown; never replay them.",
            inputSchema: .object(["type": .string("object"), "additionalProperties": .bool(false), "properties": .object([:])]),
            runWithContext: { [self] arguments, context in try await self.executeTool("js_reset", arguments: arguments, context: context) })]
    }
    private func executeTool(_ name: String, arguments: JSONValue, context: TestToolContext) async throws -> JSONValue {
        do { return try await execute(name, arguments: arguments, context: context) }
        catch let output as TestToolOutputFailure { throw output }
        catch {
            let issue: JSONValue
            if let failure = error as? ComputerUseIssue {
                issue = failure.wireValue
            } else {
                let cleanup = error as? ComputerUseFailure == .cleanupUnconfirmed
                issue = .object(["code": .string(cleanup ? "cleanup_unconfirmed" : "transport_failure"), "phase": .string(cleanup ? "cleanup" : "transport"), "delivery": .string("unknown"), "cleanup": .string("unconfirmed"), "recovery": .string(cleanup ? "reconnect" : "inspect_native_retirement"), "correlationID": .string(UUID().uuidString)])
            }
            let text = String(decoding: try JSONEncoder().encode(JSONValue.object(["error": issue])), as: UTF8.self)
            throw TestToolOutputFailure(content: .array([.object(["type": .string("inputText"), "text": .string(text)])]))
        }
    }
    func register(_ run: LegacyComputerUseRun, policy: LegacyComputerControlPolicy) throws {
        try run.check()
        guard registered == nil, !closed else { throw ComputerUseFailure.cleanupUnconfirmed }
        registered = (run, policy)
    }
    func begin(_ run: LegacyComputerUseRun, policy: LegacyComputerControlPolicy, trace: ComputerUseTrace? = nil) async throws {
        try run.check(); try Task.checkCancellation()
        if let pending = disconnecting {
            try await pending.task.value
            if disconnecting?.id == pending.id { disconnecting = nil }
            try run.check(); try Task.checkCancellation()
        }
        guard session == nil, disconnecting == nil, !closed else { throw ComputerUseFailure.cleanupUnconfirmed }
        var configuration = configuration
        var env = configuration.environment
        env["COMPANION_CUA_FOREGROUND"] = policy.foregroundAllowed ? "allow" : "deny"
        env["COMPANION_CUA_COORDINATES"] = policy.visualGroundingEnabled ? "allow" : "deny"
        configuration = .init(executable: configuration.executable, arguments: configuration.arguments, environment: env,
                              requestTimeout: configuration.requestTimeout, profileURL: configuration.profileURL)
        let launch = try configuration.launchSnapshot()
        configuration.requestTimeout = launch.requestTimeout
        let key = ConnectionKey(configuration: configuration, revision: launch.revision)
        session = Session(run: run, trace: trace)
        trace?.emit("computerUseAdmissionStarted", operation: .begin, outcome: .started)
        // Retiring a provisional session joins admission, so an in-flight
        // begin cannot mint an unrecorded capability after Stop closes a pipe.
        let admission = Task<String, Error> {
            let transport = try await self.transportForAdmission(run, key: key, trace: trace)
            try run.check()
            guard session?.run === run, session?.retirement == nil else { throw ComputerUseFailure.retired }
            session?.beginAttempted = true
            let response = try await transport.control("begin", fields: ["turnId": .string(run.id.uuidString), "ttlMs": .integer(600000)], trace: trace)
            guard session?.run === run, let lease = response["lease"].string,
                  lease.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else { throw ComputerUseFailure.invalidResponse }
            // Record exact identity before checking revocation. It conveys no
            // admission to execute; Stop needs it solely to remove authority.
            session?.lease = lease
            if connection?.id == session?.connectionID { connection?.admittedTurns += 1 }
            trace?.emit("computerUseHostBeginAcknowledged", operation: .begin, outcome: .completed)
            return lease
        }
        session?.admission = admission
        do {
            try await withTaskCancellationHandler {
                _ = try await admission.value
                try run.check(); try Task.checkCancellation()
                guard session?.run === run, session?.retirement == nil else { throw ComputerUseFailure.retired }
                trace?.emit("computerUseAdmissionCompleted", operation: .begin, outcome: .completed)
            } onCancel: { [self] in
                run.revoke()
                Task { try? await self.end(run, reason: "stop") }
            }
        } catch {
            trace?.emit("computerUseAdmissionFailed", operation: .begin, outcome: Task.isCancelled ? .cancelled : .failed, error: error)
            run.revoke()
            if let issue = error as? ComputerUseIssue, issue.delivery == "not_dispatched",
               session?.run === run, session?.lease == nil, session?.beginAttempted == false {
                // Trusted bootstrap failed before MCP startup and before turn
                // authority existed. Foreign/global cleanup may remain unconfirmed,
                // but this provisional connection never owned a host turn.
                // Its nonzero child exit must not create a local cleanup fence.
                let connectionID = session?.connectionID
                if let transport = session?.transport { try? await transport.close(trace: trace) }
                if connection?.id == connectionID { connection = nil }
                if session?.run === run { session = nil }
            } else { try? await end(run, reason: "stop") }
            throw error
        }
    }
    private func checkAdmission(_ run: LegacyComputerUseRun) throws {
        try run.check(); try Task.checkCancellation()
        guard !closed, session?.run === run, session?.retirement == nil else { throw ComputerUseFailure.retired }
    }
    private func transportForAdmission(_ run: LegacyComputerUseRun, key: ConnectionKey, trace: ComputerUseTrace?) async throws -> ComputerUseTransport {
        try checkAdmission(run)
        if let existing = connection {
            let reusable = await existing.transport.canReuse
            try checkAdmission(run)
            guard connection?.id == existing.id else { throw ComputerUseFailure.retired }
            if existing.key == key, existing.admittedTurns < maximumConnectionTurns, reusable {
                session?.transport = existing.transport; session?.connectionID = existing.id
            } else {
                // There is no active Session/lease on this old connection. Its
                // last host retirement was confirmed before it became reusable.
                try await closeIdleConnection(existing, trace: trace)
                try checkAdmission(run)
            }
        }
        if session?.transport == nil {
            let next = Connection(key: key, transport: ComputerUseTransport())
            connection = next
            session?.transport = next.transport; session?.connectionID = next.id
            try await next.transport.open(key.configuration, trace: trace)
            try checkAdmission(run)
        }
        // A profile replacement during bootstrap must not admit the old process.
        guard try key.configuration.launchRevision() == key.revision,
              let transport = session?.transport else { throw ComputerUseFailure.unavailable }
        return transport
    }
    private func closeIdleConnection(_ existing: Connection, trace: ComputerUseTrace? = nil) async throws {
        do { try await existing.transport.close(trace: trace) }
        catch {
            // An abnormal exit is safe to replace only here: the prior host
            // turn is already confirmed idle and the exact child was reaped.
            guard await existing.transport.childTerminationConfirmed else { throw error }
        }
        if connection?.id == existing.id { connection = nil }
    }
    func execute(_ name: String, arguments: JSONValue, context: TestToolContext) async throws -> JSONValue {
        let trace = context.diagnostics.flatMap { store in context.diagnosticContext.map { ComputerUseTrace(store: store, context: $0).child() } }
        let operation: ComputerUseExecutionDiagnostic.Operation = name == "js_reset" ? .reset : .js
        let started = ContinuousClock.now
        trace?.emit("computerUseToolStarted", operation: operation, outcome: .started)
        do {
            let content = try await perform(name, arguments: arguments, context: context, trace: trace)
            trace?.emit("computerUseToolCompleted", operation: operation, outcome: .completed, since: started)
            return content
        } catch {
            trace?.emit("computerUseToolFailed", operation: operation,
                outcome: Task.isCancelled || error as? ComputerUseFailure == .retired ? .cancelled : .failed, since: started, error: error)
            throw error
        }
    }
    private func perform(_ name: String, arguments: JSONValue, context: TestToolContext, trace: ComputerUseTrace?) async throws -> JSONValue {
        if session == nil, let pending = registered, pending.run.id == context.runID {
            guard pending.policy.enabled else { throw ComputerUseFailure.unavailable }
            try await begin(pending.run, policy: pending.policy, trace: trace)
        }
        if let pending = registered, pending.run.id == context.runID, let current = session, current.run !== pending.run { throw ComputerUseFailure.cleanupUnconfirmed }
        guard let current = session, current.run.id == context.runID, current.retirement == nil,
              let lease = current.lease, let transport = current.transport, !closed else { throw ComputerUseFailure.retired }
        try current.run.check(); try Task.checkCancellation()
        guard case .object(var fields) = arguments, fields["lease"] == nil,
              (name == "js" && Set(fields.keys).isSubset(of: ["code", "timeout_ms"])) || (name == "js_reset" && fields.isEmpty) else { throw ComputerUseFailure.invalidResponse }
        fields["lease"] = .string(lease)
        session?.trace = trace ?? current.trace
        let response: JSONValue
        do {
            response = try await withTaskCancellationHandler {
                try await transport.call(name, arguments: .object(fields), diagnosticEnvelope: context.diagnosticEnvelope, trace: trace)
            } onCancel: { [self, run = current.run] in
                run.revoke()
                Task { try? await self.end(run, reason: "stop") }
            }
        }
        catch { current.run.revoke(); try? await end(current.run, reason: "stop"); throw error }
        try current.run.check(); try Task.checkCancellation()
        guard session?.run === current.run, session?.retirement == nil else { throw ComputerUseFailure.retired }
        let content = try Self.content(response)
        if response["isError"] == .bool(true) { throw TestToolOutputFailure(content: content) }
        return content
    }
    func end(_ run: LegacyComputerUseRun, reason: String = "turn_end") async throws {
        run.revoke()
        let registeredHere = registered?.run === run
        if registeredHere { registered = nil }
        guard let current = session else { return }
        guard current.run === run else {
            if registeredHere { return } // Text-only run cannot retire an older fenced owner.
            throw ComputerUseFailure.retired
        }
        current.trace?.emit("computerUseRevoked", operation: .end, outcome: reason == "turn_end" ? .completed : .cancelled)
        if let retirement = current.retirement { return try await retirement.value }
        let attempt = UUID()
        let cleanupTrace = current.trace?.child(), started = ContinuousClock.now
        cleanupTrace?.emit("computerUseRetirementStarted", operation: .end, outcome: .started)
        let task = Task {
            var blocker: ComputerUseIssue?
            let admittedLease: String?
            do { admittedLease = try await current.admission?.value ?? current.lease }
            catch {
                // A zero exit code or vanished PID cannot establish retirement
                // when a host begin was sent but its receipt was lost.
                guard session?.run === run, session?.beginAttempted == false else {
                    throw ComputerUseFailure.cleanupUnconfirmed
                }
                let connectionID = session?.connectionID
                if let transport = session?.transport { try await transport.close(trace: cleanupTrace) }
                if connection?.id == connectionID { connection = nil }
                return
            }
            guard session?.run === run else { throw ComputerUseFailure.cleanupUnconfirmed }
            var acknowledged = admittedLease == nil && session?.beginAttempted == false
            if let lease = admittedLease {
                do {
                    guard let transport = session?.transport else { throw ComputerUseFailure.cleanupUnconfirmed }
                    let receipt = try await transport.control("end", fields: ["lease": .string(lease), "reason": .string(reason)], trace: cleanupTrace)
                    acknowledged = receipt["cleanup"] == .string("confirmed") && receipt["phase"] == .string("idle")
                    blocker = ComputerUseIssue(receipt["error"])
                } catch {
                    acknowledged = false
                    blocker = ComputerUseIssue(.object(["code": .string("cleanup_unconfirmed"), "phase": .string("cleanup"), "delivery": .string("unknown"), "cleanup": .string("unconfirmed"), "recovery": .string("inspect_native_retirement"), "correlationID": .string(UUID().uuidString)]))
                }
            }
            // Preserve the independent control lane and exact lease for an
            // explicit retry. Closing here would destroy the recovery route.
            guard acknowledged else {
                if let blocker { throw blocker }
                throw ComputerUseFailure.cleanupUnconfirmed
            }
            // Host retirement reset the evaluator and its native
            // generation. Only the idle MCP transport survives for another run.
        }
        session?.retirement = task
        session?.retirementID = attempt
        do {
            try await task.value
            cleanupTrace?.emit("computerUseRetirementCompleted", operation: .end, outcome: .completed, since: started)
            if session?.run === run, session?.retirementID == attempt { session = nil }
        } catch {
            cleanupTrace?.emit("computerUseRetirementFailed", operation: .end, outcome: .incomplete, since: started, error: error)
            // Join while pending; a completed failure is not a permanent cache.
            if session?.run === run, session?.retirementID == attempt {
                session?.retirement = nil; session?.retirementID = nil
            }
            if let issue = error as? ComputerUseIssue { throw issue }
            throw ComputerUseFailure.cleanupUnconfirmed
        }
    }
    func shutdown() async throws {
        closed = true
        try await disconnect()
    }
    func retireCurrent() async throws {
        if let run = session?.run ?? registered?.run { try await end(run, reason: "stop") }
    }
    func disconnect() async throws {
        if let disconnecting { return try await disconnecting.task.value }
        let run = session?.run ?? registered?.run
        run?.revoke()
        let task = Task {
            if let run { try await self.end(run, reason: "stop") }
            guard self.session == nil else { throw ComputerUseFailure.cleanupUnconfirmed }
            if let existing = self.connection { try await self.closeIdleConnection(existing) }
        }
        let pending = Disconnection(task: task)
        disconnecting = pending
        defer { if disconnecting?.id == pending.id { disconnecting = nil } }
        try await task.value
    }
    func reconnect() async throws -> String {
        try await disconnect()
        guard session == nil, !closed else { throw ComputerUseFailure.cleanupUnconfirmed }
        let probe = ComputerUseTransport()
        do {
            var configuration = configuration
            configuration.requestTimeout = try configuration.launchSnapshot().requestTimeout
            try await probe.open(configuration)
            let response = try await probe.call("get_status", arguments: .object([:]))
            try await probe.close()
            if response["isError"] == .bool(true) { throw ComputerUseFailure.unavailable }
            return response["content"].array.first?["text"].string ?? "Connected"
        } catch { try? await probe.close(); throw error }
    }
    private static func content(_ response: JSONValue) throws -> JSONValue {
        guard case .array(let blocks) = response["content"], blocks.count <= 256 else { throw ComputerUseFailure.invalidResponse }
        var items: [JSONValue] = try blocks.map { block in
            if block["type"] == .string("text"), let text = block["text"].string {
                return .object(["type": .string("inputText"), "text": .string(text)])
            }
            if block["type"] == .string("image"), let mime = block["mimeType"].string,
               ["image/png", "image/jpeg", "image/webp"].contains(mime), let data = block["data"].string,
               Data(base64Encoded: data) != nil {
                return .object(["type": .string("inputImage"), "imageUrl": .string("data:\(mime);base64,\(data)")])
            }
            throw ComputerUseFailure.invalidResponse
        }
        // Preserve delivery/effect and capture-health distinctions carried by
        // MCP structuredContent; completion alone is not an observed effect.
        if case .object = response["structuredContent"] {
            let data = try JSONEncoder().encode(JSONValue.object(["computerUse": response["structuredContent"]]))
            guard let text = String(data: data, encoding: .utf8) else { throw ComputerUseFailure.invalidResponse }
            items.append(.object(["type": .string("inputText"), "text": .string(text)]))
        }
        return .array(items)
    }
}
