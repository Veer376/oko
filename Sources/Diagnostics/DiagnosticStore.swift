import Foundation
import OSLog
import Darwin

/// Admission/sequence/health are lock-owned; all files and manifests are queue-owned.
/// Calls from owners enqueue bounded observations without waiting for disk or an actor.
final class DiagnosticStore: @unchecked Sendable {
    static var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || NSClassFromString("XCTest.XCTestCase") != nil
    }
    static var currentLaunchKind: DiagnosticLaunchKind {
        if ProcessInfo.processInfo.environment["OKO_BENCHMARK"] == "1"
            || ProcessInfo.processInfo.environment["OKO_LAUNCH_KIND"] == "benchmark" {
            return .benchmark
        }
        if isTestHost { return .testHost }
        return .app
    }
    static var defaultDirectory: URL { AppDirectories.root.appendingPathComponent("diagnostics", isDirectory: true) }
    /// Test hosts write to an isolated temporary journal so test runs never fill the user's 16 MiB budget.
    static var sharedDirectory: URL {
        if isTestHost {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("OkoTestDiagnostics", isDirectory: true)
                .appendingPathComponent(String(ProcessInfo.processInfo.processIdentifier), isDirectory: true)
        }
        return defaultDirectory
    }
    static let shared = DiagnosticStore(directory: sharedDirectory, continuousCapture: true)
    let directory: URL
    let launchID = UUID()
    let launchKind: DiagnosticLaunchKind
    private let started = ProcessInfo.processInfo.systemUptime
    private let build = DiagnosticBuild.current()
    private let limits: DiagnosticLimits
    private let continuousCapture: Bool
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "oko.diagnostics", qos: .utility)
    private let logger = Logger(subsystem: "dev.macvoicecompanion.prototype", category: "diagnostics")
    private var sequence: UInt64 = 0
    private var queuedRecords = 0
    private var queuedBytes = 0
    private var healthValue = DiagnosticHealth()
    private var admittedCapture: DiagnosticCaptureSummary?
    private var latestCapture: DiagnosticCaptureSummary?
    private var lastCaptureWriteFailure: Date?
    private let redactor = DiagnosticRedactor()
    private var components: [String: DiagnosticComponentSnapshot] = [:]
    private var mainHeartbeat: Date?
    private var processContentEligible: Set<UUID> = []
    private var sensitiveRequests: [UUID: Int] = [:]
    private var processContentRevision: UInt64 = 0
    private var statusScheduled = false // Lock-owned coalescing admission.
    /// Turn-level events kept in the 90-day / 32 MiB ledger so history and build comparison
    /// outlive the 7-day / 16 MiB full metadata journal without retaining per-frame audio/UI noise.
    static let ledgerEvents: Set<String> = [
        "captureStarted",
        "interactionStarted",
        "interactionSuperseded",
        "interactionStopped",
        "interactionFailed",
        "interactionCompleted",
        "recordingStopped",
        "transcriptionCompleted",
        "screenshotCaptured",
        "harnessRequestPrepared",
        "harnessModelCall",
        "harnessWebSearch",
        "harnessConsentAsked",
        "harnessConsentAnswered",
        "harnessCommandStart",
        "harnessCommandEnd",
        "harnessTurnSummary",
        "turnSummary",
        "turnAcknowledged",
        "turnSteered",
        "turnCompleted",
        "turnFailed",
        "turnCancelled",
        "speechRequested",
        "speechFirstAudio",
        "speechCompleted",
        "speechStopped",
        "toolCallStarted",
        "toolCallCompleted",
        "toolCallFailed",
        "cuaActionCompleted",
    ]
    // Queue-owned below.
    private var segment = 0
    private var segmentSize = 0
    private var ledgerSegment = 0
    private var ledgerSegmentSize = 0
    private var manifests: [UUID: DiagnosticCaptureManifest] = [:]
    private var timer: DispatchSourceTimer?
    private var spans: [String: (StaticString, OSSignpostIntervalState)] = [:]
    private let spanLock = NSLock()
    private let signposter = OSSignposter(subsystem: "dev.macvoicecompanion.prototype", category: "lifecycle")

    init(directory: URL, limits: DiagnosticLimits = .init(), now: @escaping @Sendable () -> Date = { Date() },
         continuousCapture: Bool = false, launchKind: DiagnosticLaunchKind = DiagnosticStore.currentLaunchKind) {
        self.directory = directory; self.limits = limits; self.now = now
        self.continuousCapture = continuousCapture; self.launchKind = launchKind
        queue.async { [self] in
            do { try prepare(directory); try recoverSessions(); try prune(); writeStatus() }
            catch { failedWrite() }
        }
        // Admit the first capture at launch, before any task can produce tool payloads.
        // Tests may use explicit captures by leaving continuousCapture disabled.
        if continuousCapture { _ = startCapture() }
    }
    deinit { timer?.cancel() }

    func context(interaction: UUID? = nil, conversation: UUID? = nil) -> DiagnosticContext {
        .init(launchID: launchID, interactionID: interaction, conversationID: conversation)
    }
    var health: DiagnosticHealth { lock.withLock { healthValue } }
    var captureSummary: DiagnosticCaptureSummary? { lock.withLock { admittedCapture ?? latestCapture } }
    // Continuous diagnostics retain text/tool evidence, not raw microphone samples.
    var recordsRawAudio: Bool { !continuousCapture }

    func startHeartbeat() {
        queue.async { [self] in
            guard timer == nil else { return }
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: 5)
            source.setEventHandler { [weak self] in self?.tick() }
            timer = source; source.resume()
        }
    }
    func mainActorAlive() { lock.withLock { mainHeartbeat = now() } }
    func observe(_ event: String, subsystem: DiagnosticSubsystem, context: DiagnosticContext? = nil, details: DiagnosticDetails) {
        lock.withLock {
            components[subsystem.rawValue] = .init(observedAt: now(), context: context ?? self.context(), details: details, event: event)
        }
        scheduleStatus()
    }
    func allowProcessContent(_ connection: UUID, _ allowed: Bool) {
        lock.withLock {
            processContentRevision &+= 1
            if allowed { processContentEligible.insert(connection) }
            else { processContentEligible.remove(connection) }
        }
    }
    func sensitiveRequest(_ connection: UUID, begin: Bool) {
        lock.withLock {
            processContentRevision &+= 1
            let count = max(0, (sensitiveRequests[connection] ?? 0) + (begin ? 1 : -1))
            if count == 0 { sensitiveRequests.removeValue(forKey: connection) }
            else { sensitiveRequests[connection] = count }
        }
    }
    func stderrPermit(_ context: DiagnosticContext) -> DiagnosticStderrPermit? {
        lock.withLock {
            guard let capture = admittedCapture else { return nil }
            if let connection = context.connectionID,
               !processContentEligible.contains(connection) || (sensitiveRequests[connection] ?? 0) > 0 { return nil }
            return .init(captureID: capture.id, revision: processContentRevision)
        }
    }

    var elapsedMilliseconds: Int { max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1000)) }

    func emit(_ event: String, subsystem: DiagnosticSubsystem, context: DiagnosticContext? = nil,
              details: DiagnosticDetails = .init(), failure: TraceFailure? = nil) {
        let timestamp = now(), ctx = context ?? self.context()
        lock.lock()
        let previous = components[subsystem.rawValue]
        var observed = details
        let sameOwner = previous?.context.connectionID == ctx.connectionID && previous?.context.recordingID == ctx.recordingID
        if sameOwner {
            if observed.phase == nil { observed.phase = previous?.details.phase }
            if observed.audio == nil { observed.audio = previous?.details.audio }
            if observed.queueCount == nil { observed.queueCount = previous?.details.queueCount }
            if observed.pendingCount == nil { observed.pendingCount = previous?.details.pendingCount }
            if observed.pid == nil { observed.pid = previous?.details.pid }
            if observed.running == nil { observed.running = previous?.details.running }
            if observed.visible == nil { observed.visible = previous?.details.visible }
            if observed.expanded == nil { observed.expanded = previous?.details.expanded }
        }
        // Obsolete packet observations belong in the timeline, not current resource state.
        let oldProcess = subsystem == .process && previous != nil && previous?.context.connectionID != ctx.connectionID && event != "processLaunching"
        if details.outcome != .discarded && !oldProcess {
            components[subsystem.rawValue] = .init(observedAt: timestamp, context: ctx, details: observed, event: event)
        }
        guard queuedRecords < limits.records else { healthValue.droppedRecords += 1; lock.unlock(); return }
        sequence += 1; queuedRecords += 1
        let record = DiagnosticRecord(timestamp: timestamp,
            elapsedMilliseconds: max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1_000)),
            sequence: sequence, context: ctx, subsystem: subsystem, event: event, details: details, failure: failure)
        // Dispatch while holding admission lock, so sequence and queue ordering agree.
        queue.async { [self] in
            defer { lock.withLock { queuedRecords -= 1 }; scheduleStatus() }
            do {
                let data: Data
                do { data = try encoder().encode(record) + Data([10]) }
                catch { lock.withLock { healthValue.encodingFailures += 1 }; return }
                try appendMetadata(data)
                if launchKind != .testHost && Self.ledgerEvents.contains(event) {
                    try appendLedger(data)
                }
            } catch { failedWrite() }
        }
        lock.unlock()
    }

    @discardableResult func startCapture() -> UUID? {
        lock.lock()
        guard admittedCapture == nil else { lock.unlock(); return nil }
        let summary = DiagnosticCaptureSummary(id: UUID(), state: .capturing,
            startedAt: now(), expiresAt: now().addingTimeInterval(limits.captureSeconds))
        admittedCapture = summary; latestCapture = summary
        queue.async { [self] in
            manifests[summary.id] = .init(launchID: launchID, capture: summary)
            do {
                try prepare(sessionDirectory(summary.id))
                try saveManifest(summary.id)
                try prune()
            } catch {
                failedWrite(); stopCapture(reason: "writeFailure", expectedID: summary.id)
            }
            writeStatus()
        }
        lock.unlock()
        emit("captureStarted", subsystem: .collection, details: .init(outcome: .started, launchKind: launchKind, build: build))
        return summary.id
    }

    func stopCapture(reason: String = "manual", expectedID: UUID? = nil) {
        lock.lock()
        guard var summary = admittedCapture, expectedID == nil || expectedID == summary.id else { lock.unlock(); return }
        admittedCapture = nil; summary.state = .finalizing; summary.endedAt = now(); summary.reason = reason
        if reason == "writeFailure" { lastCaptureWriteFailure = now() }
        latestCapture = summary
        let finalSummary = summary
        queue.async { [self] in
            guard var manifest = manifests[finalSummary.id] else { return }
            manifest.capture.endedAt = finalSummary.endedAt; manifest.capture.reason = reason
            manifest.capture.droppedBytes = max(manifest.capture.droppedBytes, finalSummary.droppedBytes)
            manifest.capture.state = (manifest.capture.droppedBytes > 0 || reason == "writeFailure" || reason == "byteLimit") ? .incomplete : .complete
            // Audio still open at cutoff is a bounded prefix, not a whole recording.
            if manifest.artifacts.contains(where: { $0.kind == "audio" && !$0.complete }) {
                manifest.capture.state = .incomplete
            }
            for index in manifest.artifacts.indices where manifest.artifacts[index].kind == "text" {
                manifest.artifacts[index].complete = true
            }
            manifests[finalSummary.id] = manifest
            lock.withLock { if latestCapture?.id == finalSummary.id { latestCapture = manifest.capture } }
            do { try saveManifest(finalSummary.id); try prune() } catch { failedWrite() }
            writeStatus()
        }
        lock.unlock()
        // Admit the next segment immediately after the previous finalizer is queued.
        // A failed filesystem waits for heartbeat retry, avoiding a tight write-failure loop.
        if continuousCapture && reason != "deleted" && reason != "manual" && reason != "writeFailure" {
            _ = startCapture()
        }
        emit("captureStopped", subsystem: .collection, details: .init(outcome: .completed))
    }

    func deleteContent() {
        stopCapture(reason: "deleted")
        queue.async { [self] in
            do {
                let root = directory.appendingPathComponent("sessions")
                if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
                manifests.removeAll(); lock.withLock { latestCapture = nil }; writeStatus()
            } catch { failedWrite() }
            // Delete past evidence without disabling collection of future failures.
            if continuousCapture { _ = startCapture() }
        }
    }

    func omitContent(bytes: Int, expectedCaptureID: UUID? = nil) {
        lock.withLock {
            healthValue.omissions += 1; healthValue.droppedContentBytes += max(0, bytes)
            if expectedCaptureID == nil || admittedCapture?.id == expectedCaptureID {
                admittedCapture?.droppedBytes += max(0, bytes)
            }
        }
    }

    /// No arbitrary provider envelopes are accepted; call sites select a known field.
    func content(_ text: String, kind: DiagnosticContentKind, context: DiagnosticContext, expectedCaptureID: UUID? = nil,
                 stderrPermit expectedPermit: DiagnosticStderrPermit? = nil) {
        guard !text.isEmpty else { return }
        guard let expectedID = lock.withLock({ admittedCapture?.id }),
              expectedCaptureID == nil || expectedCaptureID == expectedID else { return }
        if kind == .stderr, let connection = context.connectionID {
            guard lock.withLock({ processContentEligible.contains(connection) && (sensitiveRequests[connection] ?? 0) == 0 }) else { return }
        }
        if let expectedPermit, stderrPermit(context) != expectedPermit { return }
        let rawCount = text.utf8.count
        guard rawCount <= 65_536 else { omitContent(bytes: rawCount, expectedCaptureID: expectedID); return }
        // Tool payloads are structured JSON strings. Redacting the serialized
        // envelope as a single string can consume closing quotes and produce
        // malformed JSON (e.g. a code comment containing api_key=...). Redact
        // individual string values, then re-encode; never bypass redaction.
        let safe: String
        if kind == .toolCall || kind == .toolResult {
            func sanitized(_ value: Any, depth: Int = 0) -> Any {
                if depth > 16 { return "[OMITTED deep content]" }
                if let string = value as? String { return redactor.redact(string) }
                if let object = value as? [String: Any] {
                    return object.mapValues { sanitized($0, depth: depth + 1) }
                }
                if let array = value as? [Any] { return array.map { sanitized($0, depth: depth + 1) } }
                return value
            }
            guard let original = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
                  let encoded = try? JSONSerialization.data(withJSONObject: sanitized(original), options: [.sortedKeys]),
                  let result = String(data: encoded, encoding: .utf8) else {
                omitContent(bytes: rawCount, expectedCaptureID: expectedID); return
            }
            safe = result
        } else {
            safe = redactor.redact(text)
        }
        struct Row: Encodable { let timestamp: Date; let kind: DiagnosticContentKind; let context: DiagnosticContext; let text: String }
        guard let data = try? encoder().encode(Row(timestamp: now(), kind: kind, context: context, text: safe)) + Data([10]) else {
            lock.withLock { healthValue.encodingFailures += 1 }; return
        }
        enqueueContent(bytes: data.count, expectedID: expectedID, processRevision: expectedPermit?.revision,
                       allowRollover: continuousCapture && expectedCaptureID == nil && expectedPermit == nil &&
                           (kind == .toolCall || kind == .toolResult)) { [self] id, _ in
            guard var manifest = manifests[id] else { return }
            let file = sessionDirectory(id).appendingPathComponent("text.jsonl")
            try append(data, to: file)
            if let index = manifest.artifacts.firstIndex(where: { $0.id == "text" }) {
                manifest.artifacts[index].committedBytes += data.count
                var contexts = manifest.artifacts[index].contexts ?? [manifest.artifacts[index].context]
                if !contexts.contains(context) {
                    if contexts.count < 128 { contexts.append(context) }
                    else { manifest.artifacts[index].contextsTruncated = true }
                }
                manifest.artifacts[index].contexts = contexts
            } else {
                var artifact = DiagnosticArtifact(id: "text", kind: "text", file: "text.jsonl", context: context)
                artifact.committedBytes = data.count; manifest.artifacts.append(artifact)
            }
            manifest.capture.bytes += data.count; manifests[id] = manifest
            try saveManifest(id)
        }
    }

    /// Called on the existing conversion worker, never the CoreAudio tap. The offset
    /// is the recording's converted sample offset, so omitted chunks become explicit gaps.
    func pcm(_ data: Data, offset: Int, context: DiagnosticContext, expectedCaptureID: UUID? = nil) {
        guard !data.isEmpty, data.count.isMultiple(of: 2), let recording = context.recordingID else { return }
        enqueueContent(bytes: data.count + 44, expectedID: expectedCaptureID) { [self] id, _ in
            guard var manifest = manifests[id] else { return }
            let prefix = "audio-" + recording.uuidString
            let prior = manifest.artifacts.lastIndex(where: { $0.id.hasPrefix(prefix) })
            let contiguous = prior.map { !manifest.artifacts[$0].complete &&
                (manifest.artifacts[$0].frameOffset ?? 0) + (manifest.artifacts[$0].frameCount ?? 0) == offset } ?? false
            let index: Int
            if contiguous, let prior { index = prior }
            else {
                let number = manifest.artifacts.filter { $0.id.hasPrefix(prefix) }.count
                var artifact = DiagnosticArtifact(id: prefix + "-\(number)", kind: "audio",
                    file: prefix + "-\(number).wav", context: context)
                artifact.frameOffset = offset; artifact.frameCount = 0; artifact.gap = offset > 0
                manifest.artifacts.append(artifact); index = manifest.artifacts.count - 1
            }
            let url = sessionDirectory(id).appendingPathComponent(manifest.artifacts[index].file)
            if manifest.artifacts[index].committedBytes == 0 { try append(wavHeader(frames: 0), to: url) }
            try append(data, to: url)
            let frames = (manifest.artifacts[index].frameCount ?? 0) + data.count / 2
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: 0); try handle.write(contentsOf: wavHeader(frames: frames))
            manifest.artifacts[index].frameCount = frames
            manifest.artifacts[index].committedBytes = 44 + frames * 2
            manifest.capture.bytes += data.count + (contiguous ? 0 : 44)
            manifests[id] = manifest; try saveManifest(id)
        }
    }

    func finishAudio(context: DiagnosticContext, cancelled: Bool = false) {
        queue.async { [self] in
            for id in Array(manifests.keys) {
                guard var manifest = manifests[id] else { continue }
                guard manifest.capture.state == .capturing else { continue }
                for index in manifest.artifacts.indices where manifest.artifacts[index].kind == "audio" &&
                    manifest.artifacts[index].context.recordingID == context.recordingID {
                    manifest.artifacts[index].complete = !cancelled && !manifest.artifacts[index].gap
                }
                manifests[id] = manifest
                do { try saveManifest(id) } catch { failedWrite() }
            }
        }
    }

    private func enqueueContent(bytes: Int, expectedID: UUID? = nil, processRevision: UInt64? = nil,
                                allowRollover: Bool = false,
                                write: @escaping @Sendable (UUID, Date) throws -> Void) {
        lock.lock()
        guard var capture = admittedCapture, expectedID == nil || expectedID == capture.id else { lock.unlock(); return }
        guard processRevision == nil || processRevision == processContentRevision else { lock.unlock(); return }
        if now() >= capture.expiresAt || capture.bytes + bytes > limits.captureBytes {
            let reason = now() >= capture.expiresAt ? "expired" : "byteLimit"
            if !allowRollover {
                healthValue.droppedContentBytes += bytes; capture.droppedBytes += bytes; admittedCapture = capture
            }
            lock.unlock()
            stopCapture(reason: reason, expectedID: capture.id)
            if allowRollover {
                // Preserve the boundary event in the new segment. Never move
                // audio or process-stderr permits across capture generations.
                enqueueContent(bytes: bytes, processRevision: processRevision, write: write)
            }
            return
        }
        guard queuedBytes + bytes <= limits.backlogBytes else {
            healthValue.droppedContentBytes += bytes; capture.droppedBytes += bytes
            admittedCapture = capture; lock.unlock()
            emit("contentDropped", subsystem: .collection, details: .init(outcome: .dropped, byteCount: bytes)); return
        }
        capture.bytes += bytes; admittedCapture = capture; queuedBytes += bytes
        let id = capture.id, timestamp = now()
        queue.async { [self] in
            defer { lock.withLock { queuedBytes -= bytes }; scheduleStatus() }
            do { try write(id, timestamp) }
            catch {
                failedWrite()
                if var manifest = manifests[id] {
                    manifest.capture.droppedBytes += bytes; manifest.capture.reason = "writeFailure"
                    manifests[id] = manifest
                }
                stopCapture(reason: "writeFailure", expectedID: id)
            }
        }
        lock.unlock()
    }

    func span(_ name: StaticString, context: DiagnosticContext, begin: Bool) {
        let key = "\(name)-\(context.rpcID?.uuidString ?? context.playbackID?.uuidString ?? context.interactionID?.uuidString ?? context.runID?.uuidString ?? context.launchID.uuidString)"
        spanLock.withLock {
            if begin {
                if let previous = spans.removeValue(forKey: key) { signposter.endInterval(previous.0, previous.1) }
                if spans.count >= 256, let old = spans.keys.first, let previous = spans.removeValue(forKey: old) {
                    signposter.endInterval(previous.0, previous.1)
                }
                spans[key] = (name, signposter.beginInterval(name, id: signposter.makeSignpostID()))
            } else if let state = spans.removeValue(forKey: key) { signposter.endInterval(state.0, state.1) }
        }
    }

    func flush() async {
        await withCheckedContinuation { waiter in
            queue.async { [self] in
                // Include cutoff/failure finalizers scheduled by earlier admitted writes.
                queue.async { [self] in writeStatus(); waiter.resume() }
            }
        }
    }

    /// Snapshot committed prefixes on the file owner. Exporting does not stop capture.
    func exportBundle(to output: URL, sessionID: UUID? = nil) async throws {
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                struct Entry: Codable { let file: String; let bytes: Int; let kind: String }
                struct Manifest: Codable {
                    var schemaVersion = 2
                    let createdAt: Date
                    var complete: Bool
                    let contentIncluded: Bool
                    var files: [Entry] = []
                    var warnings: [String] = []
                    var sourceWatermarks: [Entry] = []
                }
                var manifest = Manifest(createdAt: now(), complete: true, contentIncluded: sessionID != nil)
                var createdOutput = false
                do {
                    guard !FileManager.default.fileExists(atPath: output.path) else { throw CocoaError(.fileWriteFileExists) }
                    try prepare(output); createdOutput = true; writeStatus()
                    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    for file in files where file.lastPathComponent.hasPrefix("events-") && file.pathExtension == "jsonl" {
                        let data = try Data(contentsOf: file)
                        let prefix = data.lastIndex(of: 10).map { Data(data[...$0]) } ?? Data()
                        if prefix.count != data.count { manifest.complete = false; manifest.warnings.append("partialTrailingRecord") }
                        try atomic(prefix, to: output.appendingPathComponent(file.lastPathComponent))
                        manifest.files.append(.init(file: file.lastPathComponent, bytes: prefix.count, kind: "metadata"))
                        manifest.sourceWatermarks.append(.init(file: file.lastPathComponent, bytes: prefix.count, kind: "metadata"))
                    }
                    let snapshot = try Data(contentsOf: directory.appendingPathComponent("status.json"))
                    try atomic(snapshot, to: output.appendingPathComponent("status.json"))
                    manifest.files.append(.init(file: "status.json", bytes: snapshot.count, kind: "status"))
                    let crashes = DiagnosticCrashEvidence.collect()
                    let crashData = try encoder().encode(crashes)
                    try atomic(crashData, to: output.appendingPathComponent("crashes.json"))
                    manifest.files.append(.init(file: "crashes.json", bytes: crashData.count, kind: "classifiedCrashMetadata"))
                    if !crashes.scanned { manifest.complete = false; manifest.warnings.append("crashReportsUnavailable") }
                    if crashes.reports.contains(where: { !$0.readable }) { manifest.complete = false; manifest.warnings.append("crashReportUnreadable") }
                    if let sessionID {
                        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
                        let capture = try decoder.decode(DiagnosticCaptureManifest.self,
                            from: Data(contentsOf: sessionDirectory(sessionID).appendingPathComponent("manifest.json")))
                        let folder = output.appendingPathComponent("content"); try prepare(folder)
                        for artifact in capture.artifacts {
                            guard artifact.file == URL(fileURLWithPath: artifact.file).lastPathComponent else { throw CocoaError(.fileReadNoPermission) }
                            let source = sessionDirectory(sessionID).appendingPathComponent(artifact.file)
                            guard try FileManager.default.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType == .typeRegular else {
                                throw CocoaError(.fileReadNoPermission)
                            }
                            let handle = try FileHandle(forReadingFrom: source); defer { try? handle.close() }
                            var data = try handle.read(upToCount: artifact.committedBytes) ?? Data()
                            if data.count != artifact.committedBytes { manifest.complete = false }
                            if artifact.kind == "audio", data.count >= 44 {
                                data = wavHeader(frames: (data.count - 44) / 2) + data.dropFirst(44)
                            }
                            try atomic(data, to: folder.appendingPathComponent(artifact.file))
                            manifest.files.append(.init(file: "content/" + artifact.file, bytes: data.count, kind: artifact.kind))
                            if !artifact.complete { manifest.complete = false }
                        }
                        try atomic(encoder().encode(capture), to: folder.appendingPathComponent("session.json"))
                        manifest.files.append(.init(file: "content/session.json", bytes: try encoder().encode(capture).count, kind: "session"))
                        if capture.capture.state != .complete { manifest.complete = false; manifest.warnings.append("captureIncomplete") }
                    }
                    let health = self.health
                    if health.writeFailures > 0 || health.droppedRecords > 0 || health.droppedContentBytes > 0 || health.encodingFailures > 0 || health.omissions > 0 || health.rotationFailures > 0 {
                        manifest.complete = false; manifest.warnings.append("collectionLoss")
                    }
                    try atomic(encoder().encode(manifest), to: output.appendingPathComponent("manifest.json"))
                    waiter.resume()
                } catch {
                    lock.withLock { healthValue.exportFailures += 1 }
                    manifest.complete = false; manifest.warnings.append("exportFailed")
                    if createdOutput { try? atomic(encoder().encode(manifest), to: output.appendingPathComponent("manifest.json")) }
                    waiter.resume(throwing: error)
                }
            }
        }
    }

    private func tick() {
        let expired = lock.withLock { admittedCapture.flatMap { now() >= $0.expiresAt ? $0.id : nil } }
        if let expired { stopCapture(reason: "expired", expectedID: expired) }
        if continuousCapture && lock.withLock({
            admittedCapture == nil && (lastCaptureWriteFailure.map { now().timeIntervalSince($0) >= 60 } ?? true)
        }) { _ = startCapture() }
        do { try prune() } catch { failedWrite() }
        writeStatus()
    }
    private func scheduleStatus() {
        let admitted = lock.withLock {
            guard !statusScheduled else { return false }
            statusScheduled = true; return true
        }
        guard admitted else { return }
        queue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
            guard let self else { return }
            lock.withLock { statusScheduled = false }; writeStatus()
        }
    }
    private func writeStatus() {
        let snapshot = lock.withLock {
            DiagnosticSnapshot(launchID: launchID, generatedAt: now(), writerHeartbeat: now(),
                mainActorHeartbeat: mainHeartbeat, build: build, health: healthValue, components: components,
                capture: admittedCapture ?? latestCapture)
        }
        do { try atomic(encoder().encode(snapshot), to: directory.appendingPathComponent("status.json")) }
        catch { failedWrite() }
    }
    private func failedWrite() {
        lock.withLock { healthValue.writeFailures += 1 }
        logger.error("Diagnostic write failed; evidence may be incomplete")
    }
    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    private func prepare(_ url: URL) throws {
        let fm = FileManager.default
        // A diagnostic root supplied by a caller must not be a symlink into another tree.
        if fm.fileExists(atPath: url.path), try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeSymbolicLink {
            throw CocoaError(.fileWriteNoPermission)
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    private func append(_ data: Data, to file: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path) {
            guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        guard try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileWriteNoPermission) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: data)
    }
    private func atomic(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".diagnostic-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try append(data, to: temporary)
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    private func appendMetadata(_ data: Data) throws {
        if segmentSize + data.count > limits.segmentBytes {
            segment += 1; segmentSize = 0
            do { try prune() } catch { lock.withLock { healthValue.rotationFailures += 1 }; throw error }
        }
        let url = directory.appendingPathComponent(String(format: "events-%@-%05d.jsonl", launchID.uuidString, segment))
        try append(data, to: url); segmentSize += data.count
    }
    private func appendLedger(_ data: Data) throws {
        if ledgerSegmentSize + data.count > limits.ledgerSegmentBytes {
            ledgerSegment += 1; ledgerSegmentSize = 0
            do { try pruneLedger() } catch { lock.withLock { healthValue.rotationFailures += 1 }; throw error }
        }
        let url = directory.appendingPathComponent(String(format: "ledger-%@-%05d.jsonl", launchID.uuidString, ledgerSegment))
        try append(data, to: url); ledgerSegmentSize += data.count
    }
    private func sessionDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent("sessions").appendingPathComponent(id.uuidString)
    }
    private func saveManifest(_ id: UUID) throws {
        guard let manifest = manifests[id] else { return }
        try atomic(encoder().encode(manifest), to: sessionDirectory(id).appendingPathComponent("manifest.json"))
    }
    private func recoverSessions() throws {
        let root = directory.appendingPathComponent("sessions")
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard let id = UUID(uuidString: url.lastPathComponent) else { continue }
            do {
                var manifest = try decoder.decode(DiagnosticCaptureManifest.self, from: Data(contentsOf: url.appendingPathComponent("manifest.json")))
                if manifest.capture.state == .capturing || manifest.capture.state == .finalizing {
                    manifest.capture.state = .incomplete; manifest.capture.endedAt = now(); manifest.capture.reason = "previousLaunchEnded"
                    manifests[id] = manifest; try saveManifest(id)
                }
            } catch { lock.withLock { healthValue.omissions += 1 } }
        }
    }
    private func prune() throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            .filter { ($0.lastPathComponent.hasPrefix("events-") && $0.pathExtension == "jsonl") || ["interactions.jsonl", "interactions.previous.jsonl"].contains($0.lastPathComponent) }
        var files: [(URL, Date, Int)] = []
        for url in urls {
            let value = try url.resourceValues(forKeys: keys)
            if value.isRegularFile == true { files.append((url, value.contentModificationDate ?? .distantPast, value.fileSize ?? 0)) }
        }
        files.sort { $0.1 < $1.1 }; var total = files.reduce(0) { $0 + $1.2 }
        for (url, date, size) in files where date < now().addingTimeInterval(-limits.metadataAge) || total > max(0, limits.metadataBytes - limits.segmentBytes) {
            // The current append target stays live; other segments can be evicted.
            if url.lastPathComponent == String(format: "events-%@-%05d.jsonl", launchID.uuidString, segment) { continue }
            try fm.removeItem(at: url); total -= size
        }
        try pruneLedger()
        let root = directory.appendingPathComponent("sessions")
        guard fm.fileExists(atPath: root.path) else { return }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var sessions: [(url: URL, id: UUID, date: Date, bytes: Int, complete: Bool)] = []
        for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard let id = UUID(uuidString: url.lastPathComponent),
                  let properties = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  properties.isDirectory == true, properties.isSymbolicLink != true else { continue }
            let manifest = try? decoder.decode(DiagnosticCaptureManifest.self, from: Data(contentsOf: url.appendingPathComponent("manifest.json")))
            let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
            let size = try children.reduce(0) { bytes, file in
                let properties = try file.resourceValues(forKeys: keys.union([.isSymbolicLinkKey]))
                return bytes + (properties.isRegularFile == true && properties.isSymbolicLink != true ? properties.fileSize ?? 0 : 0)
            }
            sessions.append((url, id, manifest?.capture.startedAt ?? properties.contentModificationDate ?? .distantPast,
                             size, manifest?.capture.state == .complete || manifest?.capture.state == .incomplete || manifest == nil))
        }
        sessions.sort { $0.complete == $1.complete ? $0.date < $1.date : $0.complete }
        var bytes = sessions.reduce(0) { $0 + $1.bytes }
        let activeID = lock.withLock { admittedCapture?.id }
        for session in sessions where session.id != activeID {
            if manifests[session.id]?.capture.state == .capturing { continue }
            if session.date < now().addingTimeInterval(-limits.contentAge) || bytes > max(0, limits.contentBytes - limits.captureBytes) {
                try fm.removeItem(at: session.url); bytes -= session.bytes; manifests.removeValue(forKey: session.id)
            }
        }
    }
    private func pruneLedger() throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            .filter { $0.lastPathComponent.hasPrefix("ledger-") && $0.pathExtension == "jsonl" }
        var files: [(URL, Date, Int)] = []
        for url in urls {
            let value = try url.resourceValues(forKeys: keys)
            if value.isRegularFile == true { files.append((url, value.contentModificationDate ?? .distantPast, value.fileSize ?? 0)) }
        }
        files.sort { $0.1 < $1.1 }; var total = files.reduce(0) { $0 + $1.2 }
        for (url, date, size) in files where date < now().addingTimeInterval(-limits.ledgerAge) || total > max(0, limits.ledgerBytes - limits.ledgerSegmentBytes) {
            if url.lastPathComponent == String(format: "ledger-%@-%05d.jsonl", launchID.uuidString, ledgerSegment) { continue }
            try fm.removeItem(at: url); total -= size
        }
    }
    private func wavHeader(frames: Int) -> Data {
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) { var little = value.littleEndian; withUnsafeBytes(of: &little) { data.append(contentsOf: $0) } }
        append(UInt32(36 + frames * 2)); data.append(Data("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(16_000)); append(UInt32(32_000)); append(UInt16(2)); append(UInt16(16)); data.append(Data("data".utf8)); append(UInt32(frames * 2))
        return data
    }
}
