import Darwin
import Foundation

/// Fully hydrated conversation returned when resuming or opening a persisted thread.
struct LoadedConversation: Sendable {
    var meta: ThreadMetaPayload
    var history: HarnessHistory
    var callIDs: Set<String>
    var timeline: [AgentTimelineItem]
    var turns: [AgentTurnInfo]
    var nextOrdinal: Int
    var repairedTruncatedTail: Bool
    var recoveredDanglingCalls: Int
}

/// Append-only JSONL conversation store with an atomic `index.json` cache and
/// content-addressed `media/` blobs.
actor ConversationStore {
    static let standard = ConversationStore(root: AppDirectories.root.appendingPathComponent("History", isDirectory: true))
    static let maxLineBytes = 4 * 1024 * 1024 // 4 MiB per-line safety cap

    let root: URL
    let sessionsDirectory: URL
    let indexURL: URL
    let media: ConversationMediaStore

    private var index: ConversationIndex
    private var loadedIndex = false
    private var nextOrdinals: [UUID: Int] = [:]

    init(root: URL) {
        self.root = root
        self.sessionsDirectory = root.appendingPathComponent("sessions", isDirectory: true)
        self.indexURL = root.appendingPathComponent("index.json")
        self.media = ConversationMediaStore(directory: root.appendingPathComponent("media", isDirectory: true))
        self.index = ConversationIndex()
    }

    // MARK: - Fast Index Queries (O(1), never reads JSONL files)

    func listSummaries() async -> [AgentChatSummary] {
        await ensureIndexLoaded()
        return index.threads
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.summary)
    }

    func listRecords(runtimeHome: String) async -> [AgentChatRecord] {
        await ensureIndexLoaded()
        return index.threads
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { entry in
                AgentChatRecord(
                    conversation: AgentConversation(
                        id: entry.id,
                        threadID: entry.threadID,
                        runtimeHome: runtimeHome,
                        workspace: entry.workspace
                    ),
                    preview: entry.title.isEmpty ? entry.preview : entry.title,
                    updatedAt: entry.updatedAt
                )
            }
    }

    func searchSummaries(query: String) async -> [AgentChatSummary] {
        await ensureIndexLoaded()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return index.threads
            .filter { entry in
                trimmed.isEmpty ||
                entry.title.localizedCaseInsensitiveContains(trimmed) ||
                entry.preview.localizedCaseInsensitiveContains(trimmed) ||
                entry.workspace.localizedCaseInsensitiveContains(trimmed)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.summary)
    }

    func selectedConversationID() async -> UUID? {
        await ensureIndexLoaded()
        return index.selectedID
    }

    func setSelectedConversationID(_ id: UUID?) async {
        await ensureIndexLoaded()
        guard index.selectedID != id else { return }
        index.selectedID = id
        try? saveIndexAtomically()
    }

    func entry(for id: UUID) async -> ConversationIndexEntry? {
        await ensureIndexLoaded()
        return index.threads.first { $0.id == id }
    }

    func threadFileURL(for id: UUID) async -> URL? {
        await ensureIndexLoaded()
        if let entry = index.threads.first(where: { $0.id == id }) {
            let url = root.appendingPathComponent(entry.file)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return findSessionFileOnDisk(for: id)
    }

    // MARK: - Thread Creation & Incremental Appends

    @discardableResult
    func ensureThread(meta: ThreadMetaPayload) async throws -> URL {
        await ensureIndexLoaded()
        if let existing = index.threads.first(where: { $0.id == meta.id }) {
            let url = root.appendingPathComponent(existing.file)
            if FileManager.default.fileExists(atPath: url.path) {
                if nextOrdinals[meta.id] == nil {
                    nextOrdinals[meta.id] = Self.scanNextOrdinal(at: url)
                }
                return url
            }
        }
        try ensureRootDirectories()
        let relative = Self.relativeSessionPath(id: meta.id, createdAt: meta.createdAt)
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        nextOrdinals[meta.id] = 0
        try appendEnvelope(type: ConversationRecordType.threadMeta, payload: ConversationCodec.encodePayload(meta),
                           to: url, conversationID: meta.id, sync: true)
        let size = Self.fileSize(at: url)
        let entry = ConversationIndexEntry(
            id: meta.id,
            threadID: meta.threadID,
            file: relative,
            workspace: meta.workspace,
            title: "",
            preview: "",
            model: meta.model,
            effort: meta.effort,
            createdAt: meta.createdAt,
            updatedAt: meta.createdAt,
            turnCount: 0,
            lastStatus: "inProgress",
            byteSize: size
        )
        index.threads.removeAll { $0.id == meta.id }
        index.threads.append(entry)
        index.selectedID = meta.id
        try saveIndexAtomically()
        return url
    }

    func appendTurnStarted(_ payload: TurnStartedPayload, conversationID: UUID) async throws {
        guard let url = await threadFileURL(for: conversationID) else { return }
        try appendEnvelope(type: ConversationRecordType.turnStarted,
                           payload: ConversationCodec.encodePayload(payload),
                           to: url, conversationID: conversationID, sync: true)
        updateIndexEntry(conversationID: conversationID, fileURL: url) { entry in
            entry.updatedAt = payload.startedAt
            entry.model = payload.model
            entry.effort = payload.effort
            entry.turnCount += 1
            entry.lastStatus = "inProgress"
        }
    }

    func appendUserMessage(turnID: String, itemID: String, text: String, steered: Bool = false,
                           skills: [AgentSkill], attachments: [AgentAttachment],
                           modelInput: JSONValue, capturedPartIndices: Set<Int>,
                           timelineItem: AgentTimelineItem, conversationID: UUID) async throws {
        guard let url = await threadFileURL(for: conversationID) else { return }
        let sanitizedInput = ConversationTextSanitizer.sanitize(modelInput)
        let externalized = try await media.externalizeImages(
            in: sanitizedInput,
            capturedParts: capturedPartIndices,
            defaultRole: .userAttachment
        )
        let cleanText = ConversationTextSanitizer.sanitize(text)
        let payload = UserMessagePayload(
            turnID: turnID,
            itemID: itemID,
            text: cleanText,
            steered: steered,
            skills: skills,
            attachments: attachments,
            modelInput: externalized,
            capturedPartIndices: capturedPartIndices.sorted(),
            timelineItem: PersistedTimelineItem(timelineItem)
        )
        try appendEnvelope(type: ConversationRecordType.userMessage,
                           payload: ConversationCodec.encodePayload(payload),
                           to: url, conversationID: conversationID, sync: false)
        updateIndexEntry(conversationID: conversationID, fileURL: url) { entry in
            entry.updatedAt = Date()
            if entry.preview.isEmpty {
                let fallback = cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
                entry.preview = String((fallback.isEmpty ? "Attachments" : fallback).prefix(120))
            }
            if entry.title.isEmpty {
                let firstLine = cleanText
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty } ?? ""
                entry.title = String((firstLine.isEmpty ? "Attachments" : firstLine).prefix(80))
            }
        }
    }

    func appendModelItems(turnID: String, rawItems: [JSONValue], timelineItems: [AgentTimelineItem], conversationID: UUID) async throws {
        guard !rawItems.isEmpty || !timelineItems.isEmpty else { return }
        guard let url = await threadFileURL(for: conversationID) else { return }
        var externalizedRaw: [JSONValue] = []
        externalizedRaw.reserveCapacity(rawItems.count)
        for item in rawItems {
            let clean = ConversationTextSanitizer.sanitize(item)
            externalizedRaw.append(try await media.externalizeImages(in: clean, defaultRole: .toolOutputImage))
        }
        let payload = ModelItemPayload(
            turnID: turnID,
            rawItems: externalizedRaw,
            timelineItems: timelineItems.map(PersistedTimelineItem.init)
        )
        try appendEnvelope(type: ConversationRecordType.modelItem,
                           payload: ConversationCodec.encodePayload(payload),
                           to: url, conversationID: conversationID, sync: false)
        updateIndexEntry(conversationID: conversationID, fileURL: url) { entry in
            entry.updatedAt = Date()
        }
    }

    func appendToolOutput(turnID: String, callID: String, toolName: String,
                          rawOutput: JSONValue, timelineItem: AgentTimelineItem?,
                          conversationID: UUID) async throws {
        guard let url = await threadFileURL(for: conversationID) else { return }
        let (cappedOutput, truncated) = Self.capToolOutput(rawOutput)
        let externalized = try await media.externalizeImages(in: cappedOutput, defaultRole: .toolOutputImage)
        let payload = ToolOutputPayload(
            turnID: turnID,
            callID: callID,
            toolName: toolName,
            rawOutput: externalized,
            truncated: truncated,
            timelineItem: timelineItem.map(PersistedTimelineItem.init)
        )
        try appendEnvelope(type: ConversationRecordType.toolOutput,
                           payload: ConversationCodec.encodePayload(payload),
                           to: url, conversationID: conversationID, sync: false)
        updateIndexEntry(conversationID: conversationID, fileURL: url) { entry in
            entry.updatedAt = Date()
        }
    }

    func appendTurnEnded(_ payload: TurnEndedPayload, conversationID: UUID) async throws {
        guard let url = await threadFileURL(for: conversationID) else { return }
        var clean = payload
        clean.finalText = payload.finalText.map(ConversationTextSanitizer.sanitize)
        clean.error = payload.error.map(ConversationTextSanitizer.sanitize)
        try appendEnvelope(type: ConversationRecordType.turnEnded,
                           payload: ConversationCodec.encodePayload(clean),
                           to: url, conversationID: conversationID, sync: true)
        updateIndexEntry(conversationID: conversationID, fileURL: url) { entry in
            entry.updatedAt = clean.completedAt
            entry.lastStatus = clean.status
        }
    }

    func appendThreadSettings(_ payload: ThreadSettingsPayload, conversationID: UUID) async throws {
        guard let url = await threadFileURL(for: conversationID) else { return }
        try appendEnvelope(type: ConversationRecordType.threadSettings,
                           payload: ConversationCodec.encodePayload(payload),
                           to: url, conversationID: conversationID, sync: false)
        updateIndexEntry(conversationID: conversationID, fileURL: url) { entry in
            if let model = payload.model { entry.model = model }
            if let effort = payload.effort { entry.effort = effort }
            if let title = payload.title, !title.isEmpty { entry.title = String(title.prefix(80)) }
            entry.updatedAt = Date()
        }
    }

    // MARK: - Loading, Hydration & Crash Recovery

    func load(conversationID: UUID) async throws -> LoadedConversation {
        await ensureIndexLoaded()
        guard let url = await threadFileURL(for: conversationID) else {
            throw AgentError.localRequestFailed("This conversation could not be found on disk.")
        }
        let scan = try Self.readJSONLLines(at: url, repairTruncatedTail: true)
        let decoder = ConversationCodec.makeDecoder()

        var meta: ThreadMetaPayload?
        var maxOrdinal = -1
        var rawTranscript: [(value: JSONValue, isUser: Bool, capturedParts: Set<Int>)] = []
        var callIDs: Set<String> = []
        var seenCallIDsInOrder: [String] = []
        var completedCallIDs: Set<String> = []
        var timeline: [AgentTimelineItem] = []
        var turns: [AgentTurnInfo] = []
        var openTurnID: String?
        var defaultWorkspace = AgentRuntimeSettings.standard.scratch.path

        for lineData in scan.lines {
            // Parse as generic JSON object first so unknown record types still advance ordinal (Codex #43142/#44417)
            guard let json = try? decoder.decode(JSONValue.self, from: lineData),
                  case .object(let fields) = json else {
                continue
            }
            if case .integer(let ord) = fields["ordinal"] {
                maxOrdinal = max(maxOrdinal, ord)
            }
            guard let envelope = try? decoder.decode(ConversationEnvelope.self, from: lineData) else {
                continue
            }
            switch envelope.type {
            case ConversationRecordType.threadMeta:
                if let decoded = try? ConversationCodec.decodePayload(ThreadMetaPayload.self, from: envelope.payload) {
                    meta = decoded
                    defaultWorkspace = decoded.workspace
                }
            case ConversationRecordType.turnStarted:
                if let started = try? ConversationCodec.decodePayload(TurnStartedPayload.self, from: envelope.payload) {
                    // If a prior turn never ended, close it as interrupted before opening the next one.
                    if let previous = openTurnID {
                        Self.closeTurn(previous, status: "interrupted", completedAt: started.startedAt, durationMS: nil, turns: &turns, timeline: &timeline)
                    }
                    openTurnID = started.turnID
                    defaultWorkspace = started.workspace
                    turns.append(AgentTurnInfo(id: started.turnID, status: "inProgress", startedAt: started.startedAt))
                }
            case ConversationRecordType.userMessage:
                if let msg = try? ConversationCodec.decodePayload(UserMessagePayload.self, from: envelope.payload) {
                    let captured = Set(msg.capturedPartIndices)
                    rawTranscript.append((value: msg.modelInput, isUser: true, capturedParts: captured))
                    let turn = turns.last { $0.id == msg.turnID }
                    timeline.append(msg.timelineItem.timelineItem(turn: turn, defaultWorkspace: defaultWorkspace))
                }
            case ConversationRecordType.modelItem:
                if let batch = try? ConversationCodec.decodePayload(ModelItemPayload.self, from: envelope.payload) {
                    for raw in batch.rawItems {
                        rawTranscript.append((value: raw, isUser: false, capturedParts: []))
                        if raw["type"].string == "function_call", let cid = raw["call_id"].string, !cid.isEmpty {
                            callIDs.insert(cid)
                            seenCallIDsInOrder.append(cid)
                        }
                    }
                    let turn = turns.last { $0.id == batch.turnID }
                    for item in batch.timelineItems {
                        timeline.append(item.timelineItem(turn: turn, defaultWorkspace: defaultWorkspace))
                    }
                }
            case ConversationRecordType.toolOutput:
                if let out = try? ConversationCodec.decodePayload(ToolOutputPayload.self, from: envelope.payload) {
                    callIDs.insert(out.callID)
                    completedCallIDs.insert(out.callID)
                    rawTranscript.append((value: out.rawOutput, isUser: false, capturedParts: []))
                    if let item = out.timelineItem {
                        let turn = turns.last { $0.id == out.turnID }
                        timeline.append(item.timelineItem(turn: turn, defaultWorkspace: defaultWorkspace))
                    }
                }
            case ConversationRecordType.turnEnded:
                if let ended = try? ConversationCodec.decodePayload(TurnEndedPayload.self, from: envelope.payload) {
                    if openTurnID == ended.turnID { openTurnID = nil }
                    Self.closeTurn(ended.turnID, status: ended.status, completedAt: ended.completedAt,
                                   durationMS: ended.durationMS, turns: &turns, timeline: &timeline)
                    if ended.status == "failed", let error = ended.error, !error.isEmpty {
                        timeline.append(AgentTimelineItem(
                            id: ended.turnID + ":failure",
                            turnID: ended.turnID,
                            itemID: "failure",
                            kind: .notice,
                            title: "Request failed",
                            text: error,
                            status: "failed",
                            workspace: defaultWorkspace,
                            turn: turns.last { $0.id == ended.turnID }
                        ))
                    }
                }
            case ConversationRecordType.threadSettings:
                if let settings = try? ConversationCodec.decodePayload(ThreadSettingsPayload.self, from: envelope.payload) {
                    if let model = settings.model { meta?.model = model }
                    if let effort = settings.effort { meta?.effort = effort }
                }
            case ConversationRecordType.compaction:
                if let compaction = try? ConversationCodec.decodePayload(CompactionPayload.self, from: envelope.payload) {
                    rawTranscript = compaction.replacementItems.map { (value: $0, isUser: false, capturedParts: []) }
                }
            default:
                // Unknown record type: preserved ordinal above, ignore payload safely.
                break
            }
        }

        // Recover missing/corrupt line-0 thread_meta from filename & filesystem attributes (Codex #24425)
        let resolvedMeta: ThreadMetaPayload
        if let meta {
            resolvedMeta = meta
        } else {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let created = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date) ?? Date()
            let existing = index.threads.first { $0.id == conversationID }
            resolvedMeta = ThreadMetaPayload(
                id: conversationID,
                threadID: existing?.threadID ?? ("oko-" + conversationID.uuidString.lowercased()),
                createdAt: existing?.createdAt ?? created,
                workspace: existing?.workspace ?? defaultWorkspace,
                model: existing?.model ?? AgentRuntimeSettings.model,
                effort: existing?.effort
            )
        }

        // Crash recovery: close any dangling open turn as interrupted
        if let danglingTurn = openTurnID {
            Self.closeTurn(danglingTurn, status: "interrupted", completedAt: nil, durationMS: nil, turns: &turns, timeline: &timeline)
            timeline.append(AgentTimelineItem(
                id: danglingTurn + ":interrupted",
                turnID: danglingTurn,
                itemID: "interrupted",
                kind: .notice,
                title: "Turn interrupted",
                text: "This turn was interrupted before completion.",
                status: "interrupted",
                workspace: resolvedMeta.workspace,
                turn: turns.last { $0.id == danglingTurn }
            ))
        }

        // Crash recovery: close any dangling function_call without a matching tool_output
        // so the OpenAI Responses API never rejects the resumed conversation with HTTP 400.
        var recoveredDanglingCalls = 0
        for cid in seenCallIDsInOrder where !completedCallIDs.contains(cid) {
            let synthetic = JSONValue.object([
                "type": .string("function_call_output"),
                "call_id": .string(cid),
                "output": .string("Interrupted before completion.")
            ])
            rawTranscript.append((value: synthetic, isUser: false, capturedParts: []))
            completedCallIDs.insert(cid)
            recoveredDanglingCalls += 1
        }

        // Hydrate HarnessHistory with latestUser + capturedParts + media_ref resolution
        let latestUserIndex = rawTranscript.lastIndex(where: \.isUser)
        var hydratedItems: [JSONValue] = []
        hydratedItems.reserveCapacity(rawTranscript.count)
        var capturedMap: [Int: Set<Int>] = [:]
        for (idx, entry) in rawTranscript.enumerated() {
            let isLatest = (idx == latestUserIndex)
            let hydrated = await media.hydrateImages(in: entry.value, isLatestUser: isLatest)
            hydratedItems.append(hydrated)
            if !entry.capturedParts.isEmpty {
                capturedMap[idx] = entry.capturedParts
            }
        }
        let history = HarnessHistory(stored: hydratedItems, capturedParts: capturedMap, latestUser: latestUserIndex)

        // Stamp updated turn info onto all timeline rows
        let turnMap = Dictionary(uniqueKeysWithValues: turns.map { ($0.id, $0) })
        for idx in timeline.indices {
            if let tid = timeline[idx].turnID, let info = turnMap[tid] {
                timeline[idx].turn = info
            }
        }

        let nextOrd = maxOrdinal + 1
        nextOrdinals[conversationID] = nextOrd

        return LoadedConversation(
            meta: resolvedMeta,
            history: history,
            callIDs: callIDs,
            timeline: timeline,
            turns: turns,
            nextOrdinal: nextOrd,
            repairedTruncatedTail: scan.repairedTruncatedTail,
            recoveredDanglingCalls: recoveredDanglingCalls
        )
    }

    // MARK: - Deletion & Media GC

    func delete(conversationID: UUID) async throws {
        await ensureIndexLoaded()
        if let url = await threadFileURL(for: conversationID) {
            try? FileManager.default.removeItem(at: url)
        }
        nextOrdinals.removeValue(forKey: conversationID)
        index.threads.removeAll { $0.id == conversationID }
        if index.selectedID == conversationID {
            index.selectedID = index.threads.max(by: { $0.updatedAt < $1.updatedAt })?.id
        }
        try saveIndexAtomically()
        await pruneUnreferencedMedia()
    }

    func pruneUnreferencedMedia() async {
        await ensureIndexLoaded()
        var referenced: Set<String> = []
        let decoder = ConversationCodec.makeDecoder()
        for entry in index.threads {
            let url = root.appendingPathComponent(entry.file)
            guard let scan = try? Self.readJSONLLines(at: url, repairTruncatedTail: false) else { continue }
            for lineData in scan.lines {
                guard let value = try? decoder.decode(JSONValue.self, from: lineData) else { continue }
                ConversationMediaStore.collectHashes(in: value, into: &referenced)
            }
        }
        await media.pruneUnreferenced(keeping: referenced)
    }

    // MARK: - Index Loading & Rebuild Recovery

    func rebuildIndex() async {
        let manager = FileManager.default
        guard manager.fileExists(atPath: sessionsDirectory.path) else {
            index = ConversationIndex()
            loadedIndex = true
            try? saveIndexAtomically()
            return
        }
        var rebuilt: [ConversationIndexEntry] = []
        let enumerator = manager.enumerator(
            at: sessionsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "jsonl" else { continue }
            if let entry = Self.indexEntryFromSessionFile(url, root: root) {
                rebuilt.append(entry)
            }
        }
        rebuilt.sort { $0.updatedAt > $1.updatedAt }
        index = ConversationIndex(
            v: ConversationIndex.currentVersion,
            selectedID: rebuilt.first?.id,
            threads: rebuilt
        )
        loadedIndex = true
        try? saveIndexAtomically()
    }

    private func ensureIndexLoaded() async {
        guard !loadedIndex else { return }
        if FileManager.default.fileExists(atPath: indexURL.path),
           let data = try? Data(contentsOf: indexURL),
           let decoded = try? ConversationCodec.makeDecoder().decode(ConversationIndex.self, from: data),
           decoded.v == ConversationIndex.currentVersion {
            index = decoded
            loadedIndex = true
            return
        }
        await rebuildIndex()
    }

    private func ensureRootDirectories() throws {
        let manager = FileManager.default
        for dir in [root, sessionsDirectory, root.appendingPathComponent("media", isDirectory: true)] {
            try manager.createDirectory(at: dir, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
    }

    private func saveIndexAtomically() throws {
        try ensureRootDirectories()
        let data = try ConversationCodec.makeEncoder(pretty: true).encode(index)
        let tmp = root.appendingPathComponent("index.json.tmp.\(UUID().uuidString)")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var closed = false
        defer { if !closed { close(fd) } }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let written = write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                remaining -= written
                offset += written
            }
        }
        _ = fsync(fd)
        close(fd)
        closed = true
        guard rename(tmp.path, indexURL.path) == 0 else {
            let err = errno
            try? FileManager.default.removeItem(at: tmp)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }

    private func appendEnvelope(type: String, payload: JSONValue, to url: URL, conversationID: UUID, sync: Bool) throws {
        let ordinal = nextOrdinals[conversationID] ?? Self.scanNextOrdinal(at: url)
        nextOrdinals[conversationID] = ordinal + 1
        let envelope = ConversationEnvelope(
            v: ConversationEnvelope.currentVersion,
            ordinal: ordinal,
            ts: Date(),
            type: type,
            payload: payload
        )
        var line = try ConversationCodec.makeEncoder().encode(envelope)
        line.append(0x0A) // '\n'

        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        try line.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let written = write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                remaining -= written
                offset += written
            }
        }
        if sync { _ = fsync(fd) }
    }

    private func updateIndexEntry(conversationID: UUID, fileURL: URL, mutate: (inout ConversationIndexEntry) -> Void) {
        guard let idx = index.threads.firstIndex(where: { $0.id == conversationID }) else { return }
        mutate(&index.threads[idx])
        index.threads[idx].byteSize = Self.fileSize(at: fileURL)
        try? saveIndexAtomically()
    }

    // MARK: - Low-Level Helpers

    private func findSessionFileOnDisk(for id: UUID) -> URL? {
        let suffix = "-\(id.uuidString.lowercased()).jsonl"
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: sessionsDirectory, includingPropertiesForKeys: [.isRegularFileKey]) else { return nil }
        while let url = enumerator.nextObject() as? URL {
            if url.lastPathComponent.lowercased().hasSuffix(suffix) { return url }
        }
        return nil
    }

    private static func relativeSessionPath(id: UUID, createdAt: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: createdAt)
        let y = String(format: "%04d", comps.year ?? 2026)
        let m = String(format: "%02d", comps.month ?? 1)
        let d = String(format: "%02d", comps.day ?? 1)
        let h = String(format: "%02d", comps.hour ?? 0)
        let min = String(format: "%02d", comps.minute ?? 0)
        let s = String(format: "%02d", comps.second ?? 0)
        return "sessions/\(y)/\(m)/\(d)/thread-\(y)-\(m)-\(d)T\(h)-\(min)-\(s)-\(id.uuidString.lowercased()).jsonl"
    }

    static func uuidFromFilename(_ filename: String) -> UUID? {
        guard filename.hasSuffix(".jsonl") else { return nil }
        let stem = String(filename.dropLast(".jsonl".count))
        guard stem.count >= 36 else { return nil }
        let candidate = String(stem.suffix(36))
        return UUID(uuidString: candidate)
    }

    private static func fileSize(at url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
    }

    private struct JSONLScanResult {
        var lines: [Data]
        var repairedTruncatedTail: Bool
    }

    /// Streams a `.jsonl` file in chunks, enforcing `maxLineBytes` per line and optionally
    /// truncating a corrupted/incomplete final line left behind by a hard crash.
    private static func readJSONLLines(at url: URL, repairTruncatedTail: Bool) throws -> JSONLScanResult {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var lines: [Data] = []
        var buffer = Data()
        var validOffset: UInt64 = 0
        var processedBytes: UInt64 = 0
        let chunkSize = 64 * 1024

        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineSlice = buffer[..<newlineIndex]
                let consumed = lineSlice.count + 1
                if lineSlice.count <= maxLineBytes, !lineSlice.isEmpty {
                    lines.append(Data(lineSlice))
                }
                processedBytes += UInt64(consumed)
                validOffset = processedBytes
                buffer.removeSubrange(...newlineIndex)
            }
            if buffer.count > maxLineBytes {
                // Oversized unterminated trailing line; stop reading further.
                break
            }
        }

        var repaired = false
        if !buffer.isEmpty {
            // Unterminated final line: accept only if valid JSON object, otherwise truncate back to `validOffset`.
            let trimmed = buffer.last == 0x0D ? buffer.dropLast() : buffer[...]
            if trimmed.count <= maxLineBytes,
               let parsed = try? ConversationCodec.makeDecoder().decode(JSONValue.self, from: Data(trimmed)),
               case .object = parsed {
                lines.append(Data(trimmed))
            } else if repairTruncatedTail {
                Self.truncateFile(at: url, toOffset: validOffset)
                repaired = true
            }
        } else if repairTruncatedTail, let last = lines.last {
            // Check if the last newline-terminated line itself is corrupted JSON (partial flush)
            if (try? ConversationCodec.makeDecoder().decode(JSONValue.self, from: last)) == nil {
                lines.removeLast()
                let truncateTo = validOffset >= UInt64(last.count + 1) ? validOffset - UInt64(last.count + 1) : 0
                Self.truncateFile(at: url, toOffset: truncateTo)
                repaired = true
            }
        }

        return JSONLScanResult(lines: lines, repairedTruncatedTail: repaired)
    }

    private static func truncateFile(at url: URL, toOffset offset: UInt64) {
        let fd = open(url.path, O_WRONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = ftruncate(fd, off_t(offset))
        _ = fsync(fd)
    }

    /// Scans from the end of a `.jsonl` file for the highest `ordinal` across ALL valid JSON objects
    /// (including unknown record types), preventing ordinal reuse (Codex #43142/#44417).
    private static func scanNextOrdinal(at url: URL) -> Int {
        guard let scan = try? readJSONLLines(at: url, repairTruncatedTail: false) else { return 0 }
        let decoder = ConversationCodec.makeDecoder()
        var maxOrdinal = -1
        for lineData in scan.lines {
            guard let json = try? decoder.decode(JSONValue.self, from: lineData),
                  case .object(let fields) = json,
                  case .integer(let ord) = fields["ordinal"] else { continue }
            maxOrdinal = max(maxOrdinal, ord)
        }
        return maxOrdinal + 1
    }

    /// Lightweight index builder for one `.jsonl` file: reads line 0 (`thread_meta`) + first
    /// `user_message` preview + turn count without hydrating images or full transcripts.
    private static func indexEntryFromSessionFile(_ url: URL, root: URL) -> ConversationIndexEntry? {
        guard let scan = try? readJSONLLines(at: url, repairTruncatedTail: false) else { return nil }
        let decoder = ConversationCodec.makeDecoder()
        let filenameID = uuidFromFilename(url.lastPathComponent)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let createdAttr = (attrs?[.creationDate] as? Date) ?? Date()
        let modifiedAttr = (attrs?[.modificationDate] as? Date) ?? createdAttr
        let byteSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0

        var meta: ThreadMetaPayload?
        var title = ""
        var preview = ""
        var turnCount = 0
        var lastStatus = "completed"
        var lastUpdated = modifiedAttr
        var model = AgentRuntimeSettings.model
        var effort: String?

        for lineData in scan.lines {
            guard let envelope = try? decoder.decode(ConversationEnvelope.self, from: lineData) else { continue }
            if envelope.ts > lastUpdated { lastUpdated = envelope.ts }
            switch envelope.type {
            case ConversationRecordType.threadMeta:
                if let decoded = try? ConversationCodec.decodePayload(ThreadMetaPayload.self, from: envelope.payload) {
                    meta = decoded
                    model = decoded.model
                    effort = decoded.effort
                }
            case ConversationRecordType.turnStarted:
                turnCount += 1
                lastStatus = "inProgress"
                if let started = try? ConversationCodec.decodePayload(TurnStartedPayload.self, from: envelope.payload) {
                    model = started.model
                    effort = started.effort
                }
            case ConversationRecordType.userMessage:
                if preview.isEmpty,
                   let msg = try? ConversationCodec.decodePayload(UserMessagePayload.self, from: envelope.payload) {
                    let clean = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    preview = String((clean.isEmpty ? "Attachments" : clean).prefix(120))
                    if title.isEmpty {
                        let firstLine = clean.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                        title = String((firstLine.isEmpty ? "Attachments" : firstLine).prefix(80))
                    }
                }
            case ConversationRecordType.turnEnded:
                if let ended = try? ConversationCodec.decodePayload(TurnEndedPayload.self, from: envelope.payload) {
                    lastStatus = ended.status
                }
            case ConversationRecordType.threadSettings:
                if let settings = try? ConversationCodec.decodePayload(ThreadSettingsPayload.self, from: envelope.payload) {
                    if let m = settings.model { model = m }
                    if let e = settings.effort { effort = e }
                    if let t = settings.title, !t.isEmpty { title = String(t.prefix(80)) }
                }
            default:
                break
            }
        }

        guard let id = meta?.id ?? filenameID else { return nil }
        let rootPath = root.standardizedFileURL.path
        let fullPath = url.standardizedFileURL.path
        let relative = fullPath.hasPrefix(rootPath + "/") ? String(fullPath.dropFirst(rootPath.count + 1)) : url.lastPathComponent
        return ConversationIndexEntry(
            id: id,
            threadID: meta?.threadID ?? ("oko-" + id.uuidString.lowercased()),
            file: relative,
            workspace: meta?.workspace ?? AgentRuntimeSettings.standard.scratch.path,
            title: title,
            preview: preview,
            model: model,
            effort: effort,
            createdAt: meta?.createdAt ?? createdAttr,
            updatedAt: lastUpdated,
            turnCount: turnCount,
            lastStatus: lastStatus,
            byteSize: byteSize
        )
    }

    private static func closeTurn(_ turnID: String, status: String, completedAt: Date?, durationMS: Int?,
                                  turns: inout [AgentTurnInfo], timeline: inout [AgentTimelineItem]) {
        if let idx = turns.firstIndex(where: { $0.id == turnID }) {
            turns[idx].status = status
            if let completedAt { turns[idx].completedAt = completedAt }
            if let durationMS { turns[idx].durationMS = durationMS }
        }
        for idx in timeline.indices where timeline[idx].turnID == turnID && ["connecting", "inProgress"].contains(timeline[idx].status) {
            timeline[idx].status = status
        }
    }

    private static func capToolOutput(_ value: JSONValue) -> (value: JSONValue, truncated: Bool) {
        let sanitized = ConversationTextSanitizer.sanitize(value)
        guard case .object(var dict) = sanitized else { return (sanitized, false) }
        var truncated = false
        if let text = dict["output"]?.string {
            let capped = ConversationTextSanitizer.truncate(text)
            dict["output"] = .string(capped.text)
            truncated = capped.truncated
        } else if case .array(let items) = dict["output"] {
            var updated: [JSONValue] = []
            updated.reserveCapacity(items.count)
            for item in items {
                if case .object(var obj) = item, obj["type"]?.string == "input_text", let text = obj["text"]?.string {
                    let capped = ConversationTextSanitizer.truncate(text)
                    obj["text"] = .string(capped.text)
                    if capped.truncated { truncated = true }
                    updated.append(.object(obj))
                } else {
                    updated.append(item)
                }
            }
            dict["output"] = .array(updated)
        }
        return (.object(dict), truncated)
    }
}
