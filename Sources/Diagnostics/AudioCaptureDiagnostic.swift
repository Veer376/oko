import AVFoundation
import CoreAudio
import Foundation

/// Typed numeric/enum metadata only: never device names, UIDs, addresses or audio.
struct AudioFormatDiagnostic: Codable, Equatable, Sendable {
    let sampleRate: Double
    let channels: UInt32

    init(_ format: AVAudioFormat) {
        sampleRate = format.sampleRate
        channels = format.channelCount
    }
}

struct AudioDeviceDiagnostic: Codable, Equatable, Sendable {
    enum Transport: String, Codable, Sendable { case builtIn, bluetooth, usb, virtual, aggregate, other }
    let id: UInt32 // Transient Core Audio object ID, not a persistent device identifier.
    let transport: Transport?
    let sampleRate: Double?
    let alive: Bool?

    static func defaultDevice(input: Bool) -> Self? {
        guard let id: UInt32 = property(
            object: AudioObjectID(kAudioObjectSystemObject),
            selector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            initial: 0
        ), id != kAudioObjectUnknown else { return nil }
        return device(id: id)
    }

    static func device(id: AudioDeviceID) -> Self? {
        guard id != kAudioObjectUnknown else { return nil }
        let kind: UInt32? = property(object: id, selector: kAudioDevicePropertyTransportType, initial: 0)
        let transport: Transport? = kind.map {
            switch $0 {
            case kAudioDeviceTransportTypeBuiltIn: .builtIn
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
            case kAudioDeviceTransportTypeUSB: .usb
            case kAudioDeviceTransportTypeVirtual: .virtual
            case kAudioDeviceTransportTypeAggregate: .aggregate
            default: .other
            }
        }
        let alive: UInt32? = property(object: id, selector: kAudioDevicePropertyDeviceIsAlive, initial: 0)
        return Self(id: id, transport: transport,
                    sampleRate: property(object: id, selector: kAudioDevicePropertyNominalSampleRate, initial: 0.0),
                    alive: alive.map { $0 != 0 })
    }

    private static func property<T>(object: AudioObjectID, selector: AudioObjectPropertySelector,
                                    initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr && size == UInt32(MemoryLayout<T>.size) ? value : nil
    }
}

struct AudioEngineDiagnostic: Codable, Equatable, Sendable {
    let running: Bool
    // Nil means native input is disposed; diagnostics must not recreate it.
    let inputHardware: AudioFormatDiagnostic?
    let inputTap: AudioFormatDiagnostic?
    let defaultInput: AudioDeviceDiagnostic?
    let defaultOutput: AudioDeviceDiagnostic?
}

struct AudioCaptureDiagnostic: Codable, Equatable, Sendable {
    enum StopReason: String, Codable, Sendable { case release, cancel, recovery, startupFailure }
    let engine: AudioEngineDiagnostic
    let engineGeneration: Int
    let workerGeneration: Int
    let recoveryAttempt: Int
    let acceptingInput: Bool
    let tapInstalled: Bool
    let capturedFrames: Int
    let stopReason: StopReason?
    let startErrorCode: Int?

    var timelineDetails: String {
        func device(_ value: AudioDeviceDiagnostic?) -> String {
            guard let value else { return "unknown" }
            let rate = value.sampleRate.map { String(format: "%.0f", $0) } ?? "unknown"
            return "\(value.id)/\(value.transport?.rawValue ?? "unknown")/\(rate)Hz"
        }
        let tap = engine.inputTap.map {
            "\(String(format: "%.0f", $0.sampleRate))Hz/\($0.channels)ch"
        } ?? "disposed"
        let reason = stopReason.map { " stop=\($0.rawValue)" } ?? ""
        let error = startErrorCode.map { " code=\($0)" } ?? ""
        return "running=\(engine.running) gen=\(engineGeneration) worker=\(workerGeneration) retry=\(recoveryAttempt) tap=\(tapInstalled):\(tap) input=\(device(engine.defaultInput)) output=\(device(engine.defaultOutput)) frames=\(capturedFrames)\(reason)\(error)"
    }
}
