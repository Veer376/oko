import AppKit
import Darwin
import XCTest
@testable import MacVoiceCompanion

private final class ControlTestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

@MainActor
final class ComputerControlTests: XCTestCase {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("control tests ü \(UUID())") }
    private func session(_ service: ComputerControlService, policy: ComputerControlPolicy = .init()) throws -> (ControlSession, URL) {
        let file = try service.begin(runID: UUID(), policy: policy)
        return (try JSONDecoder().decode(ControlSession.self, from: Data(contentsOf: file)), file)
    }
    private func send(_ request: ControlRequest, to service: ComputerControlService, uid: uid_t = getuid()) async -> ControlReply {
        await withCheckedContinuation { continuation in service.accept(request, peerUID: uid) { continuation.resume(returning: $0) } }
    }
    private func wait(_ predicate: () -> Bool) async {
        for _ in 0..<200 { if predicate() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        XCTFail("Control fixture did not reach checkpoint")
    }

    func testCoordinatesMapDeliveredCropAcrossRetinaAndNegativeDisplayOrigin() throws {
        let geometry = ControlImageGeometry(windowBounds: CGRect(x: -1000, y: 80, width: 1000, height: 600),
            sourcePixelSize: CGSize(width: 2000, height: 1200), cropPixels: CGRect(x: 400, y: 200, width: 1000, height: 600),
            deliveredPixelSize: CGSize(width: 500, height: 300))
        XCTAssertEqual(try geometry.screenPoint(x: 100, y: 50), CGPoint(x: -700, y: 230))
        XCTAssertThrowsError(try geometry.screenPoint(x: 500, y: 0))
        XCTAssertThrowsError(try geometry.screenPoint(x: -1, y: 0))
        XCTAssertThrowsError(try geometry.screenPoint(x: .nan, y: 0))
        let invalid = ControlImageGeometry(windowBounds: .zero, sourcePixelSize: CGSize(width: 100, height: 100),
            cropPixels: CGRect(x: 90, y: 0, width: 20, height: 10), deliveredPixelSize: CGSize(width: 20, height: 10))
        XCTAssertThrowsError(try invalid.screenPoint(x: 1, y: 1))
    }

    func testAuthenticationRefusesWrongUserTokenAndEndpointBeforeHandler() async throws {
        let root = root(), counter = ControlTestCounter()
        let service = ComputerControlService(root: root) { _, _ in counter.increment(); return .init(outcome: .verified, code: "fixture", message: "ok") }
        defer { service.shutdown(); try? FileManager.default.removeItem(at: root) }
        let (valid, _) = try session(service)
        let request = ControlRequest(session: valid, operationID: UUID(), command: "act")
        let wrongUID = await send(request, to: service, uid: getuid() + 1)
        XCTAssertEqual(wrongUID.code, "unauthorized")
        let wrongToken = ControlSession(runID: valid.runID, token: "wrong", socketPath: valid.socketPath)
        let denied = await send(.init(session: wrongToken, operationID: UUID(), command: "act"), to: service)
        XCTAssertEqual(denied.code, "unauthorized")
        let wrongPath = ControlSession(runID: valid.runID, token: valid.token, socketPath: "/wrong/socket")
        let deniedPath = await send(.init(session: wrongPath, operationID: UUID(), command: "act"), to: service)
        XCTAssertEqual(deniedPath.code, "unauthorized"); XCTAssertEqual(counter.count, 0)
    }

    func testLostReplyRecoveryAndDuplicateIDsNeverReplayOrRebindInput() async throws {
        let root = root(), counter = ControlTestCounter(), release = DispatchSemaphore(value: 0)
        let service = ComputerControlService(root: root) { _, _ in
            counter.increment(); release.wait()
            return .init(outcome: .dispatched, code: "fixture", message: "effect unverified", dispatchedUnits: 2)
        }
        defer { release.signal(); service.shutdown(); try? FileManager.default.removeItem(at: root) }
        let (session, _) = try self.session(service)
        let request = ControlRequest(session: session, operationID: UUID(), command: "click")
        let pending = Task { await send(request, to: service) }
        await wait { counter.count == 1 }
        // Equivalent to a client reconnecting before the first result has been delivered.
        let duplicate = await send(request, to: service)
        XCTAssertEqual(duplicate.outcome, .running)
        var conflict = request; conflict.arguments = .object(["x": .number(500)])
        let conflictResult = await send(conflict, to: service)
        XCTAssertEqual(conflictResult.code, "operation_conflict")
        release.signal()
        let completed = await pending.value
        service.revoke(session.runID)
        let status = await send(.init(session: session, operationID: UUID(), command: "status",
            arguments: .object(["operationID": .string(request.operationID.uuidString)])), to: service)
        XCTAssertEqual(status, completed); XCTAssertEqual(status.dispatchedUnits, 2)
        let oldDuplicate = await send(request, to: service)
        XCTAssertEqual(oldDuplicate, completed); XCTAssertEqual(counter.count, 1)
        let newAction = await send(.init(session: session, operationID: UUID(), command: "click"), to: service)
        XCTAssertEqual(newAction.code, "revoked")
    }

    func testRevocationStopsAdmittedQueuedWorkAndNewRunWaitsForOldNativeCall() async throws {
        let root = root(), counter = ControlTestCounter(), gate = DispatchSemaphore(value: 0)
        let service = ComputerControlService(root: root) { request, lease in
            counter.increment()
            if request.command == "held" {
                gate.wait()
                do { try lease.check(mutation: true) }
                catch { return .init(outcome: .indeterminate, code: "revoked_after_prefix", message: "one unit may have happened", dispatchedUnits: 1) }
            }
            return .init(outcome: .verified, code: "fixture", message: "ok")
        }
        defer { gate.signal(); service.shutdown(); try? FileManager.default.removeItem(at: root) }
        let (old, _) = try session(service)
        let first = Task { await send(.init(session: old, operationID: UUID(), command: "held"), to: service) }
        await wait { counter.count == 1 }
        let queued = Task { await send(.init(session: old, operationID: UUID(), command: "queued"), to: service) }
        await Task.yield()
        service.revoke(old.runID)
        let (next, _) = try session(service)
        let latest = Task { await send(.init(session: next, operationID: UUID(), command: "new"), to: service) }
        // The main actor is responsive while the handler is blocked off-main.
        XCTAssertEqual(counter.count, 1)
        gate.signal()
        let prefix = await first.value, cancelled = await queued.value, result = await latest.value
        XCTAssertEqual(prefix.outcome, .indeterminate)
        XCTAssertEqual(cancelled.outcome, .refused)
        XCTAssertEqual(result.outcome, .verified); XCTAssertEqual(counter.count, 2)
    }

    func testPausedRunAllowsObservationButNotMoreMutationsAndPolicyCannotElevate() async throws {
        let root = root()
        let service = ComputerControlService(root: root) { request, lease in
            if request.command == "disturbance" { lease.pause() }
            if request.command == "act" { try lease.check(foreground: request.arguments["foreground"].flag, mutation: true) }
            return .init(outcome: .verified, code: "fixture", message: "ok")
        }
        defer { service.shutdown(); try? FileManager.default.removeItem(at: root) }
        let (session, _) = try self.session(service)
        let elevated = await send(.init(session: session, operationID: UUID(), command: "act", arguments: .object(["foreground": .bool(true)])), to: service)
        XCTAssertEqual(elevated.code, "foreground_not_allowed")
        _ = await send(.init(session: session, operationID: UUID(), command: "disturbance"), to: service)
        let read = await send(.init(session: session, operationID: UUID(), command: "snapshot"), to: service)
        let action = await send(.init(session: session, operationID: UUID(), command: "act"), to: service)
        XCTAssertEqual(read.outcome, .verified); XCTAssertEqual(action.code, "paused")
    }

    func testCLIForwardsUnicodeJSONAndReusesJournalThroughRealUnixSocket() async throws {
        let root = root(), counter = ControlTestCounter()
        let service = ComputerControlService(root: root) { request, _ in
            counter.increment(); return .init(outcome: .verified, code: "echo", message: "fixture", data: request.arguments)
        }
        defer { service.shutdown(); try? FileManager.default.removeItem(at: root) }
        let (_, file) = try session(service)
        let payload = root.appendingPathComponent("payload ü.json")
        let value = ControlValue.object(["text": .string("Emoji 🧭 ‘quotes’ `literal` $(literal)\nnext line")])
        try JSONEncoder().encode(value).write(to: payload)
        let cli = try XCTUnwrap(Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("companion-control"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path))
        let id = UUID().uuidString
        for _ in 0..<2 {
            let process = Process(), out = Pipe(), err = Pipe()
            process.executableURL = cli
            process.arguments = ["--session", file.path, "--id", id, "snapshot", "--args", payload.path]
            process.standardOutput = out; process.standardError = err
            try process.run()
            let output = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            let reply = try JSONDecoder().decode(ControlReply.self, from: output)
            XCTAssertEqual(reply.data["text"], value["text"])
            XCTAssertEqual(reply.data["operation"].text, "snapshot")
            XCTAssertEqual(reply.data["macOSVersion"].text, ComputerControlResources.macOSVersion)
        }
        XCTAssertEqual(counter.count, 1)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testFrameBoundsAndDisconnectAreTruthful() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer { Darwin.close(fds[0]); Darwin.close(fds[1]) }
        try ControlSocketIO.write(Data("🧭".utf8), to: fds[0])
        XCTAssertEqual(try ControlSocketIO.read(fds[1], limit: 10), Data("🧭".utf8))
        try ControlSocketIO.write(Data(repeating: 65, count: 40), to: fds[0])
        XCTAssertThrowsError(try ControlSocketIO.read(fds[1], limit: 5))
        Darwin.shutdown(fds[0], SHUT_WR)
        XCTAssertThrowsError(try ControlSocketIO.read(fds[1], limit: 5))
    }

    func testClipboardLoanRestoresAllFormatsButPreservesNewerUserCopy() throws {
        let original = [["public.png": Data([1, 2, 3]), "public.utf8-plain-text": Data("old".utf8)]]
        let clipboard = TestControlClipboard(items: original)
        let loan = try ControlClipboardLoan.begin(text: "new", html: "<b>new</b>", access: clipboard)
        XCTAssertEqual(clipboard.items.first?[NSPasteboard.PasteboardType.html.rawValue], Data("<b>new</b>".utf8))
        XCTAssertEqual(loan.restore(access: clipboard), .restored)
        XCTAssertEqual(clipboard.items, original)
        let otherLoan = try ControlClipboardLoan.begin(text: "second", html: nil, access: clipboard)
        let newer = [["public.utf8-plain-text": Data("user copied this".utf8)]]
        _ = clipboard.write(newer)
        XCTAssertEqual(otherLoan.restore(access: clipboard), .preservedNewer)
        XCTAssertEqual(clipboard.items, newer)
        let failedRestore = try ControlClipboardLoan.begin(text: "third", html: nil, access: clipboard)
        clipboard.failNext = true
        XCTAssertEqual(failedRestore.restore(access: clipboard), .failed)
    }

    func testClipboardWriteFailureRestoresSavedItems() throws {
        let clipboard = TestControlClipboard(items: [["text": Data([1])]])
        clipboard.failNext = true
        XCTAssertThrowsError(try ControlClipboardLoan.begin(text: "new", html: nil, access: clipboard)) { error in
            XCTAssertTrue((error as? ControlFailure)?.possibleDispatch == true)
        }
        XCTAssertEqual(clipboard.items, [["text": Data([1])]])
    }

    func testClipboardFailureDoesNotOverwriteAnInterveningUserCopy() throws {
        let clipboard = TestControlClipboard(items: [["old": Data([1])]])
        clipboard.copyDuringFailure = [["user": Data([9])]]
        clipboard.failNext = true
        XCTAssertThrowsError(try ControlClipboardLoan.begin(text: "new", html: nil, access: clipboard))
        XCTAssertEqual(clipboard.items, [["user": Data([9])]])
    }

    func testGroundingAcceptanceRequiresMatchingModelOSAndAllRecordedCases() throws {
        let folder = root(); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("report.json")
        var report: [String: ControlValue] = ["model": .string("fixture-model"), "macOSVersion": .string("27.0.1"),
            "allPassed": .bool(true), "caseCount": .number(1), "correctCount": .number(1),
            "cases": .array([.object(["id": .string("fixture"), "passed": .bool(true)])]),
            "manifestSHA256": .string(String(repeating: "a", count: 64)), "predictionsSHA256": .string(String(repeating: "b", count: 64))]
        try JSONEncoder().encode(ControlValue.object(report)).write(to: file)
        XCTAssertTrue(ComputerControlResources.groundingAccepted(report: file, model: "fixture-model", osVersion: "27.0.1"))
        XCTAssertFalse(ComputerControlResources.groundingAccepted(report: file, model: "changed-model", osVersion: "27.0.1"))
        XCTAssertFalse(ComputerControlResources.groundingAccepted(report: file, model: "fixture-model", osVersion: "27.0.2"))
        report["correctCount"] = .number(0)
        try JSONEncoder().encode(ControlValue.object(report)).write(to: file)
        XCTAssertFalse(ComputerControlResources.groundingAccepted(report: file, model: "fixture-model", osVersion: "27.0.1"))
        XCTAssertFalse(ComputerControlResources.groundingAccepted(report: folder.appendingPathComponent("missing")))
    }

    func testShutdownInvalidatesOldEndpointAndCanStartNewSession() async throws {
        let root = root()
        let service = ComputerControlService(root: root) { _, _ in .init(outcome: .verified, code: "fixture", message: "ok") }
        defer { service.shutdown(); try? FileManager.default.removeItem(at: root) }
        let (old, _) = try session(service)
        service.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.socketPath))
        let (new, _) = try session(service)
        XCTAssertNotEqual(new.socketPath, old.socketPath)
        let oldAction = await send(.init(session: old, operationID: UUID(), command: "act"), to: service)
        XCTAssertEqual(oldAction.code, "revoked")
        let newAction = await send(.init(session: new, operationID: UUID(), command: "act"), to: service)
        XCTAssertEqual(newAction.outcome, .verified)
    }

    func testNamedKeysRejectTyposInsteadOfTypingCommandNames() throws {
        XCTAssertEqual(try ControlKeyChord.parse("command+shift+n").code, 45)
        XCTAssertTrue(try ControlKeyChord.parse("command+shift+n").flags.contains(.maskCommand))
        XCTAssertThrowsError(try ControlKeyChord.parse("commnad+n"))
        XCTAssertThrowsError(try ControlKeyChord.parse("madeup"))
    }

    func testSemanticClickDoesNotSubstitutePressForCaretOrContainerInteraction() {
        for role in ["AXTextField", "AXTextArea", "AXWebArea", "AXGroup", "AXWindow", "AXUnknown"] {
            XCTAssertFalse(ControlClickSemantics.supportsEquivalentPress(role: role))
        }
        for role in ["AXButton", "AXMenuItem", "AXCheckBox", "AXLink"] {
            XCTAssertTrue(ControlClickSemantics.supportsEquivalentPress(role: role))
        }
    }

    func testMissingAndTruncatedTextCannotMasqueradeAsEmptyEditableEvidence() {
        var budget = 4
        XCTAssertNil(ControlTextEvidence.retain(nil, budget: &budget))
        XCTAssertEqual(ControlTextEvidence.retain("", budget: &budget), "")
        XCTAssertNil(ControlTextEvidence.retain("large", budget: &budget))
        XCTAssertEqual(budget, 4)
        XCTAssertEqual(ControlTextEvidence.retain("😀", budget: &budget), "😀")
        XCTAssertEqual(budget, 0)
        XCTAssertNil(ControlTextEvidence.retain("a", budget: &budget))
    }

    func testEmittedInputIsReleasedAfterCancellationAndUndispatchedInputIsNotReleased() throws {
        let lease = ControlLease(runID: UUID(), policy: .init())
        var emitted: [String] = []
        XCTAssertThrowsError(try ControlInputSequence.emit(press: { emitted.append("down"); lease.revoke() }, release: { emitted.append("up") }) {
            try lease.check(mutation: true)
            emitted.append("remaining input")
        })
        XCTAssertEqual(emitted, ["down", "up"])
        emitted = []
        XCTAssertThrowsError(try ControlInputSequence.emit(press: { try lease.check(mutation: true); emitted.append("down") }, release: { emitted.append("up") }) {})
        XCTAssertTrue(emitted.isEmpty)
    }

    func testClipboardOwnershipRejectsCopyBetweenPayloadWriteAndCountSampling() throws {
        let saved = [["public.utf8-plain-text": Data("before".utf8)]]
        let newer = [["public.utf8-plain-text": Data("newer user copy".utf8)]]
        let board = TestControlClipboard(items: saved)
        board.copyDuringSuccess = newer
        let loan = try ControlClipboardLoan.begin(text: "paste", html: nil, access: board)
        XCTAssertEqual(board.changeCount, loan.writtenChangeCount)
        loan.restore(access: board)
        XCTAssertEqual(board.items, newer)
    }

    func testRuntimeMetadataStaysOutOfVisibleUserHistory() throws {
        let runtime = ComputerControlResources.metadataPrefix + "{\"sessionFile\":\"/private/session\",\"foregroundAllowed\":true}"
        let row = CodexTimelineProjection.item(.object(["id": .string("u"), "type": .string("userMessage"), "content": .array([
            .object(["type": .string("text"), "text": .string("Create a note")]),
            .object(["type": .string("text"), "text": .string(runtime)])])]), turnID: "t")
        XCTAssertEqual(row?.text, "Create a note")
        XCTAssertEqual(row?.controlForegroundAllowed, true)
    }
}

@MainActor private final class TestControlClipboard: ControlClipboardAccess {
    var items: [[String: Data]]
    var changeCount = 0
    var failNext = false
    var copyDuringFailure: [[String: Data]]?
    var copyDuringSuccess: [[String: Data]]?
    init(items: [[String: Data]]) { self.items = items }
    func read() throws -> [[String: Data]] { items }
    func write(_ items: [[String: Data]]) -> Bool {
        changeCount += 1
        if failNext { failNext = false; self.items = copyDuringFailure ?? []; return false }
        self.items = items
        if let copyDuringSuccess { self.items = copyDuringSuccess; changeCount += 1; self.copyDuringSuccess = nil }
        return true
    }
}

@MainActor
final class ControlWindowIdentityTests: XCTestCase {
    private func target() -> ControlWindowTarget {
        .init(reference: UUID(), processID: 42, processLaunchedAt: Date(timeIntervalSince1970: 100),
              bundleID: "fixture.app", application: "Fixture", title: "Same title", bounds: CGRect(x: 240, y: 84, width: 740, height: 668), captureTarget: nil)
    }
    func testExactWindowLookupFindsOffSpaceWindowAndNeverSubstitutesSibling() {
        let selected: [String: Any] = [kCGWindowNumber as String: UInt32(52), kCGWindowOwnerPID as String: Int32(42)]
        let sibling: [String: Any] = [kCGWindowNumber as String: UInt32(51), kCGWindowOwnerPID as String: Int32(42)]
        var calls: [CGWindowListOption] = []
        let found = NativeWindowCapture.exactWindow(52) { options, _ in
            calls.append(options); return options.contains(.optionIncludingWindow) ? [sibling] : [sibling, selected]
        }
        XCTAssertEqual(found?[kCGWindowNumber as String] as? UInt32, 52)
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls.last!.contains(.excludeDesktopElements))
        XCTAssertNil(NativeWindowCapture.exactWindow(99) { _, _ in [sibling, selected] })
        calls = []
        XCTAssertNotNil(NativeWindowCapture.exactWindow(52) { options, _ in calls.append(options); return [selected] })
        XCTAssertEqual(calls.count, 1)
    }
    func testSemanticIdentityDoesNotRequireQuartzWindowOrGeometry() throws {
        let target = target(), element = AXUIElementCreateApplication(42)
        let reads = ControlWindowRegistry.WindowReads(process: { _ in true }, windows: { _ in [element] },
            attributes: { _ in (kAXWindowRole, target.title, target.bounds) })
        XCTAssertNil(target.windowID)
        XCTAssertNoThrow(try ControlWindowRegistry.validate(target, element: element, reads: reads))
        let data = NativeComputerControl.targetValue(target)
        XCTAssertEqual(data["windowID"], .null)
        XCTAssertEqual(data["windowRef"].text, target.reference.uuidString)
        XCTAssertEqual(data["captureMapping"].text, "unavailable")
    }
    func testSameTitleAndBoundsCannotSubstituteAnotherRetainedWindow() throws {
        let target = target(), element = AXUIElementCreateApplication(42), sibling = AXUIElementCreateApplication(43)
        let reads = ControlWindowRegistry.WindowReads(process: { _ in true }, windows: { _ in [sibling] },
            attributes: { _ in (kAXWindowRole, target.title, target.bounds) })
        XCTAssertThrowsError(try ControlWindowRegistry.validate(target, element: element, reads: reads))
    }
    func testClosedRelaunchedMovedAndRetitledWindowsAreRefused() throws {
        let target = target(), element = AXUIElementCreateApplication(42)
        var reads = ControlWindowRegistry.WindowReads(process: { _ in true }, windows: { _ in [element] },
            attributes: { _ in (kAXWindowRole, target.title, target.bounds) })
        reads.process = { _ in false }
        XCTAssertThrowsError(try ControlWindowRegistry.validate(target, element: element, reads: reads))
        reads.process = { _ in true }; reads.windows = { _ in [] }
        XCTAssertThrowsError(try ControlWindowRegistry.validate(target, element: element, reads: reads))
        reads.windows = { _ in [element] }
        reads.attributes = { _ in (kAXWindowRole, target.title, target.bounds.offsetBy(dx: 1, dy: 0)) }
        XCTAssertThrowsError(try ControlWindowRegistry.validate(target, element: element, reads: reads))
        reads.attributes = { _ in (kAXWindowRole, "Different", target.bounds) }
        XCTAssertThrowsError(try ControlWindowRegistry.validate(target, element: element, reads: reads))
        var generationChecks = 0
        reads.attributes = { _ in (kAXWindowRole, target.title, target.bounds) }
        reads.process = { _ in generationChecks += 1; return generationChecks == 1 }
        XCTAssertThrowsError(try ControlWindowRegistry.validate(target, element: element, reads: reads))
        XCTAssertEqual(generationChecks, 2)
    }
    func testExactIdentityDoesNotAuthorizeTransformedThumbnailCapture() throws {
        let native = target()
        let surface = SceneTarget(processID: native.processID, processLaunchedAt: native.processLaunchedAt, bundleID: native.bundleID,
            application: native.application, windowID: 52, title: native.title, bounds: CGRect(x: -139, y: 315, width: 123, height: 111))
        let mapped = ControlWindowTarget(reference: native.reference, processID: native.processID, processLaunchedAt: native.processLaunchedAt,
            bundleID: native.bundleID, application: native.application, title: native.title, bounds: native.bounds, captureTarget: surface)
        XCTAssertEqual(mapped.windowID, 52)
        XCTAssertFalse(mapped.captureGeometryAligned)
        XCTAssertThrowsError(try mapped.requireCaptureTarget()) { XCTAssertEqual(($0 as? ControlFailure)?.code, "transformed_window_surface") }
        XCTAssertThrowsError(try native.requireCaptureTarget()) { XCTAssertEqual(($0 as? ControlFailure)?.code, "capture_mapping_unavailable") }
        let fullSurface = SceneTarget(processID: native.processID, processLaunchedAt: native.processLaunchedAt, bundleID: native.bundleID,
            application: native.application, windowID: 52, title: native.title, bounds: native.bounds)
        let full = ControlWindowTarget(reference: native.reference, processID: native.processID, processLaunchedAt: native.processLaunchedAt,
            bundleID: native.bundleID, application: native.application, title: native.title, bounds: native.bounds, captureTarget: fullSurface)
        XCTAssertEqual(try full.requireCaptureTarget(), fullSurface)
    }
    func testUnknownTextIsNotEmptyWithoutExplicitZeroCharacterEvidence() {
        XCTAssertNil(ControlTextEvidence.fullValue(nil, characterCount: nil))
        XCTAssertNil(ControlTextEvidence.fullValue(nil, characterCount: NSNumber(value: 2)))
        XCTAssertNil(ControlTextEvidence.fullValue(nil, characterCount: kCFBooleanFalse))
        XCTAssertNil(ControlTextEvidence.fullValue(NSNumber(value: 7), characterCount: NSNumber(value: 0)))
        XCTAssertEqual(ControlTextEvidence.fullValue(nil, characterCount: NSNumber(value: 0)), "")
        XCTAssertEqual(ControlTextEvidence.fullValue("text" as CFString, characterCount: nil), "text")
        XCTAssertEqual(ControlTextEvidence.fullValue(NSAttributedString(string: "rich 🧭"), characterCount: nil), "rich 🧭")
    }
    func testInventedAndOtherRunWindowReferencesNeverReachAX() throws {
        let registry = ControlWindowRegistry(), lease = ControlLease(runID: UUID(), policy: .init())
        XCTAssertThrowsError(try registry.resolve(.object(["windowRef": .string(UUID().uuidString)]), lease: lease)) {
            XCTAssertEqual(($0 as? ControlFailure)?.code, "target_required")
        }
        XCTAssertThrowsError(try registry.resolve(.object(["pid": .integer(42), "windowID": .integer(1)]), lease: lease))
        XCTAssertFalse(lease.policy.experimentalWindowIdentity)
        XCTAssertFalse(lease.policy.experimentalRouting)
    }
}
