import CryptoKit
import Foundation
import XCTest
import SwiftUI
import ScreenCaptureKit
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
        setup.show(); setup.prepareVoice()
        await gate.waitUntilStarted()
        setup.cancelVoicePreparation(); setup.move()
        XCTAssertEqual(setup.step, .speak); XCTAssertFalse(setup.isReady)
        await gate.release(); await setup.waitForVoicePreparationToStop()
        XCTAssertTrue(setup.voicePaused); XCTAssertNotNil(setup.voiceProgress); XCTAssertNil(setup.voiceError)
        XCTAssertFalse(setup.prerequisites.voice)
        setup.prepareVoice(); await setup.waitForVoicePreparationToStop()
        XCTAssertTrue(setup.prerequisites.voice)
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

    /// Explicit visual acceptance: capture this process's own fixture window.
    /// No desktop capture, TCC changes, installed models or audio devices.
    func testCaptureNativeSetupShell() async throws {
        guard let path = ProcessInfo.processInfo.environment["OKO_SETUP_CAPTURE"] else {
            throw XCTSkip("Set OKO_SETUP_CAPTURE for native setup visual acceptance")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let topBandHeight = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : screen.frame.maxY - screen.visibleFrame.maxY
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixture = try ModelFixture()
        defer { fixture.remove() }
        let suite = "SetupVisual." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(SetupCheckpoint(step: .speak)), forKey: NotchOnboarding.key)
        let gate = VoiceDownloadGate(root: fixture.root, pauseOnce: true)
        let model = NotchOnboarding(defaults, voicePaths: fixture.paths,
            voiceInstaller: VoiceModelInstaller(paths: fixture.paths, fetch: { try await gate.fetch($0, progress: $1) }),
            readPrerequisites: {
                var ready = SetupPrerequisites.readyFixture
                ready.voice = (try? fixture.paths.manifest().packs.allSatisfy { fixture.paths.isInstalled($0) }) == true
                return ready
            })
        let account = CodexAccountStore(read: { throw CancellationError() }, login: { throw CancellationError() }, logout: {})
        let controller = IslandController(eventSource: SetupVisualSource()) { _ in }
        controller.start(observeDesktop: false)
        controller.dispatch(.interaction(.displayChanged(.physicalNotch)))
        model.show()
        controller.presentOnboarding(AnyView(NotchSetupCard(setup: model, account: account,
            primary: {}, observe: {}, switchAccount: {})), quit: {})
        model.onVoiceChange = { [weak controller, weak model] in controller?.updateOnboardingDownload(model?.voiceDownload) }
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let surface = NotchSurface(controller: controller)
        defer { surface.stop(); controller.stop(); model.hide() }
        model.prepareVoice(); await gate.waitUntilStarted()
        for _ in 0..<4 { await Task.yield() }
        await surface.display(controller.state, on: screen)
        let window = try XCTUnwrap(NSApplication.shared.windows.first { !existing.contains($0.windowNumber) && $0.isVisible })
        func capture(_ name: String) async throws {
            await surface.display(controller.state, on: screen)
            try await Task.sleep(for: .milliseconds(800))
            // AppKit cacheDisplay can retain the preceding SwiftUI animation
            // state. Capture the compositor without forcing a redraw instead.
            let content = try await SCShareableContent.currentProcess
            let ownWindow = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
            let configuration = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            configuration.width = Int(window.frame.width * scale)
            configuration.height = Int(window.frame.height * scale)
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            let rendered = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: ownWindow),
                                                                    configuration: configuration)
            let bitmap = NSBitmapImageRep(cgImage: rendered)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent(name + ".png"))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            if let visible = surface.visibleFrame {
                if controller.state.presentation == .compact {
                    XCTAssertEqual(visible.height, topBandHeight + IslandLiveActivityProgress.compactExtension, accuracy: 1)
                }
                else { XCTAssertGreaterThan(visible.height, 200) }
                let local = CGRect(x: visible.minX - window.frame.minX - 8, y: window.frame.maxY - visible.maxY - 8,
                                   width: visible.width + 16, height: visible.height + 16)
                let crop = local.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
                    .intersection(CGRect(x: 0, y: 0, width: rendered.width, height: rendered.height))
                let cropped = NSBitmapImageRep(cgImage: try XCTUnwrap(rendered.cropping(to: crop)))
                try XCTUnwrap(cropped.representation(using: .png, properties: [:]))
                    .write(to: output.appendingPathComponent(name + "-crop.png"))
            }
            if name == "download-ready" || name == "download-tucked-full" {
                let visible = try XCTUnwrap(surface.visibleFrame)
                let bottom = window.frame.maxY - visible.minY
                let origin = visible.minX - window.frame.minX
                func isColored(x: Int, y: Int) -> Bool {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return max(color.redComponent, color.greenComponent, color.blueComponent) -
                        min(color.redComponent, color.greenComponent, color.blueComponent) > 0.08
                }
                let x = Int((origin + visible.width / 2) * scale)
                let colored = (0..<bitmap.pixelsHigh).filter { isColored(x: x, y: $0) }
                let last = try XCTUnwrap(colored.last, "The progress light must be visible")
                XCTAssertEqual(colored.count, Int((IslandLiveActivityProgress.lineHeight * scale).rounded()), accuracy: 1)
                XCTAssertEqual(CGFloat(last + 1) / scale, bottom, accuracy: 1 / scale,
                               "The line touches the shell's bottom in both sizes")
                if controller.state.presentation == .compact {
                    XCTAssertGreaterThanOrEqual(CGFloat(try XCTUnwrap(colored.first)) / scale, topBandHeight,
                                                "The whole stroke belongs below the camera band")
                }
                if name == "download-tucked-full" {
                    let y = Int((bottom - IslandLiveActivityProgress.lineHeight / 2) * scale)
                    let span = (0..<bitmap.pixelsWide).filter { (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.98 }
                    let left = try XCTUnwrap(span.first), right = try XCTUnwrap(span.last)
                    XCTAssertTrue((left...right).allSatisfy { isColored(x: $0, y: y) },
                                  "The straight fill crosses under the camera to both masked corners")
                    // The gradient can change hue, but the color should not
                    // darken in the last few opaque pixels at either corner.
                    func brightness(_ x: Int) throws -> CGFloat {
                        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        return max(color.redComponent, color.greenComponent, color.blueComponent)
                    }
                    let inset = Int(8 * scale)
                    XCTAssertGreaterThanOrEqual(try brightness(left + 1), try brightness(left + inset) - 0.1)
                    XCTAssertGreaterThanOrEqual(try brightness(right - 1), try brightness(right - inset) - 0.1)
                }
                let aboveLine = Int((bottom - IslandLiveActivityProgress.lineHeight - 2) * scale)
                let left = Int(origin * scale), right = Int((origin + visible.width) * scale)
                XCTAssertFalse((left..<right).contains { isColored(x: $0, y: aboveLine) },
                               "Progress stays horizontal and cannot climb the corners")
            }
            XCTAssertFalse(window.isKeyWindow)
        }
        controller.updateOnboardingDownload(.init(phase: .downloading, fraction: 0, detail: "Downloading voice"))
        try await capture("download-initial")
        controller.updateOnboardingDownload(model.voiceDownload)
        controller.dispatch(.interaction(.pointerEntered))
        try await capture("download-open")
        let deadline = try XCTUnwrap(controller.state.setupToken)
        controller.dispatch(.interaction(.setupTuckDeadlineReached(token: deadline)))
        XCTAssertEqual(controller.state.presentation, .details)
        try await capture("download-hover-held")
        controller.dispatch(.interaction(.pointerExited))
        let exit = try XCTUnwrap(controller.state.exitToken)
        controller.dispatch(.interaction(.hoverGraceDeadlineReached(token: exit)))
        try await capture("download-tucked")
        XCTAssertEqual(controller.state.presentation, .compact)
        // Freeze a full fill while tucked to inspect both curve endpoints.
        // The real readiness event will reopen the setup card below.
        controller.updateOnboardingDownload(.init(phase: .downloading, fraction: 1, detail: "Downloading voice"))
        try await capture("download-tucked-full")
        controller.updateOnboardingDownload(model.voiceDownload)
        controller.dispatch(.interaction(.pointerEntered))
        controller.dispatch(.interaction(.hoverDwellDeadlineReached(token: try XCTUnwrap(controller.state.dwellToken))))
        try await capture("download-hover-open")
        model.cancelVoicePreparation(); await gate.release(); await model.waitForVoicePreparationToStop()
        try await capture("download-paused")
        XCTAssertEqual(controller.state.presentation, .details)
        model.prepareVoice(); await model.waitForVoicePreparationToStop()
        try await capture("download-ready")
        XCTAssertEqual(controller.state.presentation, .details)
        // The notchless fallback uses the same light/cross and setup card.
        controller.dispatch(.interaction(.displayChanged(.notchless)))
        let floating = NSHostingView(rootView: FloatingEventView(controller: controller))
        floating.frame.size = floating.fittingSize; floating.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(floating.bitmapImageRepForCachingDisplay(in: floating.bounds))
        floating.cacheDisplay(in: floating.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent("download-ready-floating.png"))
    }
}

private struct SetupVisualSource: IslandAgentEventSource {
    func makeEvents() -> AsyncStream<IslandAgentEvent> { AsyncStream { $0.finish() } }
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
