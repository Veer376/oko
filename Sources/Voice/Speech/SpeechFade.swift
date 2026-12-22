// File: SpeechFade.swift
// The last stage Oko's voice passes before the mixer: lets it fall silent and come back, and
// keeps its place in between. It works on the audio itself, so a busy main thread cannot make
// the level jump or lose a word.

import AVFoundation
import AudioToolbox
import Synchronization

/// An in-process Audio Unit between the player and the mixer.
///
///   order      lower ─────────────┐                raise ┐
///   level      full ─► softer ─► silent · · · · · · · · · softer ─► full
///   takes      `fall`, even in decibels                   `rise`
///   from the   w1 w2 w3 w4 w5 w6 │ nothing is drawn      │ w7 w8 w9 …
///   player                       └─ so w7 is still next ─┘
///
/// An order takes effect at the next stretch the device asks for, from whatever level it finds.
///
/// The player reads its position from the time it is asked for. The time that passed in silence
/// is taken off, or it would skip as much speech as the silence was long.
final class SpeechFade: AUAudioUnit {
    /// From full to silent. Until then a microphone can hear the voice.
    static let fall: TimeInterval = 0.5
    /// From silent to full.
    static let rise: TimeInterval = 0.15
    /// How far the voice falls evenly in decibels before nothing is left of it.
    private static let depth = 40.0

    private static let component = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: 0x66616465, // 'fade'
        componentManufacturer: 0x4F6B6F20, // 'Oko '
        componentFlags: 0, componentFlagsMask: 0)
    private static let registered: Void = AUAudioUnit.registerSubclass(
        SpeechFade.self, as: component, name: "Oko: Speech Fade", version: 1)

    /// A node whose `auAudioUnit` is a `SpeechFade`.
    static func makeNode() -> AVAudioUnitEffect {
        _ = registered
        return AVAudioUnitEffect(audioComponentDescription: component)
    }

    /// `isLowered` carries the order to the audio thread. Everything else is set up while nothing
    /// is rendered, and then belongs to that thread alone.
    private final class Stage: @unchecked Sendable {
        let isLowered = Atomic(false)
        /// 1 is full and 0 silent; in between, even steps are even in decibels.
        var level = 1.0
        var fallStep = 0.0, riseStep = 0.0
        /// Frames of silence in which nothing was drawn from the player.
        var waited = 0.0
        /// Where the audio goes when the caller brings no memory of its own.
        var own: UnsafeMutableBufferPointer<Float>?

        var gain: Float {
            guard level < 1 else { return 1 }
            let floor = pow(10, -SpeechFade.depth / 20)
            return Float((pow(10, -SpeechFade.depth * (1 - level) / 20) - floor) / (1 - floor))
        }

        deinit { own?.deallocate() }
    }

    private let stage = Stage()
    private var inputs: AUAudioUnitBusArray!
    private var outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: format)])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: format)])
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    /// One channel in, one out.
    override var channelCapabilities: [NSNumber]? { [1, 1] }

    /// The voice falls silent, then waits where it is.
    func lower() { stage.isLowered.store(true, ordering: .relaxed) }

    /// The voice comes back from where it is.
    func raise() { stage.isLowered.store(false, ordering: .relaxed) }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let rate = outputs[0].format.sampleRate
        stage.fallStep = 1 / (Self.fall * rate)
        stage.riseStep = 1 / (Self.rise * rate)
        stage.own?.deallocate()
        stage.own = .allocate(capacity: Int(maximumFramesToRender))
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let stage = stage
        return { _, time, frames, _, output, _, pull in
            guard let pull else { return kAudioUnitErr_NoConnection }
            let frames = Int(frames)
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard buffers.count == 1, let own = stage.own, frames <= own.count,
                  let target = buffers[0].mData?.assumingMemoryBound(to: Float.self) ?? own.baseAddress else {
                return kAudioUnitErr_FormatNotSupported
            }
            let lowered = stage.isLowered.load(ordering: .relaxed)
            // The voice may fall silent in the middle of this stretch; only what is heard is drawn.
            let untilSilent = Int((stage.level / stage.fallStep).rounded())
            let drawn = lowered ? min(frames, untilSilent) : frames
            if drawn > 0 {
                var flags = AudioUnitRenderActionFlags()
                var asked = time.pointee
                asked.mSampleTime -= stage.waited
                buffers[0].mData = UnsafeMutableRawPointer(target)
                buffers[0].mDataByteSize = UInt32(drawn * MemoryLayout<Float>.size)
                let status = pull(&flags, &asked, AUAudioFrameCount(drawn), 0, output)
                guard status == noErr else { return status }
                // The player may answer with memory of its own.
                guard let source = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return kAudioUnitErr_NoConnection }
                for frame in 0..<drawn {
                    stage.level = lowered ? stage.level - stage.fallStep : min(1, stage.level + stage.riseStep)
                    target[frame] = source[frame] * stage.gain
                }
            }
            if lowered, drawn == untilSilent { stage.level = 0 }
            for frame in drawn..<frames { target[frame] = 0 }
            stage.waited += Double(frames - drawn)
            buffers[0].mData = UnsafeMutableRawPointer(target)
            buffers[0].mDataByteSize = UInt32(frames * MemoryLayout<Float>.size)
            return noErr
        }
    }
}
