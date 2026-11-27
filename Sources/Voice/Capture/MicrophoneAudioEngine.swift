import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import IOKit

/// Controls how native capture selects a CoreAudio input device when Bluetooth
/// headphones are connected. Preferring a built-in or wired microphone keeps
/// Bluetooth headsets in high-quality A2DP listening mode and avoids HFP/SCO
/// radio negotiation latency on every push-to-talk press.
enum AudioInputDevicePolicy: Sendable, Equatable {
    case preferNonBluetooth
    case systemDefault
}

struct AudioInputDeviceDescriptor: Equatable, Sendable {
    let id: AudioDeviceID
    let transport: AudioDeviceDiagnostic.Transport
    let isAlive: Bool
    let hasInputChannels: Bool
}

enum AudioInputDeviceSelector {
    /// Pure device selection policy:
    /// 1. `.systemDefault` -> follow macOS default input (e.g., future live/walk-away mode).
    /// 2. `.preferNonBluetooth`:
    ///    - When the MacBook lid is closed (`isClamshellClosed == true`), exclude `.builtIn`
    ///      inputs because Apple Silicon / T2 hardware-mutes the internal mic while still
    ///      reporting `isAlive == true` and `hasInputChannels == true`.
    ///    - Keep system default if usable (alive, has input channels, not Bluetooth, and not
    ///      a lid-muted built-in mic).
    ///    - Otherwise prefer an alive built-in microphone (when lid is open), then USB, then
    ///      any other non-Bluetooth input.
    ///    - Fall back to the Bluetooth default (or any non-built-in input in clamshell mode)
    ///      only when no usable non-Bluetooth input exists.
    static func selectInputDevice(
        policy: AudioInputDevicePolicy,
        defaultInput: AudioInputDeviceDescriptor?,
        available: [AudioInputDeviceDescriptor],
        isClamshellClosed: Bool = false
    ) -> AudioDeviceID? {
        guard policy == .preferNonBluetooth else { return defaultInput?.id }
        let isBuiltInMuted = { (descriptor: AudioInputDeviceDescriptor) -> Bool in
            isClamshellClosed && descriptor.transport == .builtIn
        }
        if let defaultInput, defaultInput.isAlive, defaultInput.hasInputChannels,
           defaultInput.transport != .bluetooth, !isBuiltInMuted(defaultInput) {
            return defaultInput.id
        }
        let usableNonBluetooth = available.filter {
            $0.isAlive && $0.hasInputChannels && $0.transport != .bluetooth && !isBuiltInMuted($0)
        }
        if let builtIn = usableNonBluetooth.first(where: { $0.transport == .builtIn }) {
            return builtIn.id
        }
        if let usb = usableNonBluetooth.first(where: { $0.transport == .usb }) {
            return usb.id
        }
        if let other = usableNonBluetooth.first {
            return other.id
        }
        if isClamshellClosed, let defaultInput, defaultInput.transport == .builtIn,
           let externalFallback = available.first(where: {
               $0.isAlive && $0.hasInputChannels && $0.transport != .builtIn
           }) {
            return externalFallback.id
        }
        return defaultInput?.id
    }

    static func resolvePreferredInputDevice(policy: AudioInputDevicePolicy) -> AudioDeviceID? {
        let available = enumerateInputDevices()
        let defaultID = AudioDeviceDiagnostic.defaultDevice(input: true)?.id
        let defaultDescriptor = defaultID.flatMap { id in available.first(where: { $0.id == id }) }
        return selectInputDevice(
            policy: policy,
            defaultInput: defaultDescriptor,
            available: available,
            isClamshellClosed: isClamshellClosed()
        )
    }

    /// Queries IOKit `IOPMrootDomain` for `AppleClamshellState`. Returns `false` on desktop
    /// Macs or if the property cannot be read.
    static func isClamshellClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else { return false }
        return (property as? Bool) == true
    }

    private static func enumerateInputDevices() -> [AudioInputDeviceDescriptor] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize
        ) == noErr, dataSize > 0 else { return [] }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(kAudioObjectUnknown), count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceIDs
        ) == noErr else { return [] }

        return deviceIDs.compactMap { id in
            guard let diag = AudioDeviceDiagnostic.device(id: id) else { return nil }
            return AudioInputDeviceDescriptor(
                id: id,
                transport: diag.transport ?? .other,
                isAlive: diag.alive ?? true,
                hasInputChannels: inputChannelCount(for: id) > 0
            )
        }
    }

    private static func inputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
              dataSize >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, raw) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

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
    private let inputPolicy: AudioInputDevicePolicy
    private var engine: AVAudioEngine?
    private var inputNode: AVAudioInputNode?
    private var boundInputDeviceID: AudioDeviceID?
    nonisolated(unsafe) private var notificationToken: NSObjectProtocol?

    init(inputPolicy: AudioInputDevicePolicy = .preferNonBluetooth) {
        self.inputPolicy = inputPolicy
    }

    var inputFormat: AVAudioFormat? { inputNode?.inputFormat(forBus: 0) }
    var clientFormat: AVAudioFormat? { inputNode?.outputFormat(forBus: 0) }
    var isOpen: Bool { engine != nil }
    var isRunning: Bool { engine?.isRunning ?? false }

    func open() {
        guard engine == nil else { return }
        var next = AVAudioEngine()
        var node = next.inputNode
        boundInputDeviceID = nil
        if let preferredID = AudioInputDeviceSelector.resolvePreferredInputDevice(policy: inputPolicy),
           let audioUnit = node.audioUnit {
            let currentID = AudioDeviceID(node.auAudioUnit.deviceID)
            if preferredID == currentID {
                boundInputDeviceID = preferredID
            } else {
                // Uninitialize the AUHAL before switching its hardware device so CoreAudio
                // updates the input node's sample-rate graph (e.g., 16 kHz BT -> 48 kHz Built-in).
                _ = AudioUnitUninitialize(audioUnit)
                var deviceID = preferredID
                let setStatus = AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &deviceID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                let initStatus = AudioUnitInitialize(audioUnit)
                let hardwareFormat = node.inputFormat(forBus: 0)
                let expectedRate = AudioDeviceDiagnostic.device(id: preferredID)?.sampleRate
                let rateMatches = expectedRate.map { abs(hardwareFormat.sampleRate - $0) < 1.0 } ?? true
                if setStatus == noErr, initStatus == noErr,
                   hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0,
                   rateMatches {
                    boundInputDeviceID = preferredID
                } else {
                    // Do not keep a partially reconfigured AUHAL; fall back cleanly to a fresh engine.
                    next = AVAudioEngine()
                    node = next.inputNode
                }
            }
        }
        engine = next
        inputNode = node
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
        boundInputDeviceID = nil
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
        let activeInput = boundInputDeviceID.flatMap(AudioDeviceDiagnostic.device(id:))
            ?? AudioDeviceDiagnostic.defaultDevice(input: true)
        return AudioEngineDiagnostic(
            running: isRunning,
            inputHardware: inputFormat.map(AudioFormatDiagnostic.init),
            inputTap: clientFormat.map(AudioFormatDiagnostic.init),
            defaultInput: activeInput,
            defaultOutput: AudioDeviceDiagnostic.defaultDevice(input: false)
        )
    }

    deinit {
        if let notificationToken { NotificationCenter.default.removeObserver(notificationToken) }
    }
}
