import CryptoKit
import Foundation
import XCTest
import SwiftUI
import IslandCore
@testable import IslandUI
@testable import Oko

enum VoiceModelTestPaths {
    static var bundled: VoiceModelPaths {
        let installed = VoiceModelPaths.bundled
        guard let root = ProcessInfo.processInfo.environment["OKO_TEST_VOICE_MODELS"] else { return installed }
        return .init(manifestURL: installed.manifestURL, helpers: installed.helpers,
                     models: URL(fileURLWithPath: root, isDirectory: true))
    }
}

@MainActor
final class VoiceModelInstallerTests: XCTestCase {
    func testBadBytesAreNotInstalledAndRetryReusesVerifiedPack() async throws {
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let fetcher = ModelFetchFixture([Data("listen".utf8), Data("bad!!".utf8), Data("speak".utf8)], root: fixture.root)
        let installer = VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) })

        do {
            try await installer.prepare { _ in }
            XCTFail("Hash mismatch must fail setup")
        } catch { XCTAssertEqual(error as? VoiceModelError, .integrity) }
        XCTAssertThrowsError(try fixture.paths.invocation(for: .parakeet), "Both downloads precede worker readiness checks")
        XCTAssertThrowsError(try fixture.paths.invocation(for: .phonon))

        try await installer.prepare { _ in }
        XCTAssertNoThrow(try fixture.paths.invocation(for: .phonon))
        let requests = await fetcher.requests
        XCTAssertEqual(requests.map(\.lastPathComponent), ["model", "model", "model"])
        XCTAssertEqual(requests.filter { $0.path.contains("/listen/") }.count, 1)
        XCTAssertTrue(requests.allSatisfy { $0.path.contains("/resolve/" + fixture.revision + "/") })
    }

    func testRepairDownloadsOnlyTheDamagedFile() async throws {
        let fixture = try ModelFixture(extraParakeetFile: true)
        defer { fixture.remove() }
        let fetcher = ModelFetchFixture([Data("listen".utf8), Data("vocab".utf8),
            Data("speak".utf8), Data("listen".utf8)], root: fixture.root)
        let installer = VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) })
        try await installer.prepare { _ in }
        let pack = try XCTUnwrap(fixture.paths.manifest().packs.first)
        try Data("wrong!".utf8).write(to: fixture.paths.directory(for: pack).appendingPathComponent("model"))
        try await installer.prepare { _ in }
        let requests = await fetcher.requests
        XCTAssertEqual(requests.map(\.lastPathComponent), ["model", "vocab", "model", "model"])
        XCTAssertNoThrow(try fixture.paths.invocation(for: .parakeet))
    }

    func testFailedWorkerCheckLeavesNoReceiptAndRetryUsesDownloadedFiles() async throws {
        let fixture = try ModelFixture(phononExit: 1)
        defer { fixture.remove() }
        let fetcher = ModelFetchFixture([Data("listen".utf8), Data("speak".utf8)], root: fixture.root)
        let installer = VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) })
        do {
            try await installer.prepare { _ in }
            XCTFail("A worker that exits unsuccessfully cannot enable speech")
        } catch { XCTAssertEqual(error as? VoiceModelError, .couldNotLoad(.phonon)) }
        XCTAssertThrowsError(try fixture.paths.invocation(for: .phonon))
        try fixture.writeHelper(.phonon, script: "test \"$2\" = default && test \"$3\" = --check")
        try await installer.prepare { _ in }
        XCTAssertNoThrow(try fixture.paths.invocation(for: .phonon))
        let requests = await fetcher.requests
        XCTAssertEqual(requests.count, 2)
    }

    func testCancelDuringFetchCannotMarkPackReady() async throws {
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let gate = VoiceDownloadGate(root: fixture.root)
        let installer = VoiceModelInstaller(paths: fixture.paths, fetch: { try await gate.fetch($0, progress: $1) })
        let job = Task { try await installer.prepare { _ in } }
        await gate.waitUntilStarted()
        job.cancel()
        await gate.release()
        do {
            try await job.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertThrowsError(try fixture.paths.invocation(for: .parakeet))
        let fetcher = ModelFetchFixture([Data("listen".utf8), Data("speak".utf8)], root: fixture.root)
        try await VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) }).prepare { _ in }
        XCTAssertNoThrow(try fixture.paths.invocation(for: .parakeet))
    }

    func testSetupCancelAndRetryCannotSkipOrPublishLateDownloadSuccess() async throws {
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let gate = VoiceDownloadGate(root: fixture.root, pauseOnce: true)
        let installer = VoiceModelInstaller(paths: fixture.paths, fetch: { try await gate.fetch($0, progress: $1) })
        let suite = "SetupDownload." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .speak)), forKey: NotchOnboarding.key)
        let setup = NotchOnboarding(defaults, voicePaths: fixture.paths, voiceInstaller: installer, readPrerequisites: {
            var ready = SetupPrerequisites.readyFixture
            ready.voice = (try? fixture.paths.manifest().packs.allSatisfy { fixture.paths.isInstalled($0) }) == true
            return ready
        })
        XCTAssertNil(setup.wait(awaitingLogin: false), "Nothing waits before setup is shown")
        setup.show(); setup.prepareVoice()
        await gate.waitUntilStarted()
        XCTAssertEqual(setup.wait(awaitingLogin: false)?.kind, .voiceSetup, "The card folds into the notch while the voice downloads")
        setup.cancelVoicePreparation(); setup.move()
        XCTAssertNil(setup.wait(awaitingLogin: false), "Paused: the card asks to resume")
        XCTAssertEqual(setup.step, .speak); XCTAssertFalse(setup.isReady)
        await gate.release(); await setup.waitForVoicePreparationToStop()
        XCTAssertTrue(setup.voicePaused); XCTAssertNotNil(setup.voiceProgress); XCTAssertNil(setup.voiceError)
        XCTAssertFalse(setup.prerequisites.voice)
        setup.prepareVoice(); await setup.waitForVoicePreparationToStop()
        XCTAssertTrue(setup.prerequisites.voice)
        XCTAssertNil(setup.wait(awaitingLogin: false), "Ready: the card opens with its confirmation")
        XCTAssertEqual(setup.step, .speak, "Download completion does not skip its confirmation")
        setup.move(); XCTAssertEqual(setup.step, .hear)
    }

    func testCancellingOneStartupDoesNotGiveItsLeaseToTheNextRecording() async throws {
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let listen = Data("listen".utf8), speak = Data("speak".utf8)
        let fetcher = ModelFetchFixture([listen, speak], root: fixture.root)
        try await VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) }).prepare { _ in }
        try fixture.writeHelper(.parakeet, script: """
        /bin/sleep 0.3
        echo '{"ready":true}'
        while IFS= read -r line; do :; done
        """)
        let runtime = ParakeetWorkerRuntime(paths: fixture.paths)
        let obsolete = UUID()
        let start = Task { try await runtime.acquire(session: obsolete) }
        for _ in 0..<50 {
            if await runtime.runningPID() != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let oldPID = await runtime.runningPID()
        XCTAssertNotNil(oldPID)
        start.cancel()
        let current = UUID()
        try await runtime.acquire(session: current)
        do { try await start.value; XCTFail("Cancelled startup granted a lease") }
        catch is CancellationError {}
        await runtime.release(obsolete, keepWarm: false)
        let newPID = await runtime.runningPID()
        XCTAssertNotNil(newPID, "A stale release must not stop the current worker")
        await runtime.release(current, keepWarm: false)
        let stoppedPID = await runtime.runningPID()
        XCTAssertNil(stoppedPID)
    }

    func testARecordingSurvivesATranscriberThatDiesOrGetsStuck() async throws {
        for failure in ["exit 1", ":"] {
            let fixture = try ModelFixture()
            defer { fixture.remove() }
            let fetcher = ModelFetchFixture([Data("listen".utf8), Data("speak".utf8)], root: fixture.root)
            try await VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) }).prepare { _ in }
            let seen = fixture.root.appendingPathComponent("seen").path
            // The first worker fails at its first reading; the one after it answers.
            try fixture.writeHelper(.parakeet, script: """
            echo '{"ready":true}'
            while IFS= read -r line; do
              if [ -e '\(seen)' ]; then
                id=$(printf '%s' "$line" | /usr/bin/sed -E 's/.*"id":"([^"]*)".*/\\1/')
                printf '{"id":"%s","text":"Play a song."}\\n' "$id"
              else
                : > '\(seen)'
                \(failure)
              fi
            done
            """)
            let runtime = ParakeetWorkerRuntime(paths: fixture.paths, patience: { _ in 0.3 })
            let channel = try await ParakeetTranscriber(runtime: runtime).connect(sessionID: UUID(), onEvent: { _ in })
            let first = await runtime.runningPID()
            try await channel.sendPCM(Data(count: 3_200))
            async let soFar = channel.transcriptSoFar(in: 0..<0.05)
            let result = try await channel.finish()
            XCTAssertEqual(result, .transcript("Play a song."), failure)
            _ = try? await soFar
            let second = await runtime.runningPID()
            XCTAssertNotNil(second)
            XCTAssertNotEqual(first, second)

            // A later recording owns the transcriber: a reading that failed before it cannot take it back.
            let current = UUID()
            try await runtime.acquire(session: current)
            do { try await runtime.replaceWorker(for: UUID()); XCTFail("Took the transcriber from another recording") }
            catch is CancellationError {}
            let kept = await runtime.runningPID()
            XCTAssertEqual(kept, second)
            await runtime.shutdown()
        }
    }

    func testOnlyThePersonsPartOfARecordingIsReadAndOnlyOnce() async throws {
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let fetcher = ModelFetchFixture([Data("listen".utf8), Data("speak".utf8)], root: fixture.root)
        try await VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) }).prepare { _ in }
        // Answers with how many readings it has done and how long the audio is.
        try fixture.writeHelper(.parakeet, script: """
        echo '{"ready":true}'
        readings=0
        while IFS= read -r line; do
          readings=$((readings + 1))
          id=$(printf '%s' "$line" | /usr/bin/sed -E 's/.*"id":"([^"]*)".*/\\1/')
          file=$(printf '%s' "$line" | /usr/bin/sed -E 's/.*"path":"([^"]*)".*/\\1/; s/\\\\//g')
          printf '{"id":"%s","text":"%s: %s bytes"}\\n' "$id" "$readings" "$(($(/usr/bin/stat -f %z "$file") - 44))"
        done
        """)
        let runtime = ParakeetWorkerRuntime(paths: fixture.paths)
        for (part, expected) in [(0.1..<0.2, "1: 3200 bytes"), (nil, "3: 16000 bytes")] as [(Range<TimeInterval>?, String)] {
            let channel = try await ParakeetTranscriber(runtime: runtime).connect(sessionID: UUID(), onEvent: { _ in })
            try await channel.sendPCM(Data(count: 16_000))
            _ = try await channel.transcriptSoFar(in: 0.1..<0.2)
            let result = try await channel.finish(part)
            XCTAssertEqual(result, .transcript(expected))
        }
        await runtime.shutdown()
    }

    func testQuitRelaunchResumesButExplicitPauseStaysPaused() async throws {
        for (paused, checkpoint) in [(false, SetupStep.speak), (true, .speak), (false, .hear)] {
            let fixture = try ModelFixture()
            defer { fixture.remove() }
            let suite = "SetupRelaunch." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: checkpoint)), forKey: NotchOnboarding.key)
            let prerequisites: @MainActor () -> SetupPrerequisites = {
                var ready = SetupPrerequisites.readyFixture
                ready.voice = (try? fixture.paths.manifest().packs.allSatisfy { fixture.paths.isInstalled($0) }) == true
                return ready
            }
            let gate = VoiceDownloadGate(root: fixture.root)
            let old = NotchOnboarding(defaults, voicePaths: fixture.paths,
                voiceInstaller: VoiceModelInstaller(paths: fixture.paths, fetch: { try await gate.fetch($0, progress: $1) }),
                readPrerequisites: prerequisites)
            old.show(); old.prepareVoice(); await gate.waitUntilStarted()
            if paused { old.cancelVoicePreparation() }
            old.hide(); await gate.release(); await old.waitForVoicePreparationToStop()
            let fetcher = ModelFetchFixture([Data("listen".utf8), Data("speak".utf8)], root: fixture.root)
            let restored = NotchOnboarding(defaults, voicePaths: fixture.paths,
                voiceInstaller: VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) }),
                readPrerequisites: prerequisites)
            restored.show()
            if paused {
                XCTAssertTrue(restored.voicePaused); XCTAssertFalse(restored.voicePreparing)
                let untouched = await fetcher.requests
                XCTAssertTrue(untouched.isEmpty)
                restored.prepareVoice()
            }
            await restored.waitForVoicePreparationToStop()
            XCTAssertTrue(restored.prerequisites.voice)
            XCTAssertEqual(restored.voiceProgress, checkpoint == .speak ? .ready : nil)
            XCTAssertEqual(restored.step, checkpoint)
        }
    }

    func testBothPacksShareOneProgressTotalBeforeAnyWorkerPreparation() async throws {
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let fetcher = ModelFetchFixture([Data("listen".utf8), Data("speak".utf8)], root: fixture.root)
        let log = ModelProgressLog()
        try await VoiceModelInstaller(paths: fixture.paths, fetch: { try await fetcher.fetch($0, progress: $1) })
            .prepare { log.append($0) }
        let reports = log.values
        let downloads = reports.compactMap { progress -> (Int64, Int64)? in
            if case .downloading(_, let bytes, let total) = progress { return (bytes, total) }
            return nil
        }
        XCTAssertEqual(Set(downloads.map { $0.1 }), [11])
        XCTAssertEqual(downloads.map { $0.0 }, downloads.map { $0.0 }.sorted())
        XCTAssertEqual(downloads.last?.0, 11)
        let warming = try XCTUnwrap(reports.firstIndex { if case .preparing = $0 { true } else { false } })
        XCTAssertFalse(reports[warming...].contains { if case .downloading = $0 { true } else { false } })
        XCTAssertEqual(reports.last, .ready)
    }

    func testProgressLightStartsAtTenPercentWithOneBottomStroke() throws {
        for (fraction, visibleFraction) in [(0.0, 0.10), (0.04, 0.10), (0.25, 0.25), (1.0, 1.0)] {
            let light = IslandSetupLight(download: .init(phase: .downloading, fraction: fraction, detail: "Downloading"))
                .frame(width: 300, height: 40).background(.black)
            let host = NSHostingView(rootView: light)
            host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsHigh) / host.bounds.height
            func isColored(x: Int, y: Int) -> Bool {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.08
            }
            let colored = (0..<bitmap.pixelsHigh).filter { isColored(x: Int(15 * scale), y: $0) }
            XCTAssertEqual(colored.count, Int((IslandLiveActivityProgress.lineHeight * scale).rounded()), accuracy: 1)
            let row = try XCTUnwrap(colored.last)
            XCTAssertEqual(row, bitmap.pixelsHigh - 1, "The light is flush to the bottom edge")
            let filled = (0..<bitmap.pixelsWide).filter { isColored(x: $0, y: row) }
            let end = try XCTUnwrap(filled.last) + 1
            let expectedEnd = Int((Double(bitmap.pixelsWide) * visibleFraction).rounded())
            XCTAssertEqual(end, expectedEnd, accuracy: 1)
            XCTAssertEqual(filled.count, expectedEnd, accuracy: 1, "There is no fade or inset along the fill")
            if fraction < 1 {
                for y in 0..<bitmap.pixelsHigh {
                    let color = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide - 10, y: y)?.usingColorSpace(.sRGB))
                    XCTAssertLessThan(max(color.redComponent, color.greenComponent, color.blueComponent), 0.02,
                                      "The unfilled edge has no separate track or boundary")
                }
            }
        }
    }

    func testSetupProgressPacerStartsAtTenGlidesToTwentyInTwoSecondsAndSmoothlyCatchesUp() {
        var pacer = IslandSetupProgressPacer(initialFraction: 0)
        XCTAssertEqual(pacer.displayed, 0.10, accuracy: 0.0001)

        // Even if the model jumps to 30% during the first 2 seconds, glide 10% -> 20% over 2s first.
        let dt = 1.0 / 60.0
        for _ in 0..<60 {
            pacer.advance(by: dt, actual: 0.30, phase: .downloading)
        }
        XCTAssertEqual(pacer.displayed, 0.15, accuracy: 0.005)

        for _ in 0..<60 {
            pacer.advance(by: dt, actual: 0.30, phase: .downloading)
        }
        XCTAssertEqual(pacer.displayed, 0.20, accuracy: 0.005)

        // After 2 seconds, catch up to 30% smoothly (never snapping in one frame).
        let beforeStep = pacer.displayed
        pacer.advance(by: dt, actual: 0.30, phase: .downloading)
        XCTAssertLessThan(pacer.displayed - beforeStep, 0.005, "Catch-up must glide smoothly, not snap")

        for _ in 0..<120 {
            pacer.advance(by: dt, actual: 0.30, phase: .downloading)
        }
        XCTAssertEqual(pacer.displayed, 0.30, accuracy: 0.005)

        // Monotonicity: lower actual values never move the bar backward.
        let peak = pacer.displayed
        pacer.advance(by: dt, actual: 0.15, phase: .downloading)
        XCTAssertEqual(pacer.displayed, peak, accuracy: 0.0001)

        // Completion glides cleanly to 100%.
        for _ in 0..<240 {
            pacer.advance(by: dt, actual: 1.0, phase: .ready)
        }
        XCTAssertEqual(pacer.displayed, 1.0, accuracy: 0.0001)
    }

}

private final class ModelProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [VoiceModelProgress] = []
    var values: [VoiceModelProgress] { lock.withLock { reports } }
    func append(_ progress: VoiceModelProgress) { lock.withLock { reports.append(progress) } }
}

private struct ModelFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("OkoVoiceTest-" + UUID().uuidString)
    let revision = String(repeating: "1", count: 40)
    var paths: VoiceModelPaths {
        .init(manifestURL: root.appendingPathComponent("manifest.json"),
              helpers: root.appendingPathComponent("Helpers"), models: root.appendingPathComponent("Models"))
    }

    init(phononExit: Int = 0, extraParakeetFile: Bool = false) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let packs = VoiceModel.allCases.map { model in
            let data = Data((model == .parakeet ? "listen" : "speak").utf8)
            let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            var assets = [VoiceModelManifest.Asset(path: "model", bytes: Int64(data.count), sha256: sha)]
            if extraParakeetFile, model == .parakeet {
                let vocab = Data("vocab".utf8)
                assets.append(.init(path: "vocab", bytes: Int64(vocab.count),
                    sha256: SHA256.hash(data: vocab).map { String(format: "%02x", $0) }.joined()))
            }
            return VoiceModelManifest.Pack(id: model, repository: model == .parakeet ? "Fixture/listen" : "Fixture/speak",
                revision: revision, subdirectory: nil, voice: model == .phonon ? "default" : nil, files: assets)
        }
        try JSONEncoder().encode(VoiceModelManifest(version: 1, packs: packs)).write(to: paths.manifestURL)
        try writeHelper(.parakeet, script: "test \"$2\" = --check")
        try writeHelper(.phonon, script: "exit \(phononExit)")
    }

    func writeHelper(_ model: VoiceModel, script: String) throws {
        let target = paths.helpers.appendingPathComponent("\(model.helper).app/Contents/MacOS/\(model.helper)")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + script + "\n").write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private actor ModelFetchFixture {
    private var responses: [Data]
    private let root: URL
    private(set) var requests: [URL] = []

    init(_ responses: [Data], root: URL) {
        self.responses = responses
        self.root = root
    }

    func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) throws -> URL {
        requests.append(url)
        guard !responses.isEmpty else { throw VoiceModelError.download }
        let data = responses.removeFirst()
        let file = root.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        progress(Int64(data.count))
        return file
    }
}

private actor VoiceDownloadGate {
    let root: URL
    private var started: CheckedContinuation<Void, Never>?
    private var pause: CheckedContinuation<Void, Never>?
    private let pauseOnce: Bool
    private var requests = 0

    init(root: URL, pauseOnce: Bool = false) { self.root = root; self.pauseOnce = pauseOnce }

    func waitUntilStarted() async {
        if pause == nil { await withCheckedContinuation { started = $0 } }
    }

    func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        progress(3)
        if requests == 0 || !pauseOnce { await withCheckedContinuation { pause = $0; started?.resume(); started = nil } }
        requests += 1
        let file = root.appendingPathComponent(UUID().uuidString)
        try Data((url.path.contains("/listen/") ? "listen" : "speak").utf8).write(to: file)
        return file
    }

    func release() { pause?.resume(); pause = nil }
}
