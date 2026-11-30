import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Oko

actor DeferredAttachmentStore: AttachmentStoring {
    private var waiter: CheckedContinuation<AgentAttachment, Error>?
    private(set) var started = false
    private(set) var discarded: [UUID] = []
    private(set) var released: [UUID] = []
    func stageFile(_ source: URL, createdAt: Date) async throws -> AgentAttachment {
        started = true
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func stageImage(_ data: Data, createdAt: Date) async throws -> AgentAttachment {
        try await stageFile(URL(fileURLWithPath: "/fixture.png"), createdAt: createdAt)
    }
    func complete(_ attachment: AgentAttachment) { waiter?.resume(returning: attachment); waiter = nil }
    func fail() { waiter?.resume(throwing: AttachmentFailure.unreadable); waiter = nil }
    func discard(_ id: UUID) { discarded.append(id) }
    func release(_ id: UUID) { released.append(id) }
}

@MainActor
private final class DeferredComposerFileResolver {
    private var waiter: CheckedContinuation<[URL], Never>?
    private(set) var started = false
    func resolve() async -> [URL] {
        started = true
        return await withCheckedContinuation { waiter = $0 }
    }
    func complete(_ urls: [URL]) { waiter?.resume(returning: urls); waiter = nil }
}

@MainActor
final class SidePanelComposerTests: XCTestCase {
    func testSharedCommandsAtCaretKeepSurroundingDraftAndNestedHistory() throws {
        let composer = ComposerModel(), presentation = SidePanelPresentation()
        let chat = AgentChatSummary(id: UUID(), workspace: "/fixture", preview: "Release notes", updatedAt: .now)
        presentation.update(timeline: .init(chats: [chat]), agent: .init())
        composer.text = "Explain 👋 /his after this"
        let caret = ("Explain 👋 /his" as NSString).length
        let token = try XCTUnwrap(SlashCommand.token(in: composer.text, selection: .init(location: caret, length: 0)))
        XCTAssertEqual(token.query, "/his")
        XCTAssertEqual(SlashCommand.matching(token.query), [.history])
        let selection = try XCTUnwrap(SlashCommandMenu.perform(.history, selection: .init(location: caret, length: 0),
            composer: composer, presentation: presentation, actions: .init()))
        XCTAssertEqual(composer.text, "Explain 👋 /history  after this")
        let nested = try XCTUnwrap(SlashCommand.token(in: composer.text, selection: selection))
        XCTAssertEqual(SlashCommand.matching(nested.query, chats: [chat]), [.conversation(chat)])
        var chosen: UUID?
        _ = SlashCommandMenu.perform(.conversation(chat), selection: selection, composer: composer,
            presentation: presentation, actions: .init(onSelectChat: { chosen = $0 }))
        XCTAssertEqual(chosen, chat.id)
        XCTAssertEqual(composer.text, "Explain 👋  after this")
        XCTAssertNil(SlashCommand.token(in: "https://example.com/model"))
        XCTAssertNil(SlashCommand.token(in: "/tmp/file"))
        XCTAssertEqual(SlashCommand.matching("/co").first, .copy)
        XCTAssertTrue(SlashCommand.matching("/").contains(.model))
        XCTAssertTrue(SlashCommand.matching("/").contains(.thinking))
    }

    func testDeliveryPresentationExpiresWithoutChangingTransportOrRestartingOnRedraw() throws {
        let presentation = SidePanelPresentation(), conversation = UUID()
        let now = Date(timeIntervalSince1970: 1000)
        var snapshot = AgentTimelineSnapshot(conversationID: conversation)
        presentation.updateDelivery(snapshot, now: now)
        snapshot.items = [.init(id: "follow-up", itemID: "follow-up", kind: .user, text: "One more thing", delivery: .sending)]
        presentation.updateDelivery(snapshot, now: now)
        let sending = try XCTUnwrap(presentation.deliveryStatuses["follow-up"])
        XCTAssertEqual(sending.indicator, .pending)
        XCTAssertEqual(sending.text, "Sending")
        XCTAssertNil(sending.expiresAt)
        snapshot.items[0].delivery = .delivered
        presentation.updateDelivery(snapshot, now: now)
        let delivered = try XCTUnwrap(presentation.deliveryStatuses["follow-up"])
        XCTAssertEqual(delivered.indicator, .delivered)
        XCTAssertEqual(delivered.text, "Delivered")
        XCTAssertNil(delivered.expiresAt)
        XCTAssertTrue(delivered.isVisible(at: now.addingTimeInterval(600)))
        presentation.updateDelivery(snapshot, now: now.addingTimeInterval(10))
        XCTAssertEqual(presentation.deliveryStatuses["follow-up"], delivered)
        XCTAssertEqual(snapshot.items[0].delivery, .delivered)
        snapshot.items[0].delivery = .ingested
        presentation.updateDelivery(snapshot, now: now.addingTimeInterval(11))
        let ingested = try XCTUnwrap(presentation.deliveryStatuses["follow-up"])
        XCTAssertEqual(ingested.indicator, .ingested)
        XCTAssertEqual(ingested.text, "Ingested")
        XCTAssertNil(ingested.expiresAt)
        XCTAssertTrue(ingested.isVisible(at: now.addingTimeInterval(600)))
        // Switching away and returning preserves persistent ticks without expiring them.
        presentation.updateDelivery(AgentTimelineSnapshot(conversationID: UUID()), now: now.addingTimeInterval(20))
        XCTAssertTrue(presentation.deliveryStatuses.isEmpty)
        presentation.updateDelivery(snapshot, now: now.addingTimeInterval(30))
        XCTAssertEqual(presentation.deliveryStatuses["follow-up"], ingested)
    }

    func testHistoryDatesUseShortRelativeTimesAndOlderDates() {
        let now = Date(timeIntervalSince1970: 1800000000)
        XCTAssertEqual(SlashCommand.historyTimestamp(now.addingTimeInterval(-80), now: now), "1 min ago")
        XCTAssertEqual(SlashCommand.historyTimestamp(now.addingTimeInterval(-3700), now: now), "1 hour ago")
        XCTAssertFalse(SlashCommand.historyTimestamp(now.addingTimeInterval(-90000), now: now).contains("ago"))
    }

    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composer-tests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func wait(_ condition: @escaping @MainActor () async -> Bool) async {
        for _ in 0..<300 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for composer fixture")
    }
    private func png() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 3,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<3 { for x in 0..<2 { bitmap.setColor(.red, atX: x, y: y) } }
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
    private func target() -> SceneTarget {
        .init(processID: 42, processLaunchedAt: Date(), bundleID: "fixture", application: "Fixture",
              windowID: 1, title: "Original", bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    func testStagedFileRemainsImmutableAndManifestCannotOverwriteUserFile() async throws {
        let root = try directory(), source = root.appendingPathComponent("manifest.json")
        try Data("original".utf8).write(to: source)
        let store = AttachmentStore(root: root.appendingPathComponent("Attachments"))
        let attachment = try await store.stageFile(source)
        try Data("changed".utf8).write(to: source)
        XCTAssertEqual(attachment.name, "manifest.json")
        XCTAssertEqual(attachment.kind, .file)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: attachment.path)), Data("original".utf8))
        let manifest = URL(fileURLWithPath: attachment.path).deletingLastPathComponent().appendingPathComponent("manifest.json")
        XCTAssertEqual(try JSONDecoder().decode(AgentAttachment.self, from: Data(contentsOf: manifest)), attachment)
        let mode = try FileManager.default.attributesOfItem(atPath: attachment.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testSymlinkCopiesContentsRatherThanMutableLink() async throws {
        let root = try directory(), source = root.appendingPathComponent("original.txt"), alias = root.appendingPathComponent("alias.txt")
        try Data("original".utf8).write(to: source)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        let store = AttachmentStore(root: root.appendingPathComponent("Attachments"))
        let attachment = try await store.stageFile(alias)
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: attachment.path)), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: attachment.path)[.type] as? FileAttributeType, .typeRegular)
    }

    func testPastedImagePreviewAndWireUseSameStagedPNG() async throws {
        let root = try directory(), model = ComposerModel(store: AttachmentStore(root: root))
        await model.stagePastedImage(try png())
        XCTAssertTrue(model.canSend, "An image-only submission is valid")
        let preview = try XCTUnwrap(model.attachments.first)
        XCTAssertEqual(preview.kind, .image)
        let submission = try XCTUnwrap(model.takeSubmission())
        XCTAssertTrue(submission.text.isEmpty)
        XCTAssertEqual(submission.attachments.first?.attachment, preview)
        let wire = AgentAttachment.inputItems(submission.attachments.map(\.attachment))
        XCTAssertEqual(wire.last?["type"].string, "localImage")
        XCTAssertEqual(wire.last?["path"].string, preview.path)
        XCTAssertNotNil(NSImage(contentsOfFile: preview.path))
        XCTAssertFalse(model.canSend)
        XCTAssertTrue(model.attachments.isEmpty)
        submission.attachments.forEach { $0.discard() }
        await wait { !FileManager.default.fileExists(atPath: preview.path) }
    }

    func testImageConversionAppliesOrientationAndRetainsPreviewPixels() async throws {
        let root = try directory(), data = try png()
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let jpeg = root.appendingPathComponent("rotated.jpg")
        let encoder = try XCTUnwrap(CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(encoder))
        let store = AttachmentStore(root: root.appendingPathComponent("Attachments"))
        let attachment = try await store.stageFile(jpeg)
        let staged = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: attachment.path) as CFURL, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(staged, 0, nil))
        XCTAssertEqual(pixels.width, 3)
        XCTAssertEqual(pixels.height, 2)
        XCTAssertEqual(attachment.kind, .image)
    }

    func testAbandonedAttachmentLeaseCleansOwnedCopy() async throws {
        let root = try directory(), store = AttachmentStore(root: root)
        let attachment = try await store.stageImage(png())
        var lease: AttachmentLease? = AttachmentLease(attachment: attachment, store: store)
        XCTAssertEqual(lease?.attachment, attachment)
        lease = nil
        await wait { !FileManager.default.fileExists(atPath: attachment.path) }
    }

    func testDirectoryMissingAndInvalidImageHaveTruthfulFailure() async throws {
        let root = try directory(), model = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        await model.stageFiles([root])
        XCTAssertTrue(model.error?.contains("folder") == true)
        await model.stageFiles([root.appendingPathComponent("missing.txt")])
        XCTAssertTrue(model.error?.contains("no longer available") == true)
        await model.stagePastedImage(Data([1, 2, 3]))
        XCTAssertTrue(model.error?.contains("decoded") == true)
        XCTAssertTrue(model.attachments.isEmpty)
        model.text = "still send text"
        XCTAssertTrue(model.canSend)
    }

    func testResetRejectsLateImportAndDiscardsProducedArtifact() async {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store)
        let task = Task { await model.stageFiles([URL(fileURLWithPath: "/old-file")]) }
        await wait { await store.started }
        XCTAssertTrue(model.isPreparing)
        model.reset(); model.text = "new draft"
        let old = AgentAttachment(id: UUID(), name: "old", path: "/fixture", kind: .file, createdAt: Date())
        await store.complete(old); await task.value
        XCTAssertEqual(model.text, "new draft")
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertFalse(model.isPreparing)
        let discarded = await store.discarded
        XCTAssertEqual(discarded, [old.id])
    }

    func testCancelledImportRejectsLateCompletionAndDoesNotLeak() async {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store)
        let task = Task { await model.stagePastedImage(Data()) }
        await wait { await store.started }; task.cancel()
        let old = AgentAttachment(id: UUID(), name: "old", path: "/fixture", kind: .image, createdAt: Date())
        await store.complete(old); await task.value
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertFalse(model.isPreparing)
        let discarded = await store.discarded
        XCTAssertEqual(discarded, [old.id])
    }

    func testDelayedProviderBlocksSendAndNewConversationRejectsItsOldURLs() async throws {
        let root = try directory(), source = root.appendingPathComponent("old.txt")
        try Data("old".utf8).write(to: source)
        let stagedRoot = root.appendingPathComponent("Attachments")
        let model = ComposerModel(store: AttachmentStore(root: stagedRoot))
        let resolver = DeferredComposerFileResolver(), token = model.draftID
        model.text = "first conversation"
        let task = Task { await model.stageResolvedFiles(draftID: token) { await resolver.resolve() } }
        await wait { resolver.started }
        XCTAssertTrue(model.isPreparing)
        XCTAssertNil(model.takeSubmission(), "A provider that has not resolved is still pending input")
        model.reset(); model.text = "new conversation"
        resolver.complete([source]); await task.value
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertEqual(model.text, "new conversation")
        XCTAssertFalse(model.isPreparing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedRoot.path))
    }

    func testCancelledProviderDoesNotStageLateURLsOrLeavePreparingState() async throws {
        let root = try directory(), stagedRoot = root.appendingPathComponent("Attachments")
        let model = ComposerModel(store: AttachmentStore(root: stagedRoot))
        let resolver = DeferredComposerFileResolver(), token = model.draftID
        let task = Task { await model.stageResolvedFiles(draftID: token) { await resolver.resolve() } }
        await wait { resolver.started }; task.cancel()
        resolver.complete([root.appendingPathComponent("old.txt")]); await task.value
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertFalse(model.isPreparing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedRoot.path))
    }

    func testSentDraftRejectsLatePickerAndPasteTokensBeforeStaging() async throws {
        let root = try directory(), stagedRoot = root.appendingPathComponent("Attachments")
        let model = ComposerModel(store: AttachmentStore(root: stagedRoot)), token = model.draftID
        model.text = "first message"
        XCTAssertNotNil(model.takeSubmission())
        XCTAssertNotEqual(model.draftID, token)
        model.text = "follow-up"
        await model.stageFiles([root.appendingPathComponent("missing-old-file")], draftID: token)
        await model.stagePastedImage(try png(), draftID: token)
        XCTAssertEqual(model.text, "follow-up")
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertNil(model.error, "Rejected old callbacks must not publish errors into the new draft")
        XCTAssertFalse(model.isPreparing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedRoot.path))
    }

    func testPinnedDraftAndQueueSurvivePruningThenRetainedCopyExpires() async throws {
        let root = try directory(), source = root.appendingPathComponent("file.txt")
        try Data("test".utf8).write(to: source)
        let store = AttachmentStore(root: root.appendingPathComponent("Attachments")), created = Date(timeIntervalSince1970: 500)
        let attachment = try await store.stageFile(source, createdAt: created)
        let lease = AttachmentLease(attachment: attachment, store: store)
        let future = created.addingTimeInterval(AttachmentStore.retention + 1)
        await store.prune(now: future)
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.path))
        lease.retainForHistory()
        await wait {
            await store.prune(now: future)
            return !FileManager.default.fileExists(atPath: attachment.path)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "Never prune originals")
    }


    func testReplacementSceneRejectsOldCompletionAndTransfersExactPreview() async throws {
        let root = try directory(), store = SceneArtifactStore(root: root)
        let model = ComposerModel(), oldCapturer = DeferredWindowCapturer(), newCapturer = DeferredWindowCapturer()
        let old = SceneCaptureLease(target: .success(target()), capturer: oldCapturer, store: store)
        model.setScene(old)
        await wait { await oldCapturer.targets.count == 1 }
        let latest = SceneCaptureLease(target: .success(target()), capturer: newCapturer, store: store)
        model.setScene(latest)
        await wait { await newCapturer.targets.count == 1 }
        XCTAssertFalse(model.canSend)
        await newCapturer.complete()
        await wait { !model.isPreparing }
        let preview = try XCTUnwrap(model.context)
        let submission = try XCTUnwrap(model.takeSubmission())
        XCTAssertEqual(submission.scene?.id, latest.id)
        let submittedEvidence = await submission.scene?.resolve()
        XCTAssertEqual(submittedEvidence, preview)
        await oldCapturer.complete()
        _ = await old.resolve()
        XCTAssertNil(model.context)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(old.id.uuidString).path))
        submission.scene?.discard()
    }

    func testUnavailableContextRequiresRemovalAndEmptyTextIsRejected() async throws {
        let root = try directory(), model = ComposerModel()
        model.text = "question"
        model.setScene(.init(target: .failure(.permissionDenied), capturer: DeferredWindowCapturer(), store: .init(root: root)))
        await wait { !model.isPreparing }
        XCTAssertTrue(model.error?.contains("Screen Recording") == true)
        XCTAssertFalse(model.canSend)
        model.removeScene()
        XCTAssertTrue(model.canSend)
        model.text = " \n "
        XCTAssertNil(model.takeSubmission())
    }
    func testSkillSelectionIsNextMessageOnlyAndDoesNotMakeAnEmptySubmission() {
        let model = ComposerModel()
        let skill = AgentSkill(name: "review", path: "/skills/review/SKILL.md")
        model.selectSkill(skill); model.selectSkill(skill)
        XCTAssertEqual(model.skills, [skill])
        XCTAssertFalse(model.canSend)
        model.text = "review my work"
        XCTAssertEqual(model.takeSubmission()?.skills, [skill])
        XCTAssertTrue(model.skills.isEmpty)
        model.selectSkill(skill); model.removeSkill(skill.path)
        XCTAssertTrue(model.skills.isEmpty)
        model.selectSkill(skill); model.reset()
        XCTAssertTrue(model.skills.isEmpty)
    }

    func testSlashSkillsKeepDuplicateNamesIdentifiedByPath() {
        let a = AgentSkill(name: "review", path: "/a/SKILL.md", description: "Source review")
        let b = AgentSkill(name: "review", path: "/b/SKILL.md", description: "Source review")
        let disabled = AgentSkill(name: "review", path: "/disabled/SKILL.md", enabled: false)
        let matches = SlashCommand.matching("/review", skills: [a, b, disabled])
        XCTAssertEqual(matches, [.skill(a), .skill(b)])
        XCTAssertNotEqual(matches[0].id, matches[1].id)
        XCTAssertEqual(SlashCommand.matching("/source", skills: [a]), [.skill(a)])
        XCTAssertTrue(SlashCommand.matching("/review me", skills: [a]).isEmpty)
    }

    func testDraftTransferPreservesInputsAndRejectsOldProvider() async throws {
        let root = try directory(), model = ComposerModel(store: AttachmentStore(root: root))
        await model.stagePastedImage(try png())
        let original = try XCTUnwrap(model.attachments.first)
        let skill = AgentSkill(name: "review", path: "/skills/SKILL.md")
        model.text = "original draft"; model.selectSkill(skill)
        let resolver = DeferredComposerFileResolver(), token = model.draftID
        let task = Task { await model.stageResolvedFiles(draftID: token) { await resolver.resolve() } }
        await wait { resolver.started }
        let draft = model.takeDraft()
        XCTAssertFalse(model.isPreparing)
        model.text = "another chat"
        resolver.complete([root.appendingPathComponent("missing.txt")]); await task.value
        XCTAssertEqual(model.text, "another chat")
        XCTAssertNil(model.error)
        model.restoreDraft(draft)
        XCTAssertEqual(model.text, "original draft")
        XCTAssertEqual(model.skills, [skill])
        XCTAssertEqual(model.attachments, [original])
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        model.text = "edited draft"; model.restoreDraft(draft)
        XCTAssertEqual(model.text, "edited draft", "A transferred draft can only be restored once")
        model.reset()
        await wait { !FileManager.default.fileExists(atPath: original.path) }
    }



    func testVideoClassificationAndPlaybackDoNotAutoplay() {
        XCTAssertTrue(SidePanelVideoData.isVideo(URL(fileURLWithPath: "/movie.mp4")))
        XCTAssertTrue(SidePanelVideoData.isVideo(URL(string: "https://example.com/movie.mov?download=1")!))
        XCTAssertFalse(SidePanelVideoData.isVideo(URL(string: "https://example.com/photo.png")!))
        XCTAssertFalse(SidePanelVideoData.isVideo(URL(string: "javascript:movie.mp4")!))
        let playback = SidePanelVideoPlayback()
        XCTAssertNil(playback.player)
        XCTAssertFalse(playback.loading)
        playback.stop(); XCTAssertNil(playback.player)
    }

    func testMissingVideoReportsPlaybackFailureWithoutStartingAPlayer() async throws {
        let missing = try directory().appendingPathComponent("missing.mp4")
        let playback = SidePanelVideoPlayback()
        playback.play(missing)
        await wait { playback.failed }
        XCTAssertNil(playback.player)
        XCTAssertFalse(playback.loading)
        playback.stop()
        XCTAssertFalse(playback.failed)
    }

    func testStoppingVideoLoadRejectsLateFailureAndLeavesNoPlayer() async throws {
        let missing = try directory().appendingPathComponent("missing.mp4")
        let playback = SidePanelVideoPlayback()
        playback.play(missing)
        XCTAssertTrue(playback.loading)
        // Let the asset-loading task enter its suspension, then revoke ownership.
        await Task.yield()
        playback.stop()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertNil(playback.player)
        XCTAssertFalse(playback.loading)
        XCTAssertFalse(playback.failed, "A stopped generation cannot publish an asset failure")
    }

    func testComposerDictationDisplaysPartialInEditorAndCommitsWithoutConsumingDraft() async throws {
        let model = ComposerModel(), id = UUID()
        let skill = AgentSkill(name: "review", path: "/fixture/SKILL.md")
        model.text = "Existing draft "; model.selectSkill(skill)
        let draftID = model.draftID
        XCTAssertTrue(model.beginVoiceAppend(id))
        model.updateVoiceAppend(id, display: "partial words")
        XCTAssertEqual(model.displayText, "Existing draft partial words")
        XCTAssertEqual(model.text, "Existing draft ", "Provider updates cannot mutate the base draft")
        XCTAssertFalse(model.canEdit); XCTAssertFalse(model.canSend)
        XCTAssertTrue(model.commitVoiceAppendToDraft(id, text: "Final words"))
        XCTAssertEqual(model.text, "Existing draft Final words")
        XCTAssertEqual(model.displayText, model.text)
        XCTAssertEqual(model.draftID, draftID); XCTAssertEqual(model.skills, [skill])
        XCTAssertTrue(model.canEdit); XCTAssertTrue(model.canSend)
        XCTAssertNil(model.voiceAppend)
        XCTAssertFalse(model.commitVoiceAppendToDraft(id, text: "Duplicate"))
        XCTAssertEqual(model.text, "Existing draft Final words")
    }

    func testComposerDictationRetainsPendingImportsAndCapturedContextUntilExplicitSend() async throws {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store), id = UUID()
        model.text = "Read this"
        let importing = Task { await model.stageFiles([URL(fileURLWithPath: "/file")]) }
        await wait { await store.started }
        _ = model.beginVoiceAppend(id)
        let context = AgentAttachment(id: UUID(), name: "Window context", path: "/context", kind: .file, createdAt: Date())
        let contextLease = AttachmentLease(attachment: context, store: store)
        XCTAssertTrue(model.commitVoiceAppendToDraft(id, text: "and check the date", context: contextLease))
        XCTAssertTrue(model.isPreparing); XCTAssertTrue(model.hasDraftInput); XCTAssertFalse(model.canSend)
        XCTAssertTrue(model.canEdit, "Dictation must not wait for or consume an importing attachment")
        XCTAssertEqual(model.attachments, [context])
        let copy = AgentAttachment(id: UUID(), name: "copy", path: "/copy", kind: .file, createdAt: Date())
        await store.complete(copy); await importing.value
        let submission = try XCTUnwrap(model.takeSubmission())
        XCTAssertEqual(submission.text, "Read this\nand check the date")
        XCTAssertEqual(submission.attachments.map(\.attachment), [context, copy])
    }

    func testComposerDictationRejectsSilenceAndCancelledOrReplacedDrafts() {
        let model = ComposerModel(), id = UUID()
        model.text = "Original\n"
        _ = model.beginVoiceAppend(id)
        model.updateVoiceAppend(id, display: "Partial")
        XCTAssertFalse(model.commitVoiceAppendToDraft(UUID(), text: "Wrong invocation"))
        XCTAssertEqual(model.text, "Original\n")
        XCTAssertFalse(model.commitVoiceAppendToDraft(id, text: " \n "))
        XCTAssertEqual(model.text, "Original\n"); XCTAssertNil(model.voiceAppend)
        _ = model.beginVoiceAppend(id)
        model.reset(); model.text = "New draft"
        XCTAssertFalse(model.commitVoiceAppendToDraft(id, text: "Late callback"))
        XCTAssertEqual(model.text, "New draft")
    }

    func testDraftInputDistinguishesBlockedIntentFromEmptyWhitespace() async {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store)
        model.text = " \n "
        XCTAssertFalse(model.hasDraftInput); XCTAssertFalse(model.canSend)
        let importing = Task { await model.stageFiles([URL(fileURLWithPath: "/file")]) }
        await wait { await store.started }
        XCTAssertTrue(model.hasDraftInput); XCTAssertFalse(model.canSend)
        await store.fail(); await importing.value
        XCTAssertFalse(model.hasDraftInput)
    }

    func testVoiceAppendPreservesOriginalDraftUntilAuthoritativeCompletion() async throws {
        let model = ComposerModel(), id = UUID()
        let skill = AgentSkill(name: "review", path: "/fixture/SKILL.md")
        model.text = "Existing question"; model.selectSkill(skill)
        XCTAssertTrue(model.beginVoiceAppend(id))
        XCTAssertFalse(model.canEdit); XCTAssertNil(model.takeSubmission())
        model.updateVoiceAppend(id, display: "partial words")
        XCTAssertEqual(model.text, "Existing question")
        XCTAssertEqual(model.voiceAppend?.transcription, "partial words")
        let result = await model.finishVoiceAppend(id, text: "Final words")
        let submission = try XCTUnwrap(result)
        XCTAssertEqual(submission.text, "Existing question\nFinal words")
        XCTAssertEqual(submission.skills, [skill])
        XCTAssertTrue(model.text.isEmpty); XCTAssertNil(model.voiceAppend)
        XCTAssertTrue(model.canEdit)
    }

    func testSilenceCancellationAndStaleVoiceUpdatesPreserveOriginalDraft() async {
        let model = ComposerModel(), id = UUID(), stale = UUID()
        model.text = "Original"
        XCTAssertTrue(model.beginVoiceAppend(id))
        model.updateVoiceAppend(stale, display: "wrong")
        XCTAssertEqual(model.voiceAppend?.transcription, "")
        let empty = await model.finishVoiceAppend(id, text: " \n ")
        XCTAssertNil(empty); XCTAssertEqual(model.text, "Original")
        XCTAssertTrue(model.beginVoiceAppend(stale))
        model.cancelVoiceAppend(id)
        XCTAssertNotNil(model.voiceAppend)
        model.cancelVoiceAppend(stale)
        XCTAssertEqual(model.text, "Original")
        let late = await model.finishVoiceAppend(stale, text: "late")
        XCTAssertNil(late)
    }

    func testVoiceFinalizationWaitsForStartedImportsAndTransfersExactCopy() async throws {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store), id = UUID()
        model.text = "Original"
        let importing = Task { await model.stageFiles([URL(fileURLWithPath: "/file")]) }
        await wait { await store.started }
        XCTAssertTrue(model.beginVoiceAppend(id))
        let finalizing = Task { await model.finishVoiceAppend(id, text: "Spoken") }
        await wait { model.voiceAppend?.phase == .finalizing }
        XCTAssertTrue(model.isPreparing)
        let copy = AgentAttachment(id: UUID(), name: "copy", path: "/fixture", kind: .file, createdAt: Date())
        await store.complete(copy); await importing.value
        let result = await finalizing.value
        let submission = try XCTUnwrap(result)
        XCTAssertEqual(submission.text, "Original\nSpoken")
        XCTAssertEqual(submission.attachments.map(\.attachment), [copy])
    }

    func testImportFailureKeepsCombinedVoiceInputsRecoverable() async {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store), id = UUID()
        model.text = "Original"
        let importing = Task { await model.stageFiles([URL(fileURLWithPath: "/file")]) }
        await wait { await store.started }
        _ = model.beginVoiceAppend(id)
        let finalizing = Task { await model.finishVoiceAppend(id, text: "Spoken") }
        await wait { model.voiceAppend?.phase == .finalizing }
        await store.fail(); await importing.value
        let result = await finalizing.value
        XCTAssertNil(result)
        XCTAssertEqual(model.text, "Original\nSpoken")
        XCTAssertNil(model.voiceAppend); XCTAssertNotNil(model.error)
        XCTAssertTrue(model.canSend, "User can explicitly resend recovered text")
    }

    func testCancelledFinalizationCannotConsumeDraftWhenImportArrives() async {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store), id = UUID()
        model.text = "Original"
        let importing = Task { await model.stageFiles([URL(fileURLWithPath: "/file")]) }
        await wait { await store.started }
        _ = model.beginVoiceAppend(id)
        let finalizing = Task { await model.finishVoiceAppend(id, text: "Spoken") }
        await wait { model.voiceAppend?.phase == .finalizing }
        model.cancelVoiceAppend(id)
        let result = await finalizing.value
        XCTAssertNil(result)
        let copy = AgentAttachment(id: UUID(), name: "copy", path: "/fixture", kind: .file, createdAt: Date())
        await store.complete(copy); await importing.value
        XCTAssertEqual(model.text, "Original")
        XCTAssertEqual(model.attachments, [copy])
    }

    func testVoiceSubmissionRetainsUnavailableExplicitContextAsEvidence() async throws {
        let model = ComposerModel(), id = UUID(), root = try directory()
        model.setScene(.init(target: .failure(.permissionDenied), capturer: DeferredWindowCapturer(), store: .init(root: root)))
        await wait { !model.isPreparing }
        _ = model.beginVoiceAppend(id)
        let result = await model.finishVoiceAppend(id, text: "Valid speech")
        let submission = try XCTUnwrap(result)
        XCTAssertNotNil(submission.scene)
        guard case .unavailable = await submission.scene?.resolve() else { return XCTFail("Expected explicit unavailable evidence") }
    }

    func testVoiceFinalizationHandsSubmissionOffBeforeReturning() async throws {
        let model = ComposerModel(), id = UUID()
        model.text = "Draft"; _ = model.beginVoiceAppend(id)
        var handedOff: SidePanelSubmission?
        let result = await model.finishVoiceAppend(id, text: "Voice") { submission in
            XCTAssertNil(model.voiceAppend)
            XCTAssertTrue(model.text.isEmpty)
            handedOff = submission
        }
        XCTAssertEqual(handedOff?.text, "Draft\nVoice")
        XCTAssertEqual(result?.text, handedOff?.text)
        var unexpectedHandoff = false
        _ = await model.finishVoiceAppend(id, text: "Stale") { _ in unexpectedHandoff = true }
        XCTAssertFalse(unexpectedHandoff)
    }

    func testCancellingFinishTaskRestoresDraftWithoutWaitingForImport() async {
        let store = DeferredAttachmentStore(), model = ComposerModel(store: store), id = UUID()
        model.text = "Original"
        let importing = Task { await model.stageFiles([URL(fileURLWithPath: "/file")]) }
        await wait { await store.started }
        _ = model.beginVoiceAppend(id)
        let finalizing = Task { await model.finishVoiceAppend(id, text: "Spoken") }
        await wait { model.voiceAppend?.phase == .finalizing }
        finalizing.cancel()
        let result = await finalizing.value
        XCTAssertNil(result); XCTAssertEqual(model.text, "Original"); XCTAssertNil(model.voiceAppend)
        let copy = AgentAttachment(id: UUID(), name: "copy", path: "/fixture", kind: .file, createdAt: Date())
        await store.complete(copy); await importing.value
        XCTAssertEqual(model.attachments, [copy])
    }

    func testAlreadyStartedDropResolutionWaitsThroughStagingForVoiceSubmission() async throws {
        let root = try directory(), source = root.appendingPathComponent("example.txt")
        try Data("original".utf8).write(to: source)
        let model = ComposerModel(store: AttachmentStore(root: root.appendingPathComponent("Attachments")))
        let resolver = DeferredComposerFileResolver(), token = model.draftID, id = UUID()
        let importing = Task { await model.stageResolvedFiles(draftID: token) { await resolver.resolve() } }
        await wait { resolver.started }
        _ = model.beginVoiceAppend(id)
        let finalizing = Task { await model.finishVoiceAppend(id, text: "Read the file") }
        await wait { model.voiceAppend?.phase == .finalizing }
        resolver.complete([source]); await importing.value
        let result = await finalizing.value
        let submission = try XCTUnwrap(result)
        XCTAssertEqual(submission.text, "Read the file")
        let attachment = try XCTUnwrap(submission.attachments.first?.attachment)
        XCTAssertEqual(attachment.name, "example.txt")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: attachment.path)), Data("original".utf8))
    }

    func testFailedVoiceImportCanRecoverCaptureWithoutReplacingExplicitContext() async throws {
        let root = try directory(), model = ComposerModel(store: DeferredAttachmentStore())
        let store = SceneArtifactStore(root: root.appendingPathComponent("Scenes"))
        let explicitCapturer = DeferredWindowCapturer()
        let explicit = SceneCaptureLease(target: .success(target()), capturer: explicitCapturer, store: store)
        model.setScene(explicit)
        await wait { await explicitCapturer.targets.count == 1 }; await explicitCapturer.complete()
        await wait { !model.isPreparing }
        model.text = "Original"
        // An unresolved dropped URL is a preparation failure, not a cancelled picker.
        let resolver = DeferredComposerFileResolver(), draft = model.draftID, id = UUID()
        let importing = Task { await model.stageResolvedFiles(draftID: draft) { await resolver.resolve() } }
        await wait { resolver.started }; _ = model.beginVoiceAppend(id)
        let finishing = Task { await model.finishVoiceAppend(id, text: "Spoken") }
        await wait { model.voiceAppend?.phase == .finalizing }
        resolver.complete([]); await importing.value
        let result = await finishing.value; XCTAssertNil(result)
        let voiceCapturer = DeferredWindowCapturer()
        let voice = SceneCaptureLease(target: .success(target()), capturer: voiceCapturer, store: store)
        XCTAssertTrue(model.recoverVoiceScene(voice, invocationID: id))
        XCTAssertFalse(model.recoverVoiceScene(voice, invocationID: id), "Ownership can only transfer once")
        await wait { await voiceCapturer.targets.count == 1 }; await voiceCapturer.complete()
        await wait { !model.isPreparing }
        XCTAssertEqual(model.additionalContext.count, 1)
        let frozen = try XCTUnwrap(model.takeSubmission())
        XCTAssertEqual(frozen.text, "Original\nSpoken")
        XCTAssertEqual(frozen.scene?.id, explicit.id)
        XCTAssertEqual(frozen.additionalScenes.map(\.id), [voice.id])
        XCTAssertTrue(model.additionalContext.isEmpty)
    }

    func testRecoveryContextSurvivesDraftTransferAndRemovalRejectsLateEvidence() async throws {
        let root = try directory(), model = ComposerModel()
        let resolver = DeferredComposerFileResolver(), draftID = model.draftID, id = UUID()
        let importing = Task { await model.stageResolvedFiles(draftID: draftID) { await resolver.resolve() } }
        await wait { resolver.started }; _ = model.beginVoiceAppend(id)
        let finishing = Task { await model.finishVoiceAppend(id, text: "Spoken") }
        await wait { model.voiceAppend?.phase == .finalizing }
        resolver.complete([]); await importing.value; _ = await finishing.value
        let capturer = DeferredWindowCapturer()
        let voice = SceneCaptureLease(target: .success(target()), capturer: capturer, store: .init(root: root))
        XCTAssertTrue(model.recoverVoiceScene(voice, invocationID: id))
        await wait { await capturer.targets.count == 1 }
        let draft = model.takeDraft()
        XCTAssertTrue(model.additionalContext.isEmpty)
        model.restoreDraft(draft)
        model.removeRecoveryScene(voice.id)
        await capturer.complete()
        _ = await voice.resolve()
        XCTAssertTrue(model.additionalContext.isEmpty)
        XCTAssertFalse(model.isPreparing)
    }

    func testCancelledFilePickerStillAllowsVoiceWithOriginalDraft() async {
        let model = ComposerModel(), resolver = DeferredComposerFileResolver(), draft = model.draftID, id = UUID()
        model.text = "Original"
        let picker = Task { await model.stageResolvedFiles(draftID: draft, emptyIsCancellation: true) { await resolver.resolve() } }
        await wait { resolver.started }; _ = model.beginVoiceAppend(id)
        let finishing = Task { await model.finishVoiceAppend(id, text: "Voice") }
        await wait { model.voiceAppend?.phase == .finalizing }
        resolver.complete([]); await picker.value
        let result = await finishing.value
        XCTAssertEqual(result?.text, "Original\nVoice"); XCTAssertNil(model.error)
    }

}
