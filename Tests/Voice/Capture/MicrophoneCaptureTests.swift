import AVFoundation
import XCTest
@testable import Oko

@MainActor
final class MicrophoneCaptureTests: XCTestCase {
    func testFirstSubBatchAudioConfirmsCaptureOnceWithoutPublishingHealthBatch() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var ready = 0, batches = 0
        try await recorder.start(sessionID: id) { event in
            if case .captureStarted(let count) = event { XCTAssertGreaterThan(count, 0); ready += 1 }
            if case .frames = event { batches += 1 }
        }
        engine.feed(frames: 320, amplitude: 0)
        await wait { ready == 1 }
        XCTAssertEqual(batches, 0)
        engine.feed(frames: 320, amplitude: 0)
        _ = await engine.worker?.capturedFrameCount()
        await Task.yield()
        XCTAssertEqual(ready, 1)
        recorder.abort(sessionID: id)
    }

    func testNativeDuckingOwnershipEndsBeforeTranscriptionFinalization() async throws {
        let engine = CaptureTestEngine()
        var events: [(UUID, Bool)] = []
        let recorder = MicrophoneCapture(engine: engine, onNativeCapture: { events.append(($0, $1)) }, permission: { _ in true })
        let id = UUID()
        try await recorder.start(sessionID: id) { _ in }
        XCTAssertEqual(events.filter(\.1).map(\.0), [id])
        recorder.halt(sessionID: id)
        XCTAssertFalse(engine.isOpen)
        XCTAssertEqual(events.last?.0, id); XCTAssertEqual(events.last?.1, false)
        _ = await recorder.stop(sessionID: id)
        XCTAssertEqual(events.filter(\.1).count, 1)
    }
    func testCaptureRetainsAudioBeyondTwoMinutesUntilExplicitStop() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var failures = [MicrophoneError]()
        try await recorder.start(sessionID: id) { event in
            if case .failure(let error) = event { failures.append(error) }
        }
        let worker = try XCTUnwrap(engine.worker)
        // Feed production conversion/accumulation without opening real hardware
        // or waiting two minutes. Drain each batch to avoid testing backpressure.
        for second in 1...125 {
            engine.feed(frames: 16_000)
            let frames = await worker.capturedFrameCount()
            XCTAssertEqual(frames, second * 16_000)
        }
        XCTAssertTrue(engine.isRunning)
        XCTAssertTrue(failures.isEmpty)
        recorder.halt(sessionID: id)
        XCTAssertFalse(engine.isOpen)
        let result = await recorder.stop(sessionID: id)
        let clip = try XCTUnwrap(result)
        XCTAssertEqual(clip.duration, 125, accuracy: 0.01)
        XCTAssertEqual(clip.frameCount, 125 * 16_000)
        XCTAssertTrue(clip.isUsable)
        let next = UUID()
        try await recorder.start(sessionID: next) { _ in }
        recorder.abort(sessionID: next)
        XCTAssertFalse(engine.isOpen)
    }

    func testStartupFailureReleasesDuckingIdentity() async {
        let engine = CaptureTestEngine()
        engine.startFailure = .startFailed
        var events: [(UUID, Bool)] = []
        let recorder = MicrophoneCapture(engine: engine, onNativeCapture: { events.append(($0, $1)) }, permission: { _ in true })
        let id = UUID()
        do { try await recorder.start(sessionID: id) { _ in }; XCTFail("Expected failure") } catch {}
        XCTAssertEqual(events.first?.0, id); XCTAssertEqual(events.first?.1, true)
        XCTAssertEqual(events.last?.1, false)
    }
    func testAlreadyCancelledTaskNeverRequestsPermissionOrClaimsNativeInput() async throws {
        let engine = CaptureTestEngine()
        var permissionCalls = 0
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in
            permissionCalls += 1
            return true
        })
        let obsolete = Task {
            do {
                try await recorder.start(sessionID: UUID()) { _ in XCTFail("Old audio") }
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        obsolete.cancel()
        let cancelled = await obsolete.value
        XCTAssertTrue(cancelled)
        XCTAssertEqual(permissionCalls, 0)
        XCTAssertEqual(engine.opens, 0)
        let current = UUID()
        try await recorder.start(sessionID: current) { _ in }
        XCTAssertEqual(permissionCalls, 1)
        XCTAssertTrue(engine.isRunning)
        recorder.abort(sessionID: current)
    }

    func testIdleNativeDiagnosticsNeverOpenInput() {
        let engine = NativeMicrophoneAudioEngine()
        for _ in 0..<3 {
            let snapshot = engine.diagnostics()
            XCTAssertNil(snapshot.inputHardware)
            XCTAssertNil(snapshot.inputTap)
            XCTAssertFalse(snapshot.running)
        }
        XCTAssertFalse(engine.isOpen)
    }

    func testHardwareRateWinsOverStaleClientRateInBothIncidentDirections() async throws {
        for (hardware, staleClient) in [(44_100.0, 16_000.0), (16_000.0, 48_000.0)] {
            let engine = CaptureTestEngine()
            engine.inputFormat = format(rate: hardware)
            engine.cachedClientFormat = format(rate: staleClient)
            let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
            let id = UUID()
            try await recorder.start(sessionID: id) { _ in }
            XCTAssertEqual(engine.installedFormats.last?.sampleRate, hardware)
            engine.feed(frames: Int(hardware * 0.4))
            recorder.halt(sessionID: id)
            XCTAssertFalse(engine.isOpen, "Release must dispose native input before finalization")
            let clip = await recorder.stop(sessionID: id)
            XCTAssertEqual(try XCTUnwrap(clip).duration, 0.4, accuracy: 0.01)
            XCTAssertEqual(engine.disposals, 1)
        }
    }

    func testTapFailureDisposesInputAndNextPressCanStart() async throws {
        let engine = CaptureTestEngine()
        engine.tapFailure = MicrophoneError.interrupted
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        do {
            try await recorder.start(sessionID: UUID()) { _ in XCTFail("No audio on rejected tap") }
            XCTFail("Expected tap failure")
        } catch { XCTAssertEqual(error as? MicrophoneError, .interrupted) }
        XCTAssertFalse(engine.isOpen)
        XCTAssertFalse(engine.hasTap)
        XCTAssertNil(engine.configuration)
        XCTAssertEqual(engine.starts, 0)
        engine.tapFailure = nil
        let next = UUID()
        try await recorder.start(sessionID: next) { _ in }
        XCTAssertEqual(engine.opens, 2)
        recorder.abort(sessionID: next)
        XCTAssertEqual(engine.disposals, 2)
    }

    func testStartFailureAfterTapInstallationAlsoDisposesInput() async {
        let engine = CaptureTestEngine()
        engine.startFailure = .startFailed
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        do {
            try await recorder.start(sessionID: UUID()) { _ in }
            XCTFail("Expected startup failure")
        } catch { XCTAssertEqual(error as? MicrophoneError, .startFailed) }
        XCTAssertFalse(engine.hasTap)
        XCTAssertFalse(engine.isOpen)
        XCTAssertEqual(engine.disposals, 1)
    }

    func testAbortPendingPermissionWithoutTaskCancellationCannotOpenOldInput() async throws {
        let engine = CaptureTestEngine()
        var permissionWaiter: CheckedContinuation<Bool, Never>?
        var permissionCalls = 0
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in
            permissionCalls += 1
            if permissionCalls > 1 { return true }
            return await withCheckedContinuation { permissionWaiter = $0 }
        })
        let old = UUID()
        let oldStart = Task {
            do {
                try await recorder.start(sessionID: old) { _ in XCTFail("Old audio") }
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        await wait { permissionWaiter != nil }
        recorder.abort(sessionID: old)
        let current = UUID()
        try await recorder.start(sessionID: current) { _ in }
        permissionWaiter?.resume(returning: true)
        let cancelled = await oldStart.value
        XCTAssertTrue(cancelled)
        XCTAssertEqual(engine.opens, 1)
        XCTAssertEqual(engine.disposals, 0)
        XCTAssertTrue(engine.isRunning)
        recorder.abort(sessionID: current)
    }

    func testReleaseDuringBluetoothSettlingCannotTouchRepressedSession() async throws {
        let engine = CaptureTestEngine()
        engine.defaultInput = AudioDeviceDiagnostic(id: 17, transport: .bluetooth,
                                                    sampleRate: 16_000, alive: true)
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let old = UUID()
        let oldStart = Task {
            do {
                try await recorder.start(sessionID: old) { _ in XCTFail("Old audio") }
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        await wait { engine.isOpen }
        XCTAssertEqual(engine.starts, 0)
        let oldCallback = try XCTUnwrap(engine.configuration)
        recorder.abort(sessionID: old)
        XCTAssertFalse(engine.isOpen)
        engine.defaultInput = nil
        engine.inputFormat = format(rate: 48_000)
        let current = UUID()
        try await recorder.start(sessionID: current) { _ in }
        oldCallback()
        let cancelled = await oldStart.value
        XCTAssertTrue(cancelled)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.disposals, 1)
        XCTAssertEqual(engine.installedFormats.count, 1)
        XCTAssertEqual(engine.installedFormats.last?.sampleRate, 48_000)
        recorder.abort(sessionID: current)
    }

    func testRouteChangingDuringBluetoothStartupUsesLatestHardwareWithoutConcurrentRecovery() async throws {
        let engine = CaptureTestEngine()
        engine.defaultInput = AudioDeviceDiagnostic(id: 17, transport: .bluetooth,
                                                    sampleRate: 16_000, alive: true)
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var recoveries = 0
        let starting = Task {
            try await recorder.start(sessionID: id) { event in
                if case .recovering = event { recoveries += 1 }
            }
        }
        await wait { engine.isOpen }
        XCTAssertFalse(engine.hasTap)
        engine.inputFormat = format(rate: 48_000)
        engine.defaultInput = AudioDeviceDiagnostic(id: 18, transport: .bluetooth,
                                                    sampleRate: 48_000, alive: true)
        engine.configuration?()
        try await starting.value
        XCTAssertEqual(engine.installedFormats.last?.sampleRate, 48_000)
        XCTAssertEqual(engine.starts, 1)
        XCTAssertEqual(recoveries, 0)
        recorder.abort(sessionID: id)
    }

    func testInvalidHardwareFormatTimesOutAndReleasesNativeInput() async {
        let engine = CaptureTestEngine()
        engine.inputFormat = nil
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        do {
            try await recorder.start(sessionID: UUID()) { _ in }
            XCTFail("Invalid input must not become ready")
        } catch { XCTAssertEqual(error as? MicrophoneError, .unavailable) }
        XCTAssertEqual(engine.starts, 0)
        XCTAssertFalse(engine.isOpen)
        XCTAssertEqual(engine.disposals, 1)
    }

    private func format(rate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                      channels: 1, interleaved: false)!
    }

    func testRapidRepressRejectsOldStopFramesAndConfigurationCallback() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("capture-trace-\(UUID())")
        let store = InteractionTraceStore(writer: TraceFileWriter(directory: directory))
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let oldTrace = store.begin(conversationID: UUID(), provider: "gemini", trigger: .shortcut)
        recorder.attachTrace(oldTrace)
        let old = UUID()
        var oldEvents = 0
        try await recorder.start(sessionID: old) { _ in oldEvents += 1 }
        let oldCallback = try XCTUnwrap(engine.configuration)
        let oldWorker = try XCTUnwrap(engine.worker)
        recorder.halt(sessionID: old)
        XCTAssertFalse(engine.isRunning)
        XCTAssertFalse(engine.hasTap)
        recorder.abort(sessionID: old)

        let current = UUID()
        let newTrace = store.begin(conversationID: oldTrace.conversationID, provider: "gemini", trigger: .shortcut)
        recorder.attachTrace(newTrace)
        var frames = 0
        try await recorder.start(sessionID: current) { event in
            if case .frames = event { frames += 1 }
        }
        oldCallback()
        recorder.halt(sessionID: old)
        recorder.abort(sessionID: old)
        let obsolete = await recorder.stop(sessionID: old)
        XCTAssertNil(obsolete)
        engine.feed(frames: 3_200, worker: oldWorker)
        engine.feed(frames: 3_200)
        await wait { frames > 0 }
        XCTAssertEqual(oldEvents, 0)
        XCTAssertTrue(engine.isRunning)
        XCTAssertTrue(engine.hasTap)
        XCTAssertEqual(engine.starts, 2)
        XCTAssertEqual(engine.stops, 1)
        XCTAssertTrue(store.records(for: oldTrace.id).contains { $0.event == .microphoneConfigurationIgnored })
        XCTAssertFalse(store.records(for: newTrace.id).contains { $0.event == .microphoneConfigurationIgnored })
        XCTAssertEqual(store.records(for: oldTrace.id).last { $0.event == .microphoneEngineStopped }?.audio?.stopReason,
                       .release)
        recorder.abort(sessionID: current)
        await store.flush()
    }

    func testRunningEngineWithUnchangedFormatSurvivesStartupNotification() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var frames = 0
        var recovering = 0
        try await recorder.start(sessionID: id) { event in
            if case .frames = event { frames += 1 }
            if case .recovering = event { recovering += 1 }
        }
        engine.configuration?()
        engine.feed(frames: 3_200)
        await wait { frames > 0 }
        XCTAssertEqual(engine.starts, 1)
        XCTAssertEqual(engine.stops, 0)
        XCTAssertEqual(recovering, 0)
        let clip = await recorder.stop(sessionID: id)
        XCTAssertEqual(clip?.frameCount, 3_200)
    }

    func testStoppedEngineBeforeFirstFramesRestartsSameHardwareOwner() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var frames = 0
        try await recorder.start(sessionID: id) { event in
            if case .frames = event { frames += 1 }
        }
        engine.isRunning = false
        engine.configuration?()
        await wait { engine.starts == 2 }
        XCTAssertEqual(engine.stops, 1)
        engine.feed(frames: 3_200)
        await wait { frames > 0 }
        let clip = await recorder.stop(sessionID: id)
        XCTAssertEqual(clip?.frameCount, 3_200)
        XCTAssertEqual(engine.maximumTaps, 1)
    }

    func testChangedInputFormatReconfiguresConverterBeforeFramesResume() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var frames = 0
        try await recorder.start(sessionID: id) { event in
            if case .frames = event { frames += 1 }
        }
        engine.inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                          channels: 2, interleaved: false)!
        engine.configuration?()
        await wait { engine.starts == 2 }
        engine.feed(frames: 9_600)
        engine.feed(frames: 9_600)
        await wait { frames > 0 }
        let stopped = await recorder.stop(sessionID: id)
        let clip = try XCTUnwrap(stopped)
        XCTAssertEqual(clip.duration, 0.4, accuracy: 0.01)
        XCTAssertEqual(engine.maximumTaps, 1)
    }

    func testInterruptionAfterFramesCannotSilentlyJoinRecordingAcrossGap() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var frames = 0
        var failed = false
        try await recorder.start(sessionID: id) { event in
            if case .frames = event { frames += 1 }
            if case .failure(.interrupted) = event {
                failed = true
                recorder.abort(sessionID: id)
            }
        }
        engine.feed(frames: 3_200)
        await wait { frames > 0 }
        engine.isRunning = false
        engine.configuration?()
        XCTAssertTrue(failed)
        XCTAssertFalse(engine.hasTap)
        XCTAssertEqual(engine.starts, 1)
        let clip = await recorder.stop(sessionID: id)
        XCTAssertNil(clip)
    }

    func testSubBatchSamplesAlsoPreventJoiningAcrossRecoveryGap() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var frameEvents = 0
        var failed = false
        try await recorder.start(sessionID: id) { event in
            if case .frames = event { frameEvents += 1 }
            if case .failure(.interrupted) = event {
                failed = true
                recorder.abort(sessionID: id)
            }
        }
        engine.feed(frames: 320)
        let count = await engine.worker?.capturedFrameCount()
        XCTAssertEqual(count, 320)
        XCTAssertEqual(frameEvents, 0)
        engine.isRunning = false
        engine.configuration?()
        await wait { failed }
        XCTAssertEqual(engine.starts, 1)
        XCTAssertFalse(engine.hasTap)
    }

    func testReleaseDuringRecoveryCannotRestartOrStopNextSession() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let old = UUID()
        try await recorder.start(sessionID: old) { _ in }
        let oldCallback = try XCTUnwrap(engine.configuration)
        engine.isRunning = false
        engine.configuration?()
        await wait { engine.stops == 1 }
        recorder.halt(sessionID: old)
        _ = await recorder.stop(sessionID: old)
        XCTAssertFalse(engine.isOpen)
        let stopsBeforeRepress = engine.stops
        let disposalsBeforeRepress = engine.disposals
        let current = UUID()
        try await recorder.start(sessionID: current) { _ in }
        oldCallback()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(engine.starts, 2)
        XCTAssertEqual(engine.stops, stopsBeforeRepress, "Old recovery must not stop new input")
        XCTAssertEqual(engine.disposals, disposalsBeforeRepress, "Old recovery must not dispose new input")
        XCTAssertEqual(engine.opens, 2)
        XCTAssertTrue(engine.isRunning)
        XCTAssertTrue(engine.hasTap)
        recorder.abort(sessionID: current)
    }

    func testResampledSubBatchAlsoPreventsJoiningAcrossGap() async throws {
        let engine = CaptureTestEngine()
        engine.inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                          channels: 1, interleaved: false)!
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var failed = false
        try await recorder.start(sessionID: id) { event in
            if case .failure(.interrupted) = event {
                failed = true
                recorder.abort(sessionID: id)
            }
        }
        engine.feed(frames: 1_440)
        let worker = try XCTUnwrap(engine.worker)
        let publishedSamples = await worker.capturedFrameCount()
        XCTAssertLessThan(publishedSamples, 3_200, "Audio has not reached the UI's frame-publishing threshold")
        engine.isRunning = false
        engine.configuration?()
        await wait { failed }
        XCTAssertEqual(engine.starts, 1)
        XCTAssertFalse(engine.hasTap)
    }

    func testRepeatedStartupReconfigurationsExhaustBoundedRecovery() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var failures = 0
        try await recorder.start(sessionID: id) { event in
            if case .failure(.interrupted) = event {
                failures += 1
                recorder.abort(sessionID: id)
            }
        }
        for starts in 2...3 {
            engine.isRunning = false
            engine.configuration?()
            await wait { engine.starts == starts }
        }
        engine.isRunning = false
        engine.configuration?()
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(engine.starts, 3)
        XCTAssertFalse(engine.hasTap)
    }

    func testDeniedPermissionNeverOpensHardware() async {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in false })
        do {
            try await recorder.start(sessionID: UUID()) { _ in }
            XCTFail("Expected permission denial")
        } catch { XCTAssertEqual(error as? MicrophoneError, .denied) }
        XCTAssertEqual(engine.starts, 0)
        XCTAssertFalse(engine.hasTap)
    }

    func testInputDeviceSelectorPrefersBuiltInOverBluetoothAndFallsBackInClamshell() {
        let sonyBT = AudioInputDeviceDescriptor(id: 10, transport: .bluetooth, isAlive: true, hasInputChannels: true)
        let builtIn = AudioInputDeviceDescriptor(id: 20, transport: .builtIn, isAlive: true, hasInputChannels: true)
        let usbMic = AudioInputDeviceDescriptor(id: 30, transport: .usb, isAlive: true, hasInputChannels: true)

        // Wearing Sony Bluetooth headphones with MacBook lid open -> pick built-in mic to stay in A2DP.
        XCTAssertEqual(
            AudioInputDeviceSelector.selectInputDevice(
                policy: .preferNonBluetooth,
                defaultInput: sonyBT,
                available: [sonyBT, builtIn]
            ),
            builtIn.id
        )
        // Explicit USB mic already set as system default -> preserve it.
        XCTAssertEqual(
            AudioInputDeviceSelector.selectInputDevice(
                policy: .preferNonBluetooth,
                defaultInput: usbMic,
                available: [sonyBT, builtIn, usbMic]
            ),
            usbMic.id
        )
        // Clamshell mode with lid closed: Apple Silicon / T2 keeps built-in mic `isAlive == true`
        // while hardware-muting it, so the selector must exclude `.builtIn` and fall back to
        // Bluetooth (or USB if connected).
        XCTAssertEqual(
            AudioInputDeviceSelector.selectInputDevice(
                policy: .preferNonBluetooth,
                defaultInput: sonyBT,
                available: [sonyBT, builtIn],
                isClamshellClosed: true
            ),
            sonyBT.id
        )
        XCTAssertEqual(
            AudioInputDeviceSelector.selectInputDevice(
                policy: .preferNonBluetooth,
                defaultInput: sonyBT,
                available: [sonyBT, builtIn, usbMic],
                isClamshellClosed: true
            ),
            usbMic.id
        )
        XCTAssertEqual(
            AudioInputDeviceSelector.selectInputDevice(
                policy: .preferNonBluetooth,
                defaultInput: builtIn,
                available: [builtIn, sonyBT],
                isClamshellClosed: true
            ),
            sonyBT.id
        )
        // Future live/walk-away policy -> follow Bluetooth default directly.
        XCTAssertEqual(
            AudioInputDeviceSelector.selectInputDevice(
                policy: .systemDefault,
                defaultInput: sonyBT,
                available: [sonyBT, builtIn]
            ),
            sonyBT.id
        )
    }

    func testBluetoothOutputWithBuiltInInputSkipsBluetoothSettleDelay() async throws {
        let engine = CaptureTestEngine()
        engine.defaultInput = AudioDeviceDiagnostic(id: 20, transport: .builtIn, sampleRate: 48_000, alive: true)
        engine.defaultOutput = AudioDeviceDiagnostic(id: 10, transport: .bluetooth, sampleRate: 48_000, alive: true)
        let capture = MicrophoneCapture(engine: engine, permission: { _ in true })
        let sessionID = UUID()
        let clock = ContinuousClock()
        let start = clock.now
        try await capture.start(sessionID: sessionID) { _ in }
        let elapsed = start.duration(to: clock.now)
        capture.abort(sessionID: sessionID)
        XCTAssertLessThan(elapsed, .milliseconds(150),
                          "Built-in input with Bluetooth A2DP output must not wait for the 250 ms Bluetooth HFP settle window")
    }

    func testTheLoudnessPassedOnIsFromBeforeTheBoost() async throws {
        let engine = CaptureTestEngine()
        let recorder = MicrophoneCapture(engine: engine, permission: { _ in true })
        let id = UUID()
        var shown = [Float](), levels = [Float](), seconds = 0.0
        try await recorder.start(sessionID: id) { event in
            guard case .frames(let duration, let rms, _, _, let measured) = event else { return }
            shown.append(rms); levels += measured ?? []; seconds = duration
        }
        for _ in 0..<20 {
            engine.feed(frames: 1_600, amplitude: 0.01) // -40 dBFS
            _ = await engine.worker?.capturedFrameCount()
        }
        await wait { seconds >= 1.9 }
        XCTAssertGreaterThan(shown.last ?? 0, 0.05, "Boosted for the words and the display")
        XCTAssertEqual(levels.count, Int((seconds / 0.02).rounded()), "One for each 20 ms that was passed on")
        XCTAssertTrue(levels.allSatisfy { abs($0 - (-40 - MicrophoneScale.plainExcess)) < 0.5 }, "\(levels)")
        recorder.abort(sessionID: id)
    }

    func testSoftGainNormalizerLiftsQuietBluetoothSpeechWithoutBoostingSilence() {
        var normalizer = AudioInputGainNormalizer()
        // 1. Quiet room noise below -52 dBFS stays untouched.
        var silence = [Float](repeating: 0.0005, count: 1_600)
        let silenceRMS = silence.withUnsafeMutableBufferPointer { buf in
            normalizer.process(buf, rawRMS: 0.0005)
        }
        XCTAssertEqual(silenceRMS, 0.0005, accuracy: 0.0001)
        XCTAssertEqual(normalizer.currentGain, 1.0, accuracy: 0.001)

        // 2. Quiet Sony HFP speech (~ -32 dBFS, rms ~ 0.025) is lifted toward healthy STT level.
        var postRMS: Float = 0
        for _ in 0..<12 {
            var quietSpeech = (0..<1_600).map { i in Float(sin(Double(i) * 0.1)) * 0.035 }
            let rawRMS = Float(sqrt(quietSpeech.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(quietSpeech.count)))
            postRMS = quietSpeech.withUnsafeMutableBufferPointer { buf in
                normalizer.process(buf, rawRMS: rawRMS)
            }
        }
        XCTAssertGreaterThan(postRMS, 0.08, "Quiet HFP speech should be lifted into healthy STT range")
        XCTAssertLessThanOrEqual(normalizer.currentGain, AudioInputGainNormalizer.maxGain)

        // 3. Sudden loud transient is soft-limited and never hard-clips beyond +-1.0.
        var loud = [Float](repeating: 0.7, count: 1_600)
        _ = loud.withUnsafeMutableBufferPointer { buf in
            normalizer.process(buf, rawRMS: 0.7)
        }
        XCTAssertTrue(loud.allSatisfy { abs($0) <= 1.0 })
    }

    private func wait(_ condition: @escaping @MainActor () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<150 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}

@MainActor
private final class CaptureTestEngine: MicrophoneAudioEngine {
    var inputFormat: AVAudioFormat? = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                   channels: 1, interleaved: false)!
    var cachedClientFormat: AVAudioFormat?
    var clientFormat: AVAudioFormat? { cachedClientFormat ?? inputFormat }
    var isOpen = false
    var isRunning = false
    var configuration: (@MainActor @Sendable () -> Void)?
    var worker: AudioSampleWorker?
    var hasTap = false
    var starts = 0
    var stops = 0
    var maximumTaps = 0
    var opens = 0
    var disposals = 0
    var installedFormats = [AVAudioFormat]()
    var tapFailure: MicrophoneError?
    var startFailure: MicrophoneError?
    var defaultInput: AudioDeviceDiagnostic?
    var defaultOutput: AudioDeviceDiagnostic?

    func open() { XCTAssertFalse(isOpen); isOpen = true; opens += 1 }
    func dispose() { XCTAssertFalse(hasTap); isOpen = false; disposals += 1 }
    func installTap(format: AVAudioFormat, worker: AudioSampleWorker) throws {
        if let tapFailure { throw tapFailure }
        XCTAssertFalse(hasTap, "A prior tap must be removed before installing another")
        XCTAssertTrue(inputFormat?.isEqual(format) == true, "Tap must match hardware, not stale client state")
        installedFormats.append(format)
        cachedClientFormat = format
        hasTap = true
        maximumTaps = max(maximumTaps, 1)
        self.worker = worker
    }
    func removeTap() { hasTap = false; worker = nil }
    func start() throws {
        starts += 1
        if let startFailure { throw startFailure }
        isRunning = true
    }
    func stop() { stops += 1; isRunning = false }
    func observeConfiguration(_ handler: (@MainActor @Sendable () -> Void)?) { configuration = handler }
    func diagnostics() -> AudioEngineDiagnostic {
        AudioEngineDiagnostic(running: isRunning,
                              inputHardware: isOpen ? inputFormat.map(AudioFormatDiagnostic.init) : nil,
                              inputTap: isOpen ? clientFormat.map(AudioFormatDiagnostic.init) : nil,
                              defaultInput: defaultInput, defaultOutput: defaultOutput)
    }
    func feed(frames: Int, worker: AudioSampleWorker? = nil, amplitude: Float = 0.3) {
        let inputFormat = inputFormat!
        let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<Int(inputFormat.channelCount) {
            for index in 0..<frames { buffer.floatChannelData![channel][index] = amplitude }
        }
        (worker ?? self.worker)?.enqueue(buffer)
    }
}
