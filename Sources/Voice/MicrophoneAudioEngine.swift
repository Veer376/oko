import AVFoundation
import Foundation

/// The hardware boundary is replaceable so capture ordering can be tested
/// without opening a real microphone. The facade persists; native I/O is recording-scoped.
@MainActor
protocol MicrophoneAudioEngine: AnyObject {
    var inputFormat: AVAudioFormat? { get } // Hardware scope, never the cached client format.
    var clientFormat: AVAudioFormat? { get }
    var isOpen: Bool { get }
    var isRunning: Bool { get }
    func open()
    func installTap(format: AVAudioFormat, worker: AudioSampleWorker) throws
    func removeTap()
    func start() throws
    func stop()
    func dispose()
    func observeConfiguration(_ handler: (@MainActor @Sendable () -> Void)?)
    func diagnostics() -> AudioEngineDiagnostic
}

@MainActor
final class NativeMicrophoneAudioEngine: MicrophoneAudioEngine {
    private var engine: AVAudioEngine?
    private var inputNode: AVAudioInputNode?
    nonisolated(unsafe) private var notificationToken: NSObjectProtocol?

    var inputFormat: AVAudioFormat? { inputNode?.inputFormat(forBus: 0) }
    var clientFormat: AVAudioFormat? { inputNode?.outputFormat(forBus: 0) }
    var isOpen: Bool { engine != nil }
    var isRunning: Bool { engine?.isRunning ?? false }

    func open() {
        guard engine == nil else { return }
        let next = AVAudioEngine()
        engine = next
        inputNode = next.inputNode
    }

    func installTap(format: AVAudioFormat, worker: AudioSampleWorker) throws {
        guard let inputNode, inputFormat?.isEqual(format) == true else {
            throw MicrophoneError.interrupted
        }
        if #available(macOS 27.0, *) {
            try inputNode.installAudioTap(onBus: 0, bufferSize: 1024, format: format,
                                          tapProvider: AudioTapBridge.makeReadOnly(worker: worker))
        } else {
            // Legacy AVFAudio throws NSException, which Swift catch cannot intercept.
            try MicrophoneTapCompatibility.install(on: inputNode, format: format,
                                                   block: AudioTapBridge.make(worker: worker))
        }
    }
    func removeTap() { inputNode?.removeTap(onBus: 0) }
    func start() throws {
        guard let engine else { throw MicrophoneError.unavailable }
        engine.prepare()
        try engine.start()
    }
    func stop() { engine?.stop() }

    /// Called on MainActor after leaving AVFAudio notification callbacks.
    /// Stop flags alone do not establish idle microphone/profile release.
    func dispose() {
        observeConfiguration(nil)
        if let engine {
            engine.stop()
            if let inputNode { engine.disconnectNodeInput(inputNode) }
            engine.reset()
        }
        inputNode = nil
        engine = nil
    }

    func observeConfiguration(_ handler: (@MainActor @Sendable () -> Void)?) {
        if let notificationToken { NotificationCenter.default.removeObserver(notificationToken) }
        notificationToken = nil
        guard let handler, let engine else { return }
        notificationToken = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in
            // Never mutate/deallocate the engine inside AVFAudio's notification callback.
            Task { @MainActor in handler() }
        }
    }

    func diagnostics() -> AudioEngineDiagnostic {
        AudioEngineDiagnostic(
            running: isRunning,
            inputHardware: inputFormat.map(AudioFormatDiagnostic.init),
            inputTap: clientFormat.map(AudioFormatDiagnostic.init),
            defaultInput: AudioDeviceDiagnostic.defaultDevice(input: true),
            defaultOutput: AudioDeviceDiagnostic.defaultDevice(input: false)
        )
    }

    deinit {
        if let notificationToken { NotificationCenter.default.removeObserver(notificationToken) }
    }
}
