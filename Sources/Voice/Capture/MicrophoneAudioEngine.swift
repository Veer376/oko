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

/// Input-only CoreAudio AUHAL (`kAudioUnitSubType_HALOutput`) capture engine.
/// Disabling the output bus (Bus 0) and binding the preferred input `AudioDeviceID`
/// directly on Bus 1 before `AudioUnitInitialize` avoids `AVAudioEngine.inputNode`'s
/// macOS cross-rate stall (16 kHz BT default -> 48 kHz Built-in) and prevents macOS
/// from dropping Bluetooth headphones out of A2DP into low-bandwidth HFP/SCO mode.
///
/// `echoCancelled` opens Apple's voice-processing unit instead, which removes from the
/// microphone what this Mac is playing, Oko's own voice included, so the microphone can
/// stay open while Oko speaks. It needs the output device as its reference and nothing
/// rendered through it. Measured on 18 Dec 2026 (MacBook speakers at 25% volume, nobody
/// talking, a 7 s spoken sentence playing): the plain unit delivered the sentence at a
/// median of -37 dBFS; this one left the room's own level, with blips of at most -39 dBFS
/// that never lasted beyond 0.04 s above -50 dBFS. It takes about 0.2–0.3 s to start, and
/// while it is open macOS hands every other client of the microphone a quieter signal.
@MainActor
final class NativeMicrophoneAudioEngine: MicrophoneAudioEngine {
    private final class HALCaptureContext: @unchecked Sendable {
        let audioUnit: AudioUnit
        let format: AVAudioFormat
        let worker: AudioSampleWorker
        private let lock = NSLock()
        private var active = true

        init(audioUnit: AudioUnit, format: AVAudioFormat, worker: AudioSampleWorker) {
            self.audioUnit = audioUnit
            self.format = format
            self.worker = worker
        }

        var isActive: Bool {
            lock.withLock { active }
        }

        func invalidate() {
            lock.withLock { active = false }
        }
    }

    private final class ConfigListenerContext: @unchecked Sendable {
        private let lock = NSLock()
        private var onNotify: (@MainActor () -> Void)?

        init(onNotify: @escaping @MainActor () -> Void) {
            self.onNotify = onNotify
        }

        func invalidate() {
            lock.withLock { onNotify = nil }
        }

        func notify() {
            let handler = lock.withLock { onNotify }
            guard let handler else { return }
            Task { @MainActor in handler() }
        }
    }

    private nonisolated static let inputCallbackProc: AURenderCallback = {
        inRefCon, ioActionFlags, inTimeStamp, _, inNumberFrames, _ in
        let context = Unmanaged<HALCaptureContext>.fromOpaque(inRefCon).takeUnretainedValue()
        guard context.isActive, inNumberFrames > 0 else { return noErr }
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: context.format,
            frameCapacity: inNumberFrames
        ) else { return noErr }
        buffer.frameLength = inNumberFrames
        let status = AudioUnitRender(
            context.audioUnit,
            ioActionFlags,
            inTimeStamp,
            1,
            inNumberFrames,
            buffer.mutableAudioBufferList
        )
        if status == noErr, buffer.frameLength > 0 {
            context.worker.enqueue(buffer)
        }
        return noErr
    }

    private nonisolated static let configListenerProc: AudioObjectPropertyListenerProc = {
        _, _, _, clientData in
        guard let clientData else { return noErr }
        let context = Unmanaged<ConfigListenerContext>.fromOpaque(clientData).takeUnretainedValue()
        context.notify()
        return noErr
    }

    private let inputPolicy: AudioInputDevicePolicy
    private let echoCancelled: Bool
    // Written on MainActor, torn down in dispose() / nonisolated deinit after stopping I/O.
    nonisolated(unsafe) private var audioUnit: AudioUnit?
    nonisolated(unsafe) private var isInitialized = false
    nonisolated(unsafe) private var runningState = false
    private var activeFormat: AVAudioFormat?
    private var boundInputDeviceID: AudioDeviceID?
    nonisolated(unsafe) private var captureContext: HALCaptureContext?
    nonisolated(unsafe) private var configContext: ConfigListenerContext?
    nonisolated(unsafe) private var configClientData: UnsafeMutableRawPointer?
    nonisolated(unsafe) private var observedDeviceID: AudioDeviceID?

    init(inputPolicy: AudioInputDevicePolicy = .preferNonBluetooth, echoCancelled: Bool = false) {
        self.inputPolicy = inputPolicy
        self.echoCancelled = echoCancelled
    }

    var inputFormat: AVAudioFormat? { activeFormat }
    var clientFormat: AVAudioFormat? { activeFormat }
    var isOpen: Bool { audioUnit != nil }
    var isRunning: Bool { runningState }

    func open() {
        guard audioUnit == nil else { return }
        guard let targetID = AudioInputDeviceSelector.resolvePreferredInputDevice(policy: inputPolicy)
                ?? AudioDeviceDiagnostic.defaultDevice(input: true)?.id else {
            return
        }
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: echoCancelled ? kAudioUnitSubType_VoiceProcessingIO : kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else { return }
        var createdUnit: AudioUnit?
        guard AudioComponentInstanceNew(component, &createdUnit) == noErr,
              let unit = createdUnit else { return }

        var deviceID = targetID
        let setupOK = echoCancelled
            ? Self.bindEchoCancelledDevices(unit, input: targetID)
            : Self.bindInputOnlyDevice(unit, input: &deviceID)

        guard setupOK else {
            _ = AudioComponentInstanceDispose(unit)
            return
        }

        var hwASBD = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitGetProperty(
            unit, kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input, 1,
            &hwASBD, &asbdSize
        ) == noErr,
              hwASBD.mSampleRate > 0, hwASBD.mChannelsPerFrame > 0,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: hwASBD.mSampleRate,
                  // The voice unit reports its microphone array and reference channels
                  // on the hardware side; what it delivers is one cleaned channel.
                  channels: echoCancelled ? 1 : hwASBD.mChannelsPerFrame,
                  interleaved: false
              ) else {
            _ = AudioComponentInstanceDispose(unit)
            return
        }

        var clientASBD = format.streamDescription.pointee
        let clientSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitSetProperty(
            unit, kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output, 1,
            &clientASBD, clientSize
        ) == noErr,
            // The voice unit does not initialize unless its unused output side has a format too.
            !echoCancelled || AudioUnitSetProperty(
                unit, kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Input, 0,
                &clientASBD, clientSize
            ) == noErr else {
            _ = AudioComponentInstanceDispose(unit)
            return
        }

        audioUnit = unit
        boundInputDeviceID = targetID
        activeFormat = format
        isInitialized = false
        runningState = false
    }

    private static func bindInputOnlyDevice(_ unit: AudioUnit, input deviceID: inout AudioDeviceID) -> Bool {
        var enableInput: UInt32 = 1
        var disableOutput: UInt32 = 0
        return AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input, 1,
            &enableInput, UInt32(MemoryLayout<UInt32>.size)
        ) == noErr &&
        AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output, 0,
            &disableOutput, UInt32(MemoryLayout<UInt32>.size)
        ) == noErr &&
        AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0,
            &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)
        ) == noErr
    }

    /// The voice unit keeps both sides enabled: element 1 is the microphone, element 0 the
    /// output device whose sound it removes. Other audio is lowered as little as macOS allows,
    /// because Oko's own speech plays outside this unit and counts as other audio.
    private static func bindEchoCancelledDevices(_ unit: AudioUnit, input: AudioDeviceID) -> Bool {
        guard var output = AudioDeviceDiagnostic.defaultDevice(input: false)?.id else { return false }
        var input = input
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                   kAudioUnitScope_Global, 1, &input, size) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                   kAudioUnitScope_Global, 0, &output, size) == noErr else { return false }
        var ducking = AUVoiceIOOtherAudioDuckingConfiguration(mEnableAdvancedDucking: false, mDuckingLevel: .min)
        // Best effort: capture still works where macOS refuses the setting.
        _ = AudioUnitSetProperty(unit, kAUVoiceIOProperty_OtherAudioDuckingConfiguration, kAudioUnitScope_Global, 0,
                                 &ducking, UInt32(MemoryLayout<AUVoiceIOOtherAudioDuckingConfiguration>.size))
        return true
    }

    func installTap(format: AVAudioFormat, worker: AudioSampleWorker) throws {
        guard let audioUnit, activeFormat?.isEqual(format) == true else {
            throw MicrophoneError.interrupted
        }
        removeTap()
        let context = HALCaptureContext(audioUnit: audioUnit, format: format, worker: worker)
        var callback = AURenderCallbackStruct(
            inputProc: Self.inputCallbackProc,
            inputProcRefCon: Unmanaged.passUnretained(context).toOpaque()
        )
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_SetInputCallback,
            kAudioUnitScope_Global,
            0,
            &callback,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )
        guard status == noErr else {
            context.invalidate()
            throw MicrophoneError.interrupted
        }
        captureContext = context
    }

    func removeTap() {
        captureContext?.invalidate()
        if let audioUnit {
            var empty = AURenderCallbackStruct(inputProc: nil, inputProcRefCon: nil)
            _ = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_SetInputCallback,
                kAudioUnitScope_Global,
                0,
                &empty,
                UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            )
        }
        captureContext = nil
    }

    func start() throws {
        guard let audioUnit else { throw MicrophoneError.unavailable }
        if !isInitialized {
            guard AudioUnitInitialize(audioUnit) == noErr else {
                throw MicrophoneError.startFailed
            }
            isInitialized = true
        }
        guard AudioOutputUnitStart(audioUnit) == noErr else {
            throw MicrophoneError.startFailed
        }
        runningState = true
    }

    func stop() {
        guard let audioUnit, runningState else { return }
        _ = AudioOutputUnitStop(audioUnit)
        runningState = false
    }

    /// Called on MainActor after leaving audio notification callbacks.
    /// Disposes the AUHAL completely so no input device remains open while idle.
    func dispose() {
        removeConfigListeners()
        stop()
        removeTap()
        if let audioUnit {
            if isInitialized {
                _ = AudioUnitUninitialize(audioUnit)
                isInitialized = false
            }
            _ = AudioComponentInstanceDispose(audioUnit)
        }
        audioUnit = nil
        boundInputDeviceID = nil
        activeFormat = nil
    }

    func observeConfiguration(_ handler: (@MainActor @Sendable () -> Void)?) {
        removeConfigListeners()
        guard let handler, let deviceID = boundInputDeviceID else { return }
        let context = ConfigListenerContext(onNotify: handler)
        let clientData = Unmanaged.passUnretained(context).toOpaque()
        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectAddPropertyListener(deviceID, &aliveAddr, Self.configListenerProc, clientData)
        _ = AudioObjectAddPropertyListener(deviceID, &rateAddr, Self.configListenerProc, clientData)
        configContext = context
        configClientData = clientData
        observedDeviceID = deviceID
    }

    nonisolated private func removeConfigListeners() {
        guard let clientData = configClientData, let deviceID = observedDeviceID else { return }
        configContext?.invalidate()
        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListener(deviceID, &aliveAddr, Self.configListenerProc, clientData)
        _ = AudioObjectRemovePropertyListener(deviceID, &rateAddr, Self.configListenerProc, clientData)
        configClientData = nil
        configContext = nil
        observedDeviceID = nil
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
        removeConfigListeners()
        captureContext?.invalidate()
        if let audioUnit {
            if runningState { _ = AudioOutputUnitStop(audioUnit) }
            var empty = AURenderCallbackStruct(inputProc: nil, inputProcRefCon: nil)
            _ = AudioUnitSetProperty(
                audioUnit, kAudioOutputUnitProperty_SetInputCallback,
                kAudioUnitScope_Global, 0,
                &empty, UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            )
            if isInitialized { _ = AudioUnitUninitialize(audioUnit) }
            _ = AudioComponentInstanceDispose(audioUnit)
        }
    }
}
