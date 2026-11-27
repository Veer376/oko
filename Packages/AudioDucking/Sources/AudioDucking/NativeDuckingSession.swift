import CoreAudio
import DuckingDSP
import Foundation

public struct AudioDuckingFailure: Error, CustomStringConvertible {
    public let description: String
    init(_ operation: String, _ status: OSStatus? = nil) {
        description = status.map { "\(operation): OSStatus \($0)" } ?? operation
    }
}

/// Only used on AudioDuckingRuntime's serial control queue. Never accessed by Swift in the IOProc.
@available(macOS 14.2, *)
final class NativeDuckingSession {
    private(set) var tap: AudioObjectID = 0
    private(set) var aggregate: AudioObjectID = 0
    private var io: AudioDeviceIOProcID?
    private var processor: OpaquePointer?
    private var description: CATapDescription?
    private(set) var output: AudioObjectID = 0
    private(set) var rate: Double = 0
    private(set) var physicalInputChannels: UInt32 = 0
    private(set) var quantum: TimeInterval = 0.01
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private let queue: DispatchQueue
    private let onRouteChange: @Sendable () -> Void
    var hasResources: Bool { tap != 0 || aggregate != 0 || io != nil || processor != nil || !listeners.isEmpty }

    init(queue: DispatchQueue, onRouteChange: @escaping @Sendable () -> Void) {
        self.queue = queue; self.onRouteChange = onRouteChange
    }

    func start() throws {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !hasResources else { throw AudioDuckingFailure("Previous native resources were not released") }
        do {
            output = try property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
            guard output != 0 else { throw AudioDuckingFailure("No default output") }
            let uid = try stringProperty(output, kAudioDevicePropertyDeviceUID)
            let physicalInputs = try streams(output, scope: kAudioDevicePropertyScopeInput)
            physicalInputChannels = try physicalInputs.reduce(0) { total, stream in
                let format: AudioStreamBasicDescription = try property(stream, kAudioStreamPropertyVirtualFormat)
                guard format.mChannelsPerFrame <= 64, total <= 64 - format.mChannelsPerFrame else {
                    throw AudioDuckingFailure("Unsupported physical input channel count")
                }
                return total + format.mChannelsPerFrame
            }
            let outputs = try streams(output, scope: kAudioDevicePropertyScopeOutput)
            guard outputs.count == 1 else { throw AudioDuckingFailure("Probe supports one stereo output stream") }
            let outputFormat: AudioStreamBasicDescription = try property(outputs[0], kAudioStreamPropertyVirtualFormat)
            try validate(outputFormat)
            rate = outputFormat.mSampleRate
            let frames: UInt32 = try property(output, kAudioDevicePropertyBufferFrameSize)
            guard frames > 0, frames <= 8192 else { throw AudioDuckingFailure("Unsupported output buffer quantum") }
            quantum = Double(frames) / rate

            // Resolve THIS HAL process object, not its PID. Never exclude all browser helpers.
            var pid = getpid()
            var process: AudioObjectID = 0
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
            try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process), "Resolve excluded HAL process")
            guard process != 0 else { throw AudioDuckingFailure("Cannot identify own process; refusing interception") }

            let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [process])
            desc.name = "Other-audio ducking"
            desc.isPrivate = true
            desc.deviceUID = uid
            desc.muteBehavior = .mutedWhenTapped
            description = desc
            try check(AudioHardwareCreateProcessTap(desc, &tap), "Create process tap (system-audio permission required)")
            let tapFormat: AudioStreamBasicDescription = try property(tap, kAudioTapPropertyFormat)
            try validate(tapFormat)
            // Do not reject a pre-aggregate tap/output rate difference (e.g., 48 kHz system
            // tap vs 44.1 kHz Bluetooth A2DP output): the private aggregate below sets the
            // output device as main clock and enables `kAudioSubTapDriftCompensationKey`,
            // and the post-creation checks verify both aggregate streams match `rate`.
            let tapUID = try stringProperty(tap, kAudioTapPropertyUID)
            let config: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Other-audio output",
                kAudioAggregateDeviceUIDKey: "dev.macvoicecompanion.ducking-probe.\(UUID())",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true]],
                // Do not wait indefinitely for some other app to start playing.
                kAudioAggregateDeviceTapAutoStartKey: false
            ]
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate), "Create private aggregate")
            let aggregateInputs = try streams(aggregate, scope: kAudioDevicePropertyScopeInput)
            guard aggregateInputs.count == physicalInputs.count + 1 else {
                throw AudioDuckingFailure("Unexpected aggregate input topology; refusing to enable input")
            }
            // Aggregate streams are ordered sub-device first, tap last. Require that layout,
            // then disable every physical input stream before starting any IO. The tap stream
            // itself may still report its underlying system mix rate (e.g. 48 kHz) while the
            // aggregate's drift compensator resamples it into the main output rate (e.g. 44.1 kHz
            // Bluetooth A2DP); `DuckDSPProcess` enforces exact `in_frames == out_frames` per callback.
            for (index, stream) in aggregateInputs.enumerated() {
                let format: AudioStreamBasicDescription = try property(stream, kAudioStreamPropertyVirtualFormat)
                if index == aggregateInputs.count - 1 {
                    try validate(format)
                }
            }
            let aggregateRate: Double = try property(aggregate, kAudioDevicePropertyNominalSampleRate)
            guard aggregateRate == rate else { throw AudioDuckingFailure("Aggregate/output rates differ") }
            let aggregateOutputs = try streams(aggregate, scope: kAudioDevicePropertyScopeOutput)
            guard aggregateOutputs.count == 1 else { throw AudioDuckingFailure("Unexpected aggregate output topology") }
            let aggregateFormat: AudioStreamBasicDescription = try property(aggregateOutputs[0], kAudioStreamPropertyVirtualFormat)
            try validate(aggregateFormat)
            guard aggregateFormat.mSampleRate == rate else { throw AudioDuckingFailure("Aggregate/output rates differ") }
            let inputLayout = try bufferChannels(aggregate, scope: kAudioDevicePropertyScopeInput)
            let outputLayout = try bufferChannels(aggregate, scope: kAudioDevicePropertyScopeOutput)
            guard DuckingBufferLayout.accepts(input: inputLayout, output: outputLayout,
                physicalChannels: physicalInputChannels) else {
                throw AudioDuckingFailure("Unsupported aggregate buffers: input \(inputLayout), output \(outputLayout), physical input channels \(physicalInputChannels)")
            }
            processor = DuckDSPCreate(rate, physicalInputChannels)
            guard let processor else { throw AudioDuckingFailure("Cannot allocate bounded processor") }
            try check(AudioDeviceCreateIOProcID(aggregate, DuckDSPIOProc, UnsafeMutableRawPointer(processor), &io), "Create IOProc")
            guard let io else { throw AudioDuckingFailure("Missing IOProc") }
            try check(DuckDSPConfigureInputStreams(aggregate, io, UInt32(aggregateInputs.count)), "Disable physical input streams (verified readback)")
            try installListener(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
            try installListener(output, kAudioDevicePropertyNominalSampleRate)
            try installListener(output, kAudioDevicePropertyDeviceIsAlive)
            try installListener(aggregate, kAudioDevicePropertyDeviceIsAlive)
            guard routeIsCurrent(), try streams(output, scope: kAudioDevicePropertyScopeInput) == physicalInputs else {
                throw AudioDuckingFailure("Route changed during native setup")
            }
            try check(AudioDeviceStart(aggregate, io), "Start intercepted playback")
        } catch {
            let failures = stop()
            if failures.isEmpty { throw error }
            throw AudioDuckingFailure("\(error); cleanup: \(failures.joined(separator: "; "))")
        }
    }

    func gain(_ value: Float, seconds: Double) {
        dispatchPrecondition(condition: .onQueue(queue))
        if let processor { DuckDSPSetGain(processor, value, seconds) }
    }
    func stats() -> DuckDSPStats? { processor.map(DuckDSPReadStats) }

    func routeIsCurrent() -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        do {
            let current: AudioObjectID = try property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
            let alive: UInt32 = try property(output, kAudioDevicePropertyDeviceIsAlive)
            let aggregateAlive: UInt32 = try property(aggregate, kAudioDevicePropertyDeviceIsAlive)
            let outputs = try streams(output, scope: kAudioDevicePropertyScopeOutput)
            guard current == output, alive != 0, aggregateAlive != 0, outputs.count == 1 else { return false }
            let format: AudioStreamBasicDescription = try property(outputs[0], kAudioStreamPropertyVirtualFormat)
            try validate(format)
            return format.mSampleRate == rate
        } catch { return false }
    }

    /// Never free callback memory until IOProc destruction succeeds. Failed handles are
    /// retained for an explicit retry; callers must not start a replacement over them.
    @discardableResult func stop() -> [String] {
        dispatchPrecondition(condition: .onQueue(queue))
        var errors: [String] = []
        func record(_ status: OSStatus, _ operation: String) -> Bool {
            if status == noErr { return true }
            errors.append("\(operation): OSStatus \(status)"); return false
        }
        var retainedListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
        for (object, var address, block) in listeners {
            let status = AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
            // An unplugged physical device may already have ceased to exist. There
            // cannot be a property registration to retain on an invalid HAL object.
            if status != kAudioHardwareBadObjectError && !record(status, "Remove route listener") {
                retainedListeners.append((object, address, block))
            }
        }
        listeners = retainedListeners
        if let io {
            let stopped = record(AudioDeviceStop(aggregate, io), "Stop IOProc")
            if !stopped {
                // Fail open if native stop itself fails. Silence our replay before restoring
                // the original stream; keep callback memory until actual destruction.
                if let processor { DuckDSPSilence(processor) }
                if let description, tap != 0 {
                    description.muteBehavior = .unmuted
                    var value = Unmanaged.passUnretained(description).toOpaque()
                    var address = address(kAudioTapPropertyDescription)
                    _ = record(AudioObjectSetPropertyData(tap, &address, 0, nil,
                        UInt32(MemoryLayout<UnsafeMutableRawPointer>.size), &value), "Emergency unmute tap")
                }
            }
            if record(AudioDeviceDestroyIOProcID(aggregate, io), "Destroy IOProc") { self.io = nil }
        }
        guard io == nil else { return errors }
        if let processor { DuckDSPDestroy(processor); self.processor = nil }
        if aggregate != 0, record(AudioHardwareDestroyAggregateDevice(aggregate), "Destroy aggregate") { aggregate = 0 }
        // A still-existing aggregate may reference the tap. Retry it before destroying the tap.
        if aggregate == 0, tap != 0, record(AudioHardwareDestroyProcessTap(tap), "Destroy tap") { tap = 0 }
        if !hasResources { description = nil }
        return errors
    }

    private func validate(_ format: AudioStreamBasicDescription) throws {
        let expectedBytes: UInt32 = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 4 : 8
        guard format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mChannelsPerFrame == 2, format.mBytesPerFrame == expectedBytes,
              format.mFramesPerPacket == 1, format.mBytesPerPacket == expectedBytes,
              format.mSampleRate >= 8_000,
              format.mSampleRate <= 192_000 else { throw AudioDuckingFailure("Unsupported stereo Float32 format") }
    }
    private func installListener(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws {
        var address = address(selector)
        let callback = onRouteChange
        let block: AudioObjectPropertyListenerBlock = { _, _ in callback() }
        try check(AudioObjectAddPropertyListenerBlock(object, &address, queue, block), "Install route listener")
        listeners.append((object, address, block))
    }
    private func streams(_ device: AudioObjectID, scope: AudioObjectPropertyScope) throws -> [AudioStreamID] {
        var address = address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size), "Get stream list size")
        guard size % UInt32(MemoryLayout<AudioStreamID>.size) == 0, size <= 1024 else { throw AudioDuckingFailure("Invalid stream list size") }
        var result = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        if size > 0 {
            try result.withUnsafeMutableBytes { raw in
                try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw.baseAddress!), "Read streams")
            }
        }
        return result
    }
    private func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> T {
        var address = address(selector)
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer), "Read property \(selector)")
        guard size == MemoryLayout<T>.size else { throw AudioDuckingFailure("Property size mismatch \(selector)") }
        return pointer.load(as: T.self)
    }
    private func bufferChannels(_ device: AudioObjectID, scope: AudioObjectPropertyScope) throws -> [UInt32] {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope), size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size), "Read buffer layout size")
        guard size >= MemoryLayout<AudioBufferList>.size, size <= 4096 else { throw AudioDuckingFailure("Invalid buffer layout size") }
        let allocationSize = size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw), "Read buffer layout")
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        let count = list.pointee.mNumberBuffers
        let capacity = (Int(allocationSize) - MemoryLayout<AudioBufferList>.size) / MemoryLayout<AudioBuffer>.size + 1
        guard count > 0, count <= 66, count <= capacity else { throw AudioDuckingFailure("Invalid buffer layout count") }
        return UnsafeMutableAudioBufferListPointer(list).map(\.mNumberChannels)
    }
    private func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        // HAL transfers ownership of these CFObjects to the caller. The scalar/ASBD
        // reader above must not load them as ARC references and leak their +1 retain.
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = address(selector)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "Read owned string \(selector)")
        guard let value else { throw AudioDuckingFailure("Missing owned string \(selector)") }
        return value.takeRetainedValue() as String
    }
    private func address(_ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private func check(_ status: OSStatus, _ operation: String) throws {
        if status != noErr { throw AudioDuckingFailure(operation, status) }
    }
}
