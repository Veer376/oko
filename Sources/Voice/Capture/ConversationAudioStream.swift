import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

/// The devices a conversation's microphone works between.
struct ConversationAudioRoute: Codable, Equatable, Sendable {
    let input: UInt32?
    let output: UInt32?
    /// Removes from the microphone what this Mac is playing, Oko's own voice included. Off on
    /// headphones, where the microphone cannot hear it.
    var echoCancelled: Bool
}

/// The microphone of a hands-free conversation as one continuous stream: 16 kHz mono PCM16 on the
/// `MicrophoneScale`, handed on in short chunks from the moment it opens until it is closed.
@MainActor
protocol ConversationAudioStreaming: AnyObject {
    /// The devices a stream opened now would use.
    var route: ConversationAudioRoute { get }
    /// Opens in the background. `onFailure` comes at most once: the microphone could not open,
    /// or it stopped delivering audio.
    func open(_ route: ConversationAudioRoute, onAudio: @escaping @MainActor (Data) -> Void,
              onFailure: @escaping @MainActor () -> Void)
    func close()
    /// Returns once no closed stream still holds the microphone.
    func closed() async
}

/// The Mac's microphone through one Core Audio unit that stays open for a whole conversation.
///
///   open  ─► queue: create the unit, start it ─► audio thread ─► queue: 16 kHz chunks ─► main: onAudio
///   close ─► queue: stop it, dispose of it
///
/// An echo-cancelled route opens Apple's voice-processing unit, whose reference is everything
/// the output device plays, Oko's voice and other apps included. Measured on 21 Dec 2026
/// (MacBook Air, macOS 27): creating it takes 0.6–1.1 s, starting it 0.15–0.25 s and disposing
/// of it 0.1–0.5 s, and each of those calls blocks its thread, so none runs on the main actor.
/// From creation to disposal every other client of that microphone hears about 36 dB less, so
/// no other recording may run beside it.
///
/// On headphones it opens the plain input unit. Voice processing between a built-in microphone
/// and Bluetooth headphones gave recordings without words on 18 Dec 2026, and there is no echo
/// to remove.
///
/// The gain never changes by itself on either. macOS's automatic gain moved between +3 and +40 dB
/// within one conversation on 21 Dec 2026 and brought people across the room up to the level of
/// the person at the Mac, so neither the end of a turn nor an interruption could be told from the
/// room. Without it a voice comes through at a steady +24 dB. Parakeet reads voices down to
/// -60 dBFS as well as loud ones.
@MainActor
final class NativeConversationAudioStream: ConversationAudioStreaming {
    /// Audio in a chunk: short, so that talking over an answer is noticed quickly.
    nonisolated static let chunk = 0.04
    /// An open microphone delivers even silence; this long without any audio means it is gone.
    private static let silentForGood = 2.0

    private let inputPolicy: AudioInputDevicePolicy
    private let diagnostics: DiagnosticStore
    private let queue = DispatchQueue(label: "oko.microphone.conversation", qos: .userInitiated)
    private var current: Microphone?
    private var closing = 0
    private var lastAudio = ContinuousClock.now
    private var watchdog: Task<Void, Never>?

    init(inputPolicy: AudioInputDevicePolicy = .preferNonBluetooth, diagnostics: DiagnosticStore = .shared) {
        self.inputPolicy = inputPolicy
        self.diagnostics = diagnostics
    }

    var route: ConversationAudioRoute {
        ConversationAudioRoute(
            input: AudioInputDeviceSelector.resolvePreferredInputDevice(policy: inputPolicy)
                ?? AudioDeviceDiagnostic.defaultDevice(input: true)?.id,
            output: AudioDeviceDiagnostic.defaultDevice(input: false)?.id,
            echoCancelled: CoreAudioOutputRouteMonitor.resolveCurrentOutputRoute() != .privateAudio)
    }

    func open(_ route: ConversationAudioRoute, onAudio: @escaping @MainActor (Data) -> Void,
              onFailure: @escaping @MainActor () -> Void) {
        close()
        let microphone = Microphone(route: route, queue: queue)
        current = microphone
        let failed: @MainActor () -> Void = { [weak self] in
            guard let self, current === microphone else { return }
            diagnostics.emit("conversationMicrophoneFailed", subsystem: .microphone,
                             details: .init(outcome: .failed, conversationMicrophone: route))
            close()
            onFailure()
        }
        queue.async { [weak self] in
            let start = ContinuousClock.now
            // The main queue keeps chunks in the order they were heard.
            let opened = microphone.open { pcm in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.current === microphone else { return }
                        self.lastAudio = .now
                        onAudio(pcm)
                    }
                }
            }
            let took = start.duration(to: .now)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard opened else { failed(); return }
                    self?.diagnostics.emit("conversationMicrophoneOpened", subsystem: .microphone,
                                           details: .init(durationMS: Int(took / .milliseconds(1)), conversationMicrophone: route))
                    self?.watch(microphone, failed: failed)
                }
            }
        }
    }

    func close() {
        watchdog?.cancel()
        watchdog = nil
        guard let microphone = current else { return }
        current = nil
        microphone.abandon()
        closing += 1
        queue.async { [weak self] in
            let start = ContinuousClock.now
            microphone.close()
            let took = start.duration(to: .now)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.closing -= 1
                    self?.diagnostics.emit("conversationMicrophoneClosed", subsystem: .microphone,
                                           details: .init(durationMS: Int(took / .milliseconds(1))))
                }
            }
        }
    }

    func closed() async {
        guard closing > 0 else { return }
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    private func watch(_ microphone: Microphone, failed: @escaping @MainActor () -> Void) {
        guard current === microphone else { return }
        lastAudio = .now
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, current === microphone else { return }
                if lastAudio.duration(to: .now) >= .seconds(Self.silentForGood) { failed(); return }
            }
        }
    }

    /// One opened unit. Everything runs on the stream's queue, except the audio callback, which
    /// renders into a buffer of its own and hands that to the queue, and `abandon`.
    private final class Microphone: @unchecked Sendable {
        private final class Tap: @unchecked Sendable {
            let unit: AudioUnit, format: AVAudioFormat
            let hear: @Sendable (AVAudioPCMBuffer) -> Void
            init(unit: AudioUnit, format: AVAudioFormat, hear: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
                self.unit = unit; self.format = format; self.hear = hear
            }
        }
        private struct HeardBuffer: @unchecked Sendable { let buffer: AVAudioPCMBuffer }

        private let route: ConversationAudioRoute
        private let queue: DispatchQueue
        private let abandoned = NSLock()
        private var isAbandoned = false
        private var tap: Tap?
        private var converter: AVAudioConverter?
        private let gain: Float
        private var pending = Data()
        private static let spoken = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(WAVEncoding.rate),
                                                  channels: 1, interleaved: false)!

        init(route: ConversationAudioRoute, queue: DispatchQueue) {
            self.route = route; self.queue = queue
            gain = route.echoCancelled ? 1 : pow(10, -MicrophoneScale.plainExcess / 20)
        }

        deinit { close() }

        /// From any thread: a unit that is not running yet no longer needs to be.
        func abandon() { abandoned.withLock { isAbandoned = true } }

        func open(deliver: @escaping @Sendable (Data) -> Void) -> Bool {
            guard !abandoned.withLock({ isAbandoned }), let input = route.input,
                  let (unit, format) = Self.unit(route, input: input) else { return false }
            guard !abandoned.withLock({ isAbandoned }), let converter = AVAudioConverter(from: format, to: Self.spoken) else {
                AudioComponentInstanceDispose(unit)
                return false
            }
            converter.primeMethod = .none
            self.converter = converter
            let tap = Tap(unit: unit, format: format) { [weak self, queue] buffer in
                let heard = HeardBuffer(buffer: buffer)
                queue.async { self?.convert(heard.buffer, deliver: deliver) }
            }
            var callback = AURenderCallbackStruct(inputProc: Self.render, inputProcRefCon: Unmanaged.passUnretained(tap).toOpaque())
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                       &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
                  AudioUnitInitialize(unit) == noErr else {
                AudioComponentInstanceDispose(unit)
                return false
            }
            self.tap = tap // Kept until the unit has stopped calling it.
            guard AudioOutputUnitStart(unit) == noErr else { close(); return false }
            return true
        }

        func close() {
            guard let tap else { return }
            AudioOutputUnitStop(tap.unit)
            AudioUnitUninitialize(tap.unit)
            AudioComponentInstanceDispose(tap.unit)
            self.tap = nil
            converter = nil
        }

        private static let render: AURenderCallback = { refCon, flags, time, _, frames, _ in
            let tap = Unmanaged<Tap>.fromOpaque(refCon).takeUnretainedValue()
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: tap.format, frameCapacity: frames) else { return noErr }
            buffer.frameLength = frames
            if AudioUnitRender(tap.unit, flags, time, 1, frames, buffer.mutableAudioBufferList) == noErr { tap.hear(buffer) }
            return noErr
        }

        private static let silence: AURenderCallback = { _, flags, _, _, _, buffers in
            guard let buffers else { return noErr }
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            flags.pointee.insert(.unitRenderAction_OutputIsSilence)
            return noErr
        }

        private func convert(_ buffer: AVAudioPCMBuffer, deliver: (Data) -> Void) {
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.spoken.sampleRate / buffer.format.sampleRate) + 128
            guard let converter, let spoken = AVAudioPCMBuffer(pcmFormat: Self.spoken, frameCapacity: capacity) else { return }
            var given = false
            var error: NSError?
            converter.convert(to: spoken, error: &error) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            guard error == nil, spoken.frameLength > 0, let samples = spoken.floatChannelData?[0] else { return }
            let heard = UnsafeBufferPointer(start: samples, count: Int(spoken.frameLength))
            let samples16 = heard.map { Int16((max(-1, min(1, $0 * gain)) * 32_767).rounded()).littleEndian }
            samples16.withUnsafeBytes { pending.append(contentsOf: $0) }
            guard pending.count >= Int(NativeConversationAudioStream.chunk * Double(WAVEncoding.rate)) * 2 else { return }
            deliver(pending)
            pending = Data()
        }

        // MARK: The unit

        private static func unit(_ route: ConversationAudioRoute, input: AudioDeviceID) -> (AudioUnit, AVAudioFormat)? {
            var description = AudioComponentDescription(
                componentType: kAudioUnitType_Output,
                componentSubType: route.echoCancelled ? kAudioUnitSubType_VoiceProcessingIO : kAudioUnitSubType_HALOutput,
                componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
            var created: AudioUnit?
            guard let component = AudioComponentFindNext(nil, &description),
                  AudioComponentInstanceNew(component, &created) == noErr, let unit = created else { return nil }
            guard route.echoCancelled ? bindBothSides(unit, input: input, output: route.output) : bindMicrophoneOnly(unit, input: input),
                  let format = agreeOnFormat(unit, echoCancelled: route.echoCancelled) else {
                AudioComponentInstanceDispose(unit)
                return nil
            }
            return (unit, format)
        }

        private static func set<Value>(_ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope,
                                       _ element: AudioUnitElement, _ value: Value) -> Bool {
            withUnsafePointer(to: value) {
                AudioUnitSetProperty(unit, property, scope, element, $0, UInt32(MemoryLayout<Value>.size)) == noErr
            }
        }

        private static func bindMicrophoneOnly(_ unit: AudioUnit, input: AudioDeviceID) -> Bool {
            set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1)) &&
                set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0)) &&
                set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, input)
        }

        /// The voice unit keeps both sides on: element 1 is the microphone, element 0 the output
        /// device whose sound it removes. Oko speaks through its own player, so the unit itself
        /// plays silence; without any source it reports an I/O fault on every cycle. Other audio
        /// is lowered as little as macOS allows (4 dB), because Oko's voice counts as other audio.
        private static func bindBothSides(_ unit: AudioUnit, input: AudioDeviceID, output: AudioDeviceID?) -> Bool {
            guard let output,
                  set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 1, input),
                  set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, output),
                  set(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                      AURenderCallbackStruct(inputProc: silence, inputProcRefCon: nil)) else { return false }
            // Best effort: the microphone still works where macOS refuses a setting.
            _ = set(unit, kAUVoiceIOProperty_OtherAudioDuckingConfiguration, kAudioUnitScope_Global, 0,
                    AUVoiceIOOtherAudioDuckingConfiguration(mEnableAdvancedDucking: false, mDuckingLevel: .min))
            _ = set(unit, kAUVoiceIOProperty_VoiceProcessingEnableAGC, kAudioUnitScope_Global, 1, UInt32(0))
            return true
        }

        private static func agreeOnFormat(_ unit: AudioUnit, echoCancelled: Bool) -> AVAudioFormat? {
            var hardware = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            guard AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size) == noErr,
                  hardware.mSampleRate > 0, hardware.mChannelsPerFrame > 0,
                  // The voice unit reports its microphone array and reference channels on the
                  // hardware side; what it delivers is one cleaned channel.
                  let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hardware.mSampleRate,
                                             channels: echoCancelled ? 1 : hardware.mChannelsPerFrame, interleaved: false) else { return nil }
            let client = format.streamDescription.pointee
            guard set(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, client),
                  // The voice unit does not initialize unless its unused output side has a format too.
                  !echoCancelled || set(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, client) else { return nil }
            return format
        }
    }
}
