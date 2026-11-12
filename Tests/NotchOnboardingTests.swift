import XCTest
import SwiftUI
@testable import MacVoiceCompanion

@MainActor
final class NotchOnboardingTests: XCTestCase {
    func testResumeWithoutSavingProofOrBypassingSignIn() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = NotchOnboarding(defaults)
        first.show(); first.move(); first.move(skip: true); first.move()
        XCTAssertEqual(first.step, .think)
        first.proof = "private account fixture"; first.move()
        let stale = first.token
        first.hide()
        XCTAssertFalse(first.valid(stale))
        let resumed = NotchOnboarding(defaults)
        resumed.show()
        XCTAssertEqual(resumed.step, .speak)
        XCTAssertNil(resumed.proof)
        XCTAssertFalse(String(decoding: try XCTUnwrap(defaults.data(forKey: NotchOnboarding.key)), as: UTF8.self).contains("private"))
        resumed.move(skip: true)
        XCTAssertEqual(resumed.checkpoint.skipped, [.speak, .hear])
        resumed.move(); XCTAssertEqual(resumed.step, .see)
        resumed.move(skip: true); resumed.move(skip: true)
        resumed.move(); XCTAssertEqual(resumed.step, .keys)
        resumed.proof = "answer"; resumed.move(); resumed.move()
        XCTAssertTrue(NotchOnboarding(defaults).checkpoint.finished)
    }

    func testInterruptedPreparationCanRecoverAtLastStep() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = SetupCheckpoint(step: .awake, open: [.think, .see], skipped: [.hear, .touch])
        defaults.set(try JSONEncoder().encode(saved), forKey: NotchOnboarding.key)
        let model = NotchOnboarding(defaults)
        model.show()
        XCTAssertNotNil(model.voiceError)
        model.move()
        XCTAssertFalse(model.checkpoint.finished)
        model.skipVoice(); model.move()
        XCTAssertTrue(model.checkpoint.finished)
        XCTAssertTrue(model.checkpoint.skipped.contains(.speak))
        XCTAssertFalse(model.checkpoint.open.contains(.speak))
    }

    func testNativeCardsFitSharedSurface() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = CodexAccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        for step in SetupStep.allCases {
            let checkpoint = SetupCheckpoint(step: step, open: [.think, .speak])
            defaults.set(try JSONEncoder().encode(checkpoint), forKey: NotchOnboarding.key)
            let model = NotchOnboarding(defaults)
            model.show()
            let card = NotchSetupCard(setup: model, account: account, primary: {}, skip: {}, close: {}, observe: {},
                                      typeQuestion: { _ in }, focusEditor: {}, switchAccount: {})
            let host = NSHostingView(rootView: card.background(Color.black))
            let size = host.fittingSize
            XCTAssertEqual(size.width, 448)
            XCTAssertEqual(size.height, 280)
            host.frame.size = size
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let image = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = "Oko-setup-" + step.rawValue
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testReadinessRequiresBothReadyMessageAndSuccessfulExit() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for (json, code, expected) in [("{\"ready\":true}", 0, true), ("{\"ready\":false}", 0, false), ("{\"ready\":true}", 1, false)] {
            try "#!/bin/sh\necho '\(json)'\nexit \(code)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            do { try await SetupVoiceModels.prepare(file, key: "ready"); XCTAssertTrue(expected) }
            catch { XCTAssertFalse(expected, error.localizedDescription) }
        }
    }
}
