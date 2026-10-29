import Combine
import Foundation

struct SidePanelSubmission {
    let text: String
    let scene: SceneCaptureLease?
    let attachments: [AttachmentLease]
    var skills: [CodexSkill] = []
    var additionalScenes: [SceneCaptureLease] = []
}

struct SidePanelVoiceAppend: Equatable {
    enum Phase { case listening, finalizing }
    let invocationID: UUID
    let draftID: UUID
    let initialText: String
    var transcription: String
    var phase: Phase
}

/// Memory-only, single-consumption owner of an inactive chat's unsent inputs.
@MainActor
final class SidePanelDraft {
    fileprivate var text: String
    fileprivate var scene: SceneCaptureLease?
    fileprivate var context: SceneEvidence?
    fileprivate var attachments: [AttachmentLease]
    fileprivate var skills: [CodexSkill]
    fileprivate var additionalScenes: [SceneCaptureLease]
    fileprivate var additionalContext: [SceneEvidence]
    fileprivate var consumed = false
    fileprivate init(text: String, scene: SceneCaptureLease?, context: SceneEvidence?, attachments: [AttachmentLease],
                     skills: [CodexSkill], additionalScenes: [SceneCaptureLease], additionalContext: [SceneEvidence]) {
        self.text = text; self.scene = scene; self.context = context; self.attachments = attachments
        self.skills = skills; self.additionalScenes = additionalScenes; self.additionalContext = additionalContext
    }
}

/// Draft state survives hiding. Sending transfers, rather than duplicates, leases.
@MainActor
final class SidePanelComposerModel: ObservableObject {
    @Published var text = ""
    @Published private(set) var context: SceneEvidence?
    @Published private(set) var attachments: [CodexAttachment] = []
    @Published private(set) var skills: [CodexSkill] = []
    @Published private(set) var isPreparing = false
    @Published private(set) var error: String?
    @Published private(set) var voiceAppend: SidePanelVoiceAppend?
    @Published private(set) var additionalContext: [SceneEvidence] = []
    private let store: any AttachmentStoring
    private var scene: SceneCaptureLease?
    private var sceneResolution: Task<Void, Never>?
    private var contextCapture: (id: UUID, task: Task<CodexAttachment, Error>)?
    private var attachmentLeases: [AttachmentLease] = []
    private var generation = UUID()
    private var pendingImports = 0
    private var resolvingScene = false
    private var importFailure: String?
    private var additionalScenes: [SceneCaptureLease] = []
    private var additionalEvidence: [UUID: SceneEvidence] = [:]
    private var additionalResolution: [UUID: Task<Void, Never>] = [:]
    private var resolvingAdditional: Set<UUID> = []
    private var recoverableVoiceID: UUID?
    private var preparationWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    init(store: any AttachmentStoring = AttachmentStore()) { self.store = store }

    /// Capture at the user gesture, before a picker/provider callback can suspend.
    var draftID: UUID { generation }
    var contextStore: any AttachmentStoring { store }

    func selectSkill(_ skill: CodexSkill) {
        guard skill.enabled else { error = "This skill is disabled: \(skill.name)"; return }
        guard !skills.contains(where: { $0.path == skill.path }) else { return }
        skills.append(skill)
    }
    func removeSkill(_ path: String) { skills.removeAll { $0.path == path } }

    func takeDraft() -> SidePanelDraft {
        let draft = SidePanelDraft(text: text, scene: scene, context: context, attachments: attachmentLeases,
                                  skills: skills, additionalScenes: additionalScenes, additionalContext: additionalContext)
        generation = UUID(); sceneResolution?.cancel(); sceneResolution = nil
        contextCapture?.task.cancel(); contextCapture = nil
        cancelVoiceAppend(); finishPreparationWaiters(false); clearAdditional(discard: false)
        recoverableVoiceID = nil
        text = ""; scene = nil; context = nil; attachmentLeases = []; attachments = []; skills = []
        error = nil; importFailure = nil; pendingImports = 0; resolvingScene = false; updatePreparing()
        return draft
    }
    func restoreDraft(_ draft: SidePanelDraft) {
        guard !draft.consumed else { return }
        reset(); draft.consumed = true
        text = draft.text; skills = draft.skills
        attachmentLeases = draft.attachments; attachments = draft.attachments.map(\.attachment); draft.attachments = []
        for lease in draft.additionalScenes {
            additionalScenes.append(lease)
            if let evidence = draft.additionalContext.first(where: { sceneID($0) == lease.id }) {
                additionalEvidence[lease.id] = evidence
            } else { resolveAdditional(lease) }
        }
        draft.additionalScenes = []; draft.additionalContext = []; publishAdditional()
        if let lease = draft.scene {
            draft.scene = nil
            if let evidence = draft.context { scene = lease; context = evidence }
            else { setScene(lease) }
        }
    }
    /// Input intent is separate from readiness: an importing file or unavailable
    /// context must show a disabled Send, rather than turn a click into Stop.
    var hasDraftInput: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty ||
        context != nil || !additionalContext.isEmpty || !skills.isEmpty || isPreparing
    }

    /// Provisional voice text is displayed in the editor without mutating its
    /// base draft. Cancellation can therefore restore it exactly.
    var displayText: String {
        guard let append = voiceAppend else { return text }
        return Self.appendingVoice(append.transcription, to: append.initialText)
    }

    var canSend: Bool {
        guard voiceAppend == nil, !isPreparing else { return false }
        if case .unavailable = context { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || context != nil || additionalContext.contains {
            if case .captured = $0 { return true }; return false
        }
    }

    func setScene(_ lease: SceneCaptureLease) {
        sceneResolution?.cancel(); scene?.discard()
        scene = lease; context = nil; error = nil; resolvingScene = true; updatePreparing()
        let currentGeneration = generation
        sceneResolution = Task { [weak self] in
            let result = await lease.resolve()
            guard !Task.isCancelled, let self, self.generation == currentGeneration, self.scene?.id == lease.id else { return }
            if case .unavailable(_, _, _, .disabled) = result {
                self.scene?.discard(); self.scene = nil; self.context = nil
                self.resolvingScene = false; self.updatePreparing()
                return
            }
            self.context = result; self.resolvingScene = false; self.updatePreparing()
            if case .unavailable(_, _, _, let reason) = result { self.error = reason.message }
        }
    }

    func removeScene() {
        sceneResolution?.cancel(); sceneResolution = nil
        scene?.discard(); scene = nil; context = nil; resolvingScene = false
        error = nil; updatePreparing()
    }

    func removeAttachment(_ id: UUID) {
        attachmentLeases.first { $0.attachment.id == id }?.discard()
        attachmentLeases.removeAll { $0.attachment.id == id }
        attachments.removeAll { $0.id == id }
    }

    /// Mark pending input synchronously at the gesture; Send cannot overtake
    /// the task's first actor hop. Resolution stays owned by this draft generation.
    @discardableResult
    func beginContextCapture(_ source: WindowContextSource?, invokedAt: Date = Date(),
                             capturer: any WindowContextCapturing = NativeWindowContext()) -> Task<Void, Never> {
        guard canEdit else { return Task {} }
        let token = generation, request = UUID(), store = store
        contextCapture?.task.cancel()
        let task = Task { try await store.stageContext(source, invokedAt: invokedAt, capturer: capturer) }
        contextCapture = (request, task); beginImport()
        return Task { [self] in
            defer {
                if contextCapture?.id == request { contextCapture = nil }
                finishImport(generation: token, cancelled: false)
            }
            do {
                let attachment = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                guard generation == token, contextCapture?.id == request, !Task.isCancelled else { await store.discard(attachment.id); return }
                for old in attachmentLeases.filter({ $0.attachment.context != nil }) { old.discard() }
                attachmentLeases.removeAll { $0.attachment.context != nil }; attachments.removeAll { $0.context != nil }
                append(attachment)
            } catch {
                guard generation == token, contextCapture?.id == request, !Task.isCancelled else { return }
                self.error = error.localizedDescription; importFailure = self.error
            }
        }
    }

    func stageContext(_ source: WindowContextSource?, invokedAt: Date = Date(),
                      capturer: any WindowContextCapturing = NativeWindowContext()) async {
        let task = beginContextCapture(source, invokedAt: invokedAt, capturer: capturer)
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    @discardableResult
    func recoverVoiceContext(_ lease: AttachmentLease, invocationID: UUID) -> Bool {
        guard recoverableVoiceID == invocationID, voiceAppend == nil else { return false }
        recoverableVoiceID = nil
        attachmentLeases.append(lease); attachments.append(lease.attachment)
        return true
    }

    func stageFiles(_ files: [URL], draftID: UUID? = nil) async {
        if let draftID, draftID != generation { return }
        guard !files.isEmpty else { return }
        let currentGeneration = generation
        beginImport()
        defer { finishImport(generation: currentGeneration, cancelled: Task.isCancelled) }
        for file in files {
            guard generation == currentGeneration, !Task.isCancelled else { return }
            do {
                let attachment = try await store.stageFile(file, createdAt: Date())
                guard generation == currentGeneration, !Task.isCancelled else { await store.discard(attachment.id); return }
                append(attachment)
            } catch {
                guard generation == currentGeneration, !Task.isCancelled else { return }
                self.error = "\(file.lastPathComponent): \(error.localizedDescription)"
                self.importFailure = self.error
            }
        }
    }

    func stagePastedImage(_ data: Data, draftID: UUID? = nil) async {
        if let draftID, draftID != generation { return }
        let currentGeneration = generation
        beginImport()
        defer { finishImport(generation: currentGeneration, cancelled: Task.isCancelled) }
        do {
            let attachment = try await store.stageImage(data, createdAt: Date())
            guard generation == currentGeneration, !Task.isCancelled else { await store.discard(attachment.id); return }
            append(attachment)
        } catch {
            guard generation == currentGeneration, !Task.isCancelled else { return }
            self.error = error.localizedDescription
            self.importFailure = self.error
        }
    }

    /// Provider resolution is already pending input. Send must not race ahead
    /// before URLs exist; resetting makes every result from that gesture stale.
    func stageResolvedFiles(draftID: UUID, emptyIsCancellation: Bool = false,
                            resolve: @MainActor () async -> [URL]) async {
        guard draftID == generation else { return }
        beginImport()
        defer { finishImport(generation: draftID, cancelled: Task.isCancelled) }
        let files = await resolve()
        guard generation == draftID, !Task.isCancelled else { return }
        guard !files.isEmpty else {
            if emptyIsCancellation { return }
            importFailure = "The dropped files could not be resolved. Review the draft before sending."
            error = importFailure
            return
        }
        await stageFiles(files, draftID: draftID)
    }

    func takeSubmission() -> SidePanelSubmission? {
        guard canSend else { return nil }
        return consumeSubmission()
    }

    private func consumeSubmission() -> SidePanelSubmission {
        let submission = SidePanelSubmission(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                            scene: scene, attachments: attachmentLeases, skills: skills, additionalScenes: additionalScenes)
        generation = UUID()
        sceneResolution?.cancel(); sceneResolution = nil
        text = ""; context = nil; attachments = []; skills = []; error = nil
        scene = nil; attachmentLeases = []
        voiceAppend = nil; importFailure = nil; recoverableVoiceID = nil
        clearAdditional(discard: false); finishPreparationWaiters(false)
        return submission
    }

    func reset() {
        cancelVoiceAppend(); finishPreparationWaiters(false)
        generation = UUID(); importFailure = nil; recoverableVoiceID = nil
        contextCapture?.task.cancel(); contextCapture = nil
        clearAdditional(discard: true)
        removeScene(); attachmentLeases.forEach { $0.discard() }
        attachmentLeases = []; attachments = []; skills = []; text = ""; error = nil
        pendingImports = 0; updatePreparing()
    }

    private func beginImport() {
        if pendingImports == 0 { error = nil; importFailure = nil }
        pendingImports += 1; updatePreparing()
    }

    private func finishImport(generation token: UUID, cancelled: Bool) {
        guard generation == token else { return }
        if cancelled {
            importFailure = "Attachment preparation was cancelled. Review the draft before sending."
            error = importFailure
        }
        pendingImports -= 1; updatePreparing()
    }

    private func append(_ attachment: CodexAttachment) {
        attachmentLeases.append(.init(attachment: attachment, store: store))
        attachments.append(attachment)
    }
    var canEdit: Bool { voiceAppend == nil }

    @discardableResult
    func beginVoiceAppend(_ id: UUID) -> Bool {
        guard voiceAppend == nil else { return false }
        recoverableVoiceID = nil
        voiceAppend = .init(invocationID: id, draftID: generation, initialText: text,
                            transcription: "", phase: .listening)
        return true
    }
    func updateVoiceAppend(_ id: UUID, display: String, finalizing: Bool = false) {
        guard var append = voiceAppend, append.invocationID == id, append.draftID == generation else { return }
        append.transcription = display
        if finalizing { append.phase = .finalizing }
        voiceAppend = append
    }
    /// Waits only for work already attached to this draft. The recording scene
    /// remains the caller's ownership and is added to this immutable submission.
    func finishVoiceAppend(_ id: UUID, text finalText: String,
                           onSubmission: (@MainActor (SidePanelSubmission) -> Void)? = nil) async -> SidePanelSubmission? {
        guard let append = voiceAppend, append.invocationID == id, append.draftID == generation else { return nil }
        let spoken = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { cancelVoiceAppend(id); return nil }
        updateVoiceAppend(id, display: spoken, finalizing: true)
        let prepared = await waitForPreparation()
        guard prepared, !Task.isCancelled, voiceAppend?.invocationID == id,
              generation == append.draftID else {
            if Task.isCancelled { cancelVoiceAppend(id) }
            return nil
        }
        let original = append.initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        text = original.isEmpty ? spoken : original + "\n" + spoken
        if let importFailure {
            error = importFailure
            voiceAppend = nil; recoverableVoiceID = id
            return nil // Combined text and successful copies remain recoverable.
        }
        let submission = consumeSubmission()
        // Atomic handoff on this actor: a newer invocation cannot intervene
        // between draft consumption and the coordinator accepting its leases.
        onSubmission?(submission)
        return submission
    }
    /// Composer dictation retains every lease in the same draft; unlike shortcut
    /// voice submission it does not wait for imports or consume the submission.
    /// The caller transfers the captured-context lease only on a true result.
    @discardableResult
    func commitVoiceAppendToDraft(_ id: UUID, text finalText: String, context attachment: AttachmentLease? = nil) -> Bool {
        guard let append = voiceAppend, append.invocationID == id, append.draftID == generation else { return false }
        let spoken = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { cancelVoiceAppend(id); return false }
        text = Self.appendingVoice(spoken, to: append.initialText)
        voiceAppend = nil; recoverableVoiceID = nil
        if let attachment {
            attachmentLeases.append(attachment); attachments.append(attachment.attachment)
        }
        return true
    }

    private static func appendingVoice(_ spoken: String, to original: String) -> String {
        guard !spoken.isEmpty else { return original }
        guard !original.isEmpty else { return spoken }
        return original + (original.last?.isWhitespace == true ? "" : "\n") + spoken
    }

    func cancelVoiceAppend(_ id: UUID? = nil) {
        guard let append = voiceAppend, id == nil || append.invocationID == id else { return }
        if append.draftID == generation { text = append.initialText }
        voiceAppend = nil
        finishPreparationWaiters(false)
    }
    private func waitForPreparation() async -> Bool {
        guard !Task.isCancelled else { return false }
        guard isPreparing else { return true }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false) }
                else { preparationWaiters[token] = continuation }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.preparationWaiters.removeValue(forKey: token)?.resume(returning: false)
            }
        }
    }
    private func finishPreparationWaiters(_ result: Bool) {
        let waiters = Array(preparationWaiters.values)
        preparationWaiters.removeAll()
        for waiter in waiters { waiter.resume(returning: result) }
    }
    private func updatePreparing() {
        isPreparing = resolvingScene || pendingImports > 0 || !resolvingAdditional.isEmpty
        if !isPreparing { finishPreparationWaiters(true) }
    }

    /// Only an import-failed invocation can transfer its recording capture back
    /// into the same draft. Cancellation and a newer hold cannot attach it.
    @discardableResult
    func recoverVoiceScene(_ lease: SceneCaptureLease, invocationID: UUID) -> Bool {
        guard recoverableVoiceID == invocationID, voiceAppend == nil else { return false }
        recoverableVoiceID = nil
        guard !additionalScenes.contains(where: { $0.id == lease.id }), scene?.id != lease.id else { return false }
        additionalScenes.append(lease); resolveAdditional(lease)
        return true
    }
    func removeRecoveryScene(_ id: UUID) {
        additionalResolution.removeValue(forKey: id)?.cancel()
        resolvingAdditional.remove(id)
        additionalScenes.first { $0.id == id }?.discard()
        additionalScenes.removeAll { $0.id == id }; additionalEvidence.removeValue(forKey: id)
        publishAdditional(); updatePreparing()
    }
    private func resolveAdditional(_ lease: SceneCaptureLease) {
        let token = generation
        resolvingAdditional.insert(lease.id); updatePreparing()
        additionalResolution[lease.id] = Task { [weak self] in
            let result = await lease.resolve()
            guard !Task.isCancelled, let self, self.generation == token,
                  self.additionalScenes.contains(where: { $0.id == lease.id }) else { return }
            self.additionalEvidence[lease.id] = result
            self.additionalResolution.removeValue(forKey: lease.id); self.resolvingAdditional.remove(lease.id)
            self.publishAdditional(); self.updatePreparing()
        }
    }
    private func publishAdditional() { additionalContext = additionalScenes.compactMap { additionalEvidence[$0.id] } }
    private func clearAdditional(discard: Bool) {
        additionalResolution.values.forEach { $0.cancel() }; additionalResolution.removeAll(); resolvingAdditional.removeAll()
        if discard { additionalScenes.forEach { $0.discard() } }
        additionalScenes = []; additionalEvidence = [:]; additionalContext = []
    }
    private func sceneID(_ evidence: SceneEvidence) -> UUID {
        switch evidence { case .captured(let capture): capture.id; case .unavailable(let id, _, _, _): id }
    }

    deinit { contextCapture?.task.cancel(); sceneResolution?.cancel(); additionalResolution.values.forEach { $0.cancel() } }
}
