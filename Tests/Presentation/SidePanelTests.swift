import AppKit
import MarkdownUI
import XCTest
@testable import Oko

@MainActor
final class SidePanelTests: XCTestCase {
    func testExplicitCopyPreservesExactTextOnAnIsolatedPasteboard() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let source = "  हिन्दी\n\t👁 trailing space  \n"
        XCTAssertTrue(ClipboardCopy.write(source, to: board))
        XCTAssertEqual(board.string(forType: .string), source)
        XCTAssertTrue(ClipboardCopy.write("", to: board))
        XCTAssertEqual(board.string(forType: .string), "")
    }

    func testJavaScriptSyntaxHighlightPreservesExactSelectableSource() {
        let code = "const app = await cua.getApp(\"ChatGPT\"); // inspect\nawait app.typeText('hello');"
        let highlighted = SidePanelJavaScriptHighlight.render(code)
        XCTAssertEqual(String(highlighted.characters), code)
        XCTAssertGreaterThan(highlighted.runs.count, 2, "Keywords, strings and comments should have distinct styling")
    }

    func testPermissionArrivalAndPanelHidingPreserveComposerFocusRequest() {
        let presentation = SidePanelPresentation(), requestID = UUID(), chat = UUID()
        let focus = presentation.focusRequest
        presentation.setFocus(.submission(UUID()))
        let pending = PendingResourcePermission(id: requestID,
            context: .init(conversationID: chat, runID: UUID(), threadID: "thread", turnID: "turn", connectionID: UUID()),
            title: "Downloads", detail: "Read files", resourcesSummary: "Read · /Users/example/Downloads", reason: "Find invoice", command: nil)
        presentation.setPermissions(pending: [pending], grants: [], error: nil)
        presentation.visible = false
        presentation.settingsPresented = true
        XCTAssertEqual(presentation.pendingPermissions.first?.id, requestID)
        XCTAssertEqual(presentation.focusRequest, focus, "A permission request must not redirect typing to the composer")
        presentation.visible = true
        presentation.settingsPresented = false
        XCTAssertEqual(presentation.pendingPermissions, [pending])
    }
    func testSettingsPresentationDoesNotOwnOrReplaceDraftAndVoiceState() {
        let presentation = SidePanelPresentation()
        let invocation = UUID()
        presentation.setFocus(.voice(invocation))
        presentation.updateVoice(.init(phase: .listening, transcript: "Current request"))
        presentation.settingsPresented = true
        XCTAssertEqual(presentation.contentFocus, .voice(invocation))
        XCTAssertEqual(presentation.voice.transcript, "Current request")
        presentation.settingsPresented = false
        XCTAssertEqual(presentation.contentFocus, .voice(invocation))
    }
    func testPreviewSelectionCannotBorrowOldAnswerWhileQueued() {
        let id = UUID()
        var user = AgentTimelineItem(id: id.uuidString, itemID: id.uuidString, kind: .user, text: "New question", status: "queued")
        let old = AgentTimelineItem(id: "old", turnID: "old-turn", itemID: "old", kind: .assistant, text: "Older answer")
        var timeline = AgentTimelineSnapshot(items: [old, user])
        XCTAssertEqual(ConversationPreviewSelection.items(in: timeline, focus: .submission(id)), [user])
        user.turnID = "new-turn"
        let current = AgentTimelineItem(id: "current", turnID: "new-turn", itemID: "current", kind: .assistant, text: "Current answer")
        timeline.items = [old, user, current]
        XCTAssertEqual(ConversationPreviewSelection.items(in: timeline, focus: .submission(id)), [user, current])
        XCTAssertTrue(ConversationPreviewSelection.items(in: timeline, focus: .voice(UUID())).isEmpty)
        XCTAssertTrue(ConversationPreviewSelection.items(in: timeline, focus: .none).isEmpty)
    }
    func testPresentationVoiceUpdatesDoNotReplaceConversationOrSpeech() {
        let presentation = SidePanelPresentation()
        let id = UUID()
        presentation.setFocus(.voice(id))
        presentation.updatePlaying(messageID: "answer")
        presentation.updateVoice(.init(phase: .listening, transcript: "Draft"))
        XCTAssertEqual(presentation.contentFocus, .voice(id))
        XCTAssertEqual(presentation.voice.transcript, "Draft")
        XCTAssertEqual(presentation.playingMessageID, "answer")
    }
    func testApplicationTestHostDoesNotStartLiveShortcutMonitors() {
        let coordinator = AppCoordinator()
        XCTAssertFalse(coordinator.responseShortcutRegistered)
        XCTAssertEqual(coordinator.shortcutStatus, .unavailable)
        XCTAssertTrue(coordinator.agentDisplay.answer.isEmpty)
    }
    func testVoiceFailureSurvivesProviderDismissalUntilReplaced() {
        let presentation = SidePanelPresentation()
        presentation.setFocus(.voice(UUID()))
        presentation.updateVoice(.init(phase: .failed, transcript: "Partial", warning: "Network failed"))
        presentation.updateVoice(.init())
        XCTAssertEqual(presentation.voice.phase, .failed)
        XCTAssertEqual(presentation.voice.warning, "Network failed")
        presentation.setFocus(.voice(UUID()))
        presentation.updateVoice(.init(phase: .preparing))
        XCTAssertEqual(presentation.voice.phase, .preparing)
        XCTAssertTrue(presentation.voice.transcript.isEmpty)
    }
    func testActivityPreservesIdenticalExecutionsAndChronologicalBoundaries() {
        let first = AgentTimelineItem(id: "1", turnID: "turn", itemID: "1", kind: .tool,
            title: "pwd", tool: .init(family: "commandExecution"))
        var second = first; second.id = "2"; second.itemID = "2"
        let commentary = AgentTimelineItem(id: "c", turnID: "turn", itemID: "c", kind: .commentary, text: "Checking")
        var third = first; third.id = "3"; third.itemID = "3"
        let steps = SidePanelActivity.steps([first, second, commentary, third])
        XCTAssertEqual(steps.map { $0.items.count }, [2, 1, 1])
        XCTAssertEqual(steps.first?.id, first.id)
        XCTAssertEqual(steps.first?.title, "Ran 2 commands")
        XCTAssertEqual(steps.first?.items.map(\.itemID), ["1", "2"])
    }
    func testWorkingSectionDoesNotIncludeFinalAnswerOrEmptyNotice() {
        let rows: [AgentTimelineItem] = [
            .init(id: "u", turnID: "t", itemID: "u", kind: .user, text: "Question"),
            .init(id: "empty", turnID: "t", itemID: "empty", kind: .notice),
            .init(id: "tool", turnID: "t", itemID: "tool", kind: .tool, title: "pwd"),
            .init(id: "reason", turnID: "t", itemID: "reason", kind: .commentary, text: "Checking"),
            .init(id: "final", turnID: "t", itemID: "final", kind: .assistant, text: "Done")
        ]
        let entries = SidePanelActivity.entries(rows, turns: [.init(id: "t", status: "completed")])
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[1].items.map(\.id), ["tool", "reason"])
        XCTAssertEqual(entries[1].id, "activity:t:tool")
        XCTAssertEqual(entries[2].items.first?.kind, .assistant)
    }
    func testActivitySegmentsRespectFollowupsAnswersAndTurnsWithStableIdentity() {
        func row(_ id: String, _ kind: AgentTimelineItem.Kind, _ turn: String = "t") -> AgentTimelineItem {
            .init(id: id, turnID: turn, itemID: id, kind: kind, text: id)
        }
        let rows = [row("u", .user), row("a", .tool), row("v", .user), row("b", .tool),
                    row("c", .commentary), row("answer", .assistant), row("d", .tool), row("e", .tool, "other")]
        let turns: [AgentTurnInfo] = [.init(id: "t", status: "inProgress", startedAt: .now)]
        let entries = SidePanelActivity.entries(rows, turns: turns)
        XCTAssertEqual(entries.map { $0.items.map(\.id) }, [["u"], ["a"], ["v"], ["b", "c"], ["answer"], ["d"], ["e"]])
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertEqual(entries[1].turn?.status, "completed")
        XCTAssertEqual(entries[5].turn?.status, "inProgress")
        XCTAssertFalse(entries.filter { $0.turn?.id == "t" }.contains { $0.showsDuration }, "Final answer owns total duration")
        var streamed = rows
        streamed[3].text = "Output changed"
        XCTAssertEqual(SidePanelActivity.entries(streamed, turns: turns).map(\.id), entries.map(\.id))
        let earlier = [row("earlier", .user, "old")] + rows
        XCTAssertEqual(Array(SidePanelActivity.entries(earlier, turns: turns).dropFirst()).map(\.id), entries.map(\.id))
    }
    func testReloadedHistoryKeepsFollowupChronologyWithoutDeliveryBadges() {
        let history: JSONValue = .object(["turns": .array([.object([
            "id": .string("t"), "status": .string("completed"), "items": .array([
                .object(["id": .string("u1"), "type": .string("userMessage"), "content": .array([.object(["type": .string("text"), "text": .string("A")])])]),
                .object(["id": .string("a"), "type": .string("commandExecution"), "status": .string("completed")]),
                .object(["id": .string("u2"), "type": .string("userMessage"), "content": .array([.object(["type": .string("text"), "text": .string("B")])])]),
                .object(["id": .string("b"), "type": .string("commandExecution"), "status": .string("completed")])])])])])
        let rows = AgentTimelineProjection.history(history)
        let entries = SidePanelActivity.entries(rows, turns: [.init(id: "t", status: "completed")])
        XCTAssertEqual(entries.map { $0.items.map(\.itemID) }, [["u1"], ["a"], ["u2"], ["b"]])
        XCTAssertTrue(rows.allSatisfy { $0.delivery == nil })
    }
    func testFailedChildCannotTerminateOrCollapseActiveOrRecoveredTurn() {
        let failed = AgentTimelineItem(id: "bad", turnID: "t", itemID: "bad", kind: .tool, status: "failed")
        let retry = AgentTimelineItem(id: "retry", turnID: "t", itemID: "retry", kind: .tool, status: "inProgress")
        let active = SidePanelActivity.entries([failed, retry], turns: [.init(id: "t", status: "inProgress")])
        XCTAssertEqual(active[0].turn?.status, "inProgress")
        var disclosure = SidePanelDisclosureState(status: "inProgress", working: true)
        disclosure.update(count: 1, status: active[0].turn!.status, working: true)
        XCTAssertTrue(disclosure.expanded)
        let recovered = SidePanelActivity.entries([failed, retry], turns: [.init(id: "t", status: "completed")])
        XCTAssertEqual(recovered[0].turn?.status, "completed")
        XCTAssertEqual(recovered[0].items[0].status, "failed", "Keep the child failure truthful")
        for outcome in ["failed", "interrupted"] {
            XCTAssertEqual(SidePanelActivity.entries([retry], turns: [.init(id: "t", status: outcome)])[0].turn?.status, outcome)
        }
    }
    func testTerminalErrorIsOutsideActivityAndNotRepeatedByOwnerError() {
        let tool = AgentTimelineItem(id: "tool", turnID: "t", itemID: "tool", kind: .tool)
        let error = AgentTimelineItem(id: "error", turnID: "t", itemID: "failure", kind: .notice,
                                     text: "Connection failed", status: "failed")
        let entries = SidePanelActivity.entries([tool, error], turns: [.init(id: "t", status: "failed")])
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries[0].isActivity); XCTAssertFalse(entries[1].isActivity)
        XCTAssertEqual(SidePanelActivity.responseErrors(items: [tool, error], candidates: [error.text, "Import failed", "Import failed"]), ["Import failed"])
        let history: JSONValue = .object(["turns": .array([.object(["id": .string("t"), "status": .string("failed"),
            "error": .object(["message": .string(error.text)]), "items": .array([
                .object(["id": .string("tool"), "type": .string("commandExecution"), "status": .string("completed")])])])])])
        let reopened = AgentTimelineProjection.history(history)
        XCTAssertEqual(SidePanelActivity.entries(reopened, turns: [.init(id: "t", status: "failed")]).count, 2)
    }
    func testEarlierFailedSegmentDoesNotFailLaterSegmentOrHideNotices() {
        let rows: [AgentTimelineItem] = [
            .init(id: "a", turnID: "t", itemID: "a", kind: .tool, status: "failed"),
            .init(id: "u", turnID: "t", itemID: "u", kind: .user),
            .init(id: "b", turnID: "t", itemID: "b", kind: .tool),
            .init(id: "a2", turnID: "other", itemID: "a2", kind: .assistant),
            .init(id: "n1", turnID: "other", itemID: "n1", kind: .notice, text: "First"),
            .init(id: "n2", turnID: "other", itemID: "n2", kind: .notice, text: "Second")]
        let entries = SidePanelActivity.entries(rows, turns: [.init(id: "t", status: "inProgress")])
        XCTAssertEqual(entries[0].turn?.status, "completed")
        XCTAssertEqual(entries[2].turn?.status, "inProgress")
        XCTAssertEqual(entries.suffix(2).map { $0.items.first?.text }, ["First", "Second"])
    }
    func testOnlyLastActivitySegmentShowsTotalTurnDuration() {
        let rows: [AgentTimelineItem] = [
            .init(id: "a", turnID: "t", itemID: "a", kind: .tool),
            .init(id: "u", turnID: "t", itemID: "u", kind: .user),
            .init(id: "b", turnID: "t", itemID: "b", kind: .tool)]
        let entries = SidePanelActivity.entries(rows, turns: [.init(id: "t", status: "completed", durationMS: 1000)])
        XCTAssertEqual(entries.map(\.showsDuration), [false, false, true])
        XCTAssertEqual(entries[0].turn?.status, "completed")
        XCTAssertEqual(entries[2].turn?.status, "completed")
    }
    func testEmptyReasoningIsSuppressedAndUnknownMeaningfulItemsRemain() {
        let rows: [AgentTimelineItem] = [
            .init(id: "reason", itemID: "reason", kind: .commentary, text: "  "),
            .init(id: "unknown", itemID: "unknown", kind: .notice, text: "Unsupported activity payload")
        ]
        let entries = SidePanelActivity.entries(rows, turns: [])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].items.first?.id, "unknown")
        let waiting = SidePanelActivity.entries([], turns: [.init(id: "waiting", status: "inProgress")])
        XCTAssertTrue(waiting.isEmpty, "Waiting without actual activity must not synthesize a Worked section")
        XCTAssertTrue(SidePanelActivity.entries([], turns: [.init(id: "older", status: "completed")]).isEmpty,
            "Incremental history must not reintroduce hidden turns as empty Working rows")
        let unclassified = [AgentTimelineItem(id: "a", itemID: "a", kind: .tool),
            AgentTimelineItem(id: "b", itemID: "b", kind: .tool)]
        XCTAssertEqual(SidePanelActivity.steps(unclassified).count, 2, "Do not invent a common tool family")
    }
    func testAnswerOnlyHasNoWorkSectionButFinalResponseHasTotalTime() {
        let user = AgentTimelineItem(id: "u", turnID: "t", itemID: "u", kind: .user, text: "Hi")
        let first = AgentTimelineItem(id: "a1", turnID: "t", itemID: "a1", kind: .assistant, text: "First", status: "completed")
        let last = AgentTimelineItem(id: "a2", turnID: "t", itemID: "a2", kind: .assistant, text: "Final", status: "completed")
        var snapshot = AgentTimelineSnapshot(items: [user, first, last], turns: [.init(id: "t", status: "completed", durationMS: 842)])
        XCTAssertFalse(SidePanelActivity.entries(snapshot.items, turns: snapshot.turns).contains(where: \.isActivity))
        XCTAssertNil(SidePanelActivity.responseDuration(first, in: snapshot))
        XCTAssertEqual(SidePanelActivity.responseDuration(last, in: snapshot), "<1s")
        snapshot.turns[0].durationMS = nil
        XCTAssertNil(SidePanelActivity.responseDuration(last, in: snapshot))
        snapshot.turns[0].durationMS = 73200; snapshot.turns[0].status = "interrupted"
        XCTAssertEqual(SidePanelActivity.responseDuration(last, in: snapshot), "1m 13s")
        let failure = AgentTimelineItem(id: "error", turnID: "t", itemID: "error", kind: .notice, text: "Network failed")
        let entries = SidePanelActivity.entries([user, failure], turns: snapshot.turns)
        XCTAssertEqual(entries.count, 2)
        XCTAssertFalse(entries[1].isActivity)
        XCTAssertEqual(entries[1].items.first?.text, "Network failed")
    }
    func testDisclosureOnlyCollapsesOnceForNewGroupAndCompletion() {
        var group = SidePanelDisclosureState()
        group.expanded = true
        group.update(count: 2, status: "completed")
        XCTAssertFalse(group.expanded)
        group.expanded = true
        group.update(count: 3, status: "completed")
        XCTAssertTrue(group.expanded)
        var working = SidePanelDisclosureState(status: "inProgress", working: true)
        XCTAssertTrue(working.expanded)
        working.update(count: 1, status: "completed", working: true)
        XCTAssertFalse(working.expanded)
        working.expanded = true
        working.update(count: 1, status: "completed", working: true)
        XCTAssertTrue(working.expanded)
    }
    func testDurationUsesWireTimingAndDoesNotInventHistoricalStart() {
        let start = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(SidePanelActivity.duration(.init(id: "t", startedAt: start), now: start.addingTimeInterval(83)), "1m 23s")
        XCTAssertEqual(SidePanelActivity.duration(.init(id: "t", durationMS: 4200), now: start), "4s")
        XCTAssertNil(SidePanelActivity.duration(.init(id: "t"), now: start))
    }
    func testUsageLimitErrorBareURLsAreRenderedAsLinks() {
        let source = "You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/codex/settings/usage to purchase more credits or try again at 3:43 PM."
        let html = MarkdownContent(source).renderHTML()
        XCTAssertTrue(html.contains("href=\"https://chatgpt.com/explore/pro\""))
        XCTAssertTrue(html.contains("href=\"https://chatgpt.com/codex/settings/usage\""))
        XCTAssertFalse(html.contains("href=\"https://chatgpt.com/explore/pro),\""))
        let item = AgentTimelineItem(id: "error", itemID: "error", kind: .notice, text: source)
        let presentation = SidePanelPresentation()
        XCTAssertTrue(presentation.markdown(for: item).renderHTML().contains("href="))
    }
    func testInitialPanelUsesTopRightPlacementAndClampsRememberedWidth() {
        let screen = CGRect(x: -1920, y: 240, width: 1920, height: 1040)
        let frame = SidePanelGeometry.frame(in: screen, width: 900)
        XCTAssertEqual(frame.width, SidePanelTokens.maximumWidth)
        XCTAssertEqual(frame.maxX, screen.maxX - SidePanelTokens.screenInset)
        XCTAssertEqual(frame.maxY, screen.maxY - SidePanelTokens.screenInset)
        XCTAssertEqual(frame.height, 620)
        XCTAssertTrue(screen.contains(frame))
        XCTAssertEqual(SidePanelGeometry.frame(in: screen, width: 100).width, SidePanelTokens.minimumWidth)
        let tiny = CGRect(x: 0, y: 0, width: 300, height: 500)
        XCTAssertTrue(tiny.contains(SidePanelGeometry.frame(in: tiny, width: 440)))
    }
    func testQuartzConversionPreservesNegativeDisplayOrigin() {
        let bounds = CGRect(x: -900, y: 100, width: 700, height: 500)
        XCTAssertEqual(SidePanelGeometry.appKitRect(bounds, primaryTop: 1080),
            CGRect(x: -900, y: 480, width: 700, height: 500))
    }
    func testEnterNeverSubmitsMarkedTextOrShiftOptionNewlines() {
        XCTAssertTrue(ComposerTextView.shouldSubmit(keyCode: 36, flags: [], marked: false))
        XCTAssertTrue(ComposerTextView.shouldSubmit(keyCode: 76, flags: .command, marked: false))
        XCTAssertFalse(ComposerTextView.shouldSubmit(keyCode: 36, flags: .shift, marked: false))
        XCTAssertFalse(ComposerTextView.shouldSubmit(keyCode: 36, flags: .option, marked: false))
        XCTAssertFalse(ComposerTextView.shouldSubmit(keyCode: 36, flags: [], marked: true))
        XCTAssertFalse(ComposerTextView.shouldSubmit(keyCode: 48, flags: [], marked: false))
        XCTAssertTrue(ComposerTextView.canNavigateCommands(flags: [], marked: false))
        XCTAssertFalse(ComposerTextView.canNavigateCommands(flags: .shift, marked: false))
        XCTAssertFalse(ComposerTextView.canNavigateCommands(flags: [], marked: true))
    }
    func testSlashSearchIsExplicitAndDoesNotInterpretOrdinaryProse() {
        XCTAssertEqual(SlashCommand.matching("/"), SlashCommand.allCases)
        XCTAssertEqual(SlashCommand.matching("/im"), [.image])
        XCTAssertEqual(SlashCommand.matching("/screenshot"), [.screenshot])
        XCTAssertEqual(SlashCommand.matching("/file"), [.file])
        XCTAssertTrue(SlashCommand.matching("Try /context here").isEmpty)
        XCTAssertTrue(SlashCommand.matching("/file important notes").isEmpty)
        XCTAssertTrue(SlashCommand.matching("/unknown").isEmpty)
    }
    func testGFMAndPartialStreamingFixturesRenderWithoutRewritingSource() {
        let source = """
        # Résumé and हिन्दी

        A **strong** idea with [a link](https://example.com).

        - [x] Reviewed
        - [ ] Pending

        | Name | Status |
        | --- | --- |
        | Window | Ready |

        ```swift
        let café = "screen"
        ```
        """
        let content = MarkdownContent(source)
        let html = content.renderHTML()
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("https://example.com"))
        XCTAssertTrue(html.contains("language-swift"))
        XCTAssertTrue(content.renderPlainText().contains("हिन्दी"))
        for partial in ["**strong", "[unfinished](https://", "```swift\nlet x =", "| Name |\n|---|", "![alt](file:///missing.png)"] {
            XCTAssertFalse(MarkdownContent(partial).renderHTML().isEmpty)
        }
    }
    func testContentGrowthDoesNotSuspendFollowingUntilUserScrolls() {
        let scroll = NSScrollView(frame: .init(x: 0, y: 0, width: 400, height: 300))
        let document = NSView(frame: .init(x: 0, y: 0, width: 400, height: 1000))
        scroll.documentView = document
        var distances: [CGFloat] = []
        let probe = SidePanelScrollProbe { distances.append($0) }
        document.addSubview(probe)
        probe.bind()
        document.setFrameSize(.init(width: 400, height: 1400))
        XCTAssertTrue(distances.isEmpty, "Stream layout alone must not be treated as user scrolling")
        scroll.contentView.scroll(to: .init(x: 0, y: 250))
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        XCTAssertEqual(distances.count, 1)
        XCTAssertGreaterThan(distances[0], SidePanelTokens.bottomSlop)
        scroll.contentView.scroll(to: .zero)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        XCTAssertEqual(distances.last, 0)
        probe.removeFromSuperview()
        probe.bind()
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        XCTAssertEqual(distances.count, 2, "Detached observers must stop updating the transcript")
    }
    func testWorkingDisclosureReopensForNewWorkAndSettlesOnFailure() {
        var state = SidePanelDisclosureState(status: "completed", working: true)
        state.update(count: 1, status: "inProgress", working: true)
        XCTAssertTrue(state.expanded)
        state.expanded = false
        state.update(count: 2, status: "inProgress", working: true)
        XCTAssertFalse(state.expanded, "Streaming must respect an explicit collapse")
        state.update(count: 2, status: "failed", working: true)
        XCTAssertFalse(state.expanded)
        state.update(count: 2, status: "inProgress", working: true)
        XCTAssertTrue(state.expanded)
    }
}
