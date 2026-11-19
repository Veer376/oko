import AVFoundation
import CoreAudio
import Darwin
import Dispatch
import Foundation

struct ProbeError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

func printLine(_ line: String, to stream: FileHandle = .standardOutput) {
    stream.write(Data((line + "\n").utf8))
}

func fourCC(_ code: UInt32) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
    if bytes.allSatisfy({ (32...126).contains($0) }) {
        return "'\(String(decoding: bytes, as: UTF8.self))'"
    }
    return String(format: "0x%08X", code)
}

func readProperty<Value>(
    _ object: AudioObjectID,
    _ selector: AudioObjectPropertySelector,
    named name: String,
    initialValue: Value,
    qualifierSize: UInt32 = 0,
    qualifier: UnsafeRawPointer? = nil
) throws -> Value {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    let expectedSize = UInt32(MemoryLayout<Value>.size)
    var size = expectedSize
    var value = initialValue
    let status = withUnsafeMutablePointer(to: &value) { pointer in
        AudioObjectGetPropertyData(object, &address, qualifierSize, qualifier, &size, pointer)
    }
    guard status == noErr else {
        throw ProbeError(
            "AudioObjectGetPropertyData(\(name), object \(object)) returned " +
                "OSStatus \(status) (\(fourCC(UInt32(bitPattern: status))))"
        )
    }
    guard size == expectedSize else {
        throw ProbeError("\(name) returned \(size) bytes, expected \(expectedSize)")
    }
    return value
}

let systemObject = AudioObjectID(kAudioObjectSystemObject)
let unknownObject = AudioObjectID(kAudioObjectUnknown)

func defaultDevice(_ selector: AudioObjectPropertySelector, named name: String) throws -> AudioObjectID {
    try readProperty(systemObject, selector, named: name, initialValue: unknownObject)
}

func defaultInputDevice() throws -> AudioObjectID {
    try defaultDevice(
        kAudioHardwarePropertyDefaultInputDevice, named: "kAudioHardwarePropertyDefaultInputDevice"
    )
}

func describeDevice(_ device: AudioObjectID) throws -> String {
    guard device != unknownObject else { return "N/A (kAudioObjectUnknown)" }
    let name = try readProperty(
        device, kAudioObjectPropertyName, named: "kAudioObjectPropertyName",
        initialValue: Optional<Unmanaged<CFString>>.none
    )
    guard let name else { throw ProbeError("Device \(device) returned no name") }
    let deviceName = name.takeRetainedValue() as String
    let transport = try readProperty(
        device, kAudioDevicePropertyTransportType, named: "kAudioDevicePropertyTransportType",
        initialValue: UInt32(0)
    )
    let rate = try readProperty(
        device, kAudioDevicePropertyNominalSampleRate, named: "kAudioDevicePropertyNominalSampleRate",
        initialValue: Float64(0)
    )
    let transportName: String
    switch transport {
    case kAudioDeviceTransportTypeBuiltIn: transportName = "Built-in"
    case kAudioDeviceTransportTypeBluetooth: transportName = "Bluetooth"
    case kAudioDeviceTransportTypeBluetoothLE: transportName = "Bluetooth LE"
    case kAudioDeviceTransportTypeUSB: transportName = "USB"
    default: transportName = fourCC(transport)
    }
    return "\(deviceName) [\(transportName), \(rate) Hz, ID \(device)]"
}

func processRunningInput() throws -> String {
    guard #available(macOS 14.2, *) else { return "N/A (requires macOS 14.2)" }
    var pid = getpid()
    let process = try withUnsafePointer(to: &pid) { pointer in
        try readProperty(
            systemObject, kAudioHardwarePropertyTranslatePIDToProcessObject,
            named: "kAudioHardwarePropertyTranslatePIDToProcessObject", initialValue: unknownObject,
            qualifierSize: UInt32(MemoryLayout<pid_t>.size), qualifier: pointer
        )
    }
    guard process != unknownObject else { return "N/A (no audio process object)" }
    let running = try readProperty(
        process, kAudioProcessPropertyIsRunningInput, named: "kAudioProcessPropertyIsRunningInput",
        initialValue: UInt32(0)
    )
    return String(running)
}

func sample(since finished: UInt64) throws {
    for index in 0...6 {
        let deadline = finished + UInt64(index) * 500_000_000
        let now = DispatchTime.now().uptimeNanoseconds
        if now < deadline {
            Thread.sleep(forTimeInterval: Double(deadline - now) / 1_000_000_000)
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - finished) / 1_000_000_000
        let input = try defaultInputDevice()
        let running: String
        if input == unknownObject {
            running = "N/A (no default input device)"
        } else {
            running = try String(readProperty(
                input, kAudioDevicePropertyDeviceIsRunningSomewhere,
                named: "kAudioDevicePropertyDeviceIsRunningSomewhere", initialValue: UInt32(0)
            ))
        }
        let process = try processRunningInput()
        let output = try defaultDevice(
            kAudioHardwarePropertyDefaultOutputDevice, named: "kAudioHardwarePropertyDefaultOutputDevice"
        )
        let elapsed = String(format: "%.3f", seconds)
        printLine("SAMPLE\t\(elapsed)\t\(running)\t\(process)\t\(try describeDevice(input))\t\(try describeDevice(output))")
    }
}

func step<Value>(_ name: String, _ action: () throws -> Value) throws -> Value {
    printLine("STEP\t\(name)")
    let started = DispatchTime.now().uptimeNanoseconds
    let result = Result(catching: action)
    let finished = DispatchTime.now().uptimeNanoseconds
    let milliseconds = Double(finished - started) / 1_000_000
    printLine("ELAPSED_MS\t\(String(format: "%.3f", milliseconds))")
    let value = try result.get()
    try sample(since: finished)
    return value
}

func runProbe() throws {
    printLine("SAMPLE fields: seconds since step, default input running anywhere, process running input, default input, default output")
    try step("1 Baseline") {}
    guard try defaultInputDevice() != unknownObject else {
        throw ProbeError("kAudioHardwarePropertyDefaultInputDevice returned kAudioObjectUnknown")
    }

    let (engine, input) = try step("2 Create AVAudioEngine and access inputNode") {
        let engine = AVAudioEngine()
        return (engine, engine.inputNode)
    }
    var tapInstalled = false
    defer {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            input.removeTap(onBus: 0)
            engine.reset()
        }
    }

    try step("3 Read input and output formats") {
        _ = input.inputFormat(forBus: 0)
        _ = input.outputFormat(forBus: 0)
    }
    try step("4 Install tap") {
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
            throw ProbeError("Cannot install tap with input format \(format)")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { _, _ in }
        tapInstalled = true
    }
    try step("5 Prepare engine") { engine.prepare() }

    let authorization = AVCaptureDevice.authorizationStatus(for: .audio)
    if authorization == .authorized {
        try step("6a Start engine (positive control)") { try engine.start() }
        try step("6b Stop engine") { engine.stop() }
    } else {
        let status: String
        switch authorization {
        case .notDetermined: status = "notDetermined"
        case .restricted: status = "restricted"
        case .denied: status = "denied"
        default: status = "unknown (\(authorization.rawValue))"
        }
        printLine("SKIPPED\t6 Positive control\tAudio authorization is \(status)")
    }

    try step("7 Remove tap and reset engine") {
        input.removeTap(onBus: 0)
        engine.reset()
        tapInstalled = false
    }
}

do {
    try runProbe()
} catch {
    printLine("ERROR\t\(error)", to: .standardError)
    exit(EXIT_FAILURE)
}
