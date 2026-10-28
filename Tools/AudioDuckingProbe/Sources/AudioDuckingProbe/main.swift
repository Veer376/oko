import AppKit
import AVFoundation
import AudioDucking
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
if args.contains("--help") || (!args.isEmpty && !args.contains("--live") && !args.contains("--manual")) {
    print("""
    AudioDuckingProbe [--manual] | --live [--duration 15] [--scenario overlap|rapid|hold] [--reference-tone] [--log PATH]
    Plain launch opens Start/Stop controls without audio or a permission request.
    --live explicitly starts a scheduled run. --help performs no audio access.
    """)
    exit(0)
}
func option(_ key: String, default fallback: String) -> String {
    guard let index = args.firstIndex(of: key) else { return fallback }
    guard index + 1 < args.count else { print("Missing value for \(key)"); exit(2) }
    return args[index + 1]
}
let automaticRun = args.contains("--live")
let scenario = option("--scenario", default: "overlap")
let duration = Double(option("--duration", default: "15")) ?? .nan
guard ["overlap", "rapid", "hold"].contains(scenario), duration.isFinite,
      duration >= 3, duration <= 60 else { print("Invalid scenario/duration (3...60 seconds)"); exit(2) }

final class EventLog: @unchecked Sendable {
    // Only AudioDuckingRuntime's serial queue writes after initialization.
    private let handle: FileHandle
    init(path: String) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
    func write(_ event: AudioDuckingEvent) throws {
        var data = try JSONEncoder().encode(event); data.append(0x0A)
        try handle.write(contentsOf: data)
    }
}

@available(macOS 14.2, *)
@MainActor
final class ProbeApp: NSObject, NSApplicationDelegate {
    private enum Activity { case idle, running(UUID), stopping(UUID, quit: Bool), cleanupFailed(UUID, quit: Bool), closed }
    private var activity = Activity.idle
    private var runner: AudioDuckingRuntime?
    private var tone: AVAudioEngine?
    private var tonePlayer: AVAudioPlayerNode?
    private var tasks: [Task<Void, Never>] = []
    private var signals: [DispatchSourceSignal] = []
    private var window: NSWindow?
    private let status = NSTextField(wrappingLabelWithString: "Ready. No audio access until you start a test.")
    private let logLocation = NSTextField(wrappingLabelWithString: "A fresh local log is saved for each run.")
    private let startButton = NSButton(title: "Start test", target: nil, action: nil)
    private let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    private let mode = NSPopUpButton()
    private let reference = NSButton(checkboxWithTitle: "Reference tone", target: nil, action: nil)
    private var failureText: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let instructions = NSTextField(wrappingLabelWithString:
            "Separate test app — Companion is unchanged.\n\nPlay music or a browser video, then start. Music should get quieter while the reference tone stays steady. It should return to normal when the test stops.\n\nNo microphone recording. macOS may request system-audio permission.")
        instructions.frame = NSRect(x: 20, y: 215, width: 420, height: 145)
        mode.addItems(withTitles: ["Overlap", "Rapid presses", "Hold"])
        mode.selectItem(at: ["overlap", "rapid", "hold"].firstIndex(of: scenario) ?? 0)
        mode.frame = NSRect(x: 20, y: 178, width: 205, height: 28)
        reference.state = !automaticRun || args.contains("--reference-tone") ? .on : .off
        reference.frame = NSRect(x: 245, y: 178, width: 195, height: 28)
        startButton.title = "Start \(Int(duration))-second test"
        startButton.target = self; startButton.action = #selector(startTest)
        startButton.frame = NSRect(x: 20, y: 136, width: 205, height: 32)
        stopButton.target = self; stopButton.action = #selector(stopTest)
        stopButton.frame = NSRect(x: 245, y: 136, width: 110, height: 32)
        stopButton.isEnabled = false
        status.frame = NSRect(x: 20, y: 58, width: 420, height: 68)
        logLocation.frame = NSRect(x: 20, y: 12, width: 420, height: 40)
        logLocation.font = .systemFont(ofSize: 10); logLocation.isSelectable = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Companion Audio Ducking Probe"; window.isReleasedWhenClosed = false
        for view in [instructions, mode, reference, startButton, stopButton, status, logLocation] {
            window.contentView?.addSubview(view)
        }
        window.center(); window.makeKeyAndOrderFront(nil); self.window = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in self?.endRun(quit: true) }
            source.resume(); signals.append(source)
        }
        if automaticRun { startTest() }
    }

    @objc private func startTest() {
        guard case .idle = activity else { return }
        let id = UUID()
        do {
            let path = args.contains("--log") ? option("--log", default: "") :
                FileManager.default.temporaryDirectory.appendingPathComponent("companion-ducking-\(id).jsonl").path
            let log = try EventLog(path: path)
            failureText = nil; activity = .running(id)
            updateControls(busy: true); logLocation.stringValue = path
            status.stringValue = "Preparing. If macOS asks, allow this probe's system-audio access."
            if reference.state == .on { try startReferenceTone() }
            let runner = AudioDuckingRuntime { [weak self] event in
                try log.write(event)
                Task { @MainActor [weak self] in self?.receive(event, id: id) }
            }
            self.runner = runner
            let recording = DuckingOwnership.Token(.recording), playback = DuckingOwnership.Token(.playback)
            runner.acquire(recording)
            switch mode.indexOfSelectedItem {
            case 0:
                after(duration / 3) { runner.acquire(playback); runner.release(recording) }
                after(2 * duration / 3) { runner.release(playback) }
            case 1:
                runner.release(recording)
                for index in 0..<10 {
                    let token = DuckingOwnership.Token(index.isMultiple(of: 2) ? .recording : .playback)
                    after(Double(index) * 0.15 + 0.1) { runner.acquire(token) }
                    after(Double(index) * 0.15 + 0.13) { runner.release(token) }
                }
            default: after(duration - 0.5) { runner.release(recording) }
            }
            after(duration) { [weak self] in self?.endRun(quit: automaticRun) }
        } catch {
            tonePlayer?.stop(); tone?.stop(); tonePlayer = nil; tone = nil
            activity = .idle; updateControls(busy: false)
            status.stringValue = "Could not start: \(error)"
            if automaticRun { exit(2) }
        }
    }

    private func receive(_ event: AudioDuckingEvent, id: UUID) {
        guard case .running(let current) = activity, current == id else { return }
        switch event.name {
        case "failure", "cleanupFailed":
            failureText = event.message ?? event.name
            status.stringValue = "Test stopped: \(failureText!)"
            endRun(quit: automaticRun)
        case "audioHealth" where (event.fault ?? 0) == 0 && (event.frames ?? 0) > 0:
            status.stringValue = "Audio is flowing. Check music loudness and the reference tone."
        case "restoring": status.stringValue = "Returning other audio to its normal level…"
        case "nativeStopped": status.stringValue = "Interception stopped. Check that music is back to normal."
        default: break
        }
    }
    @objc private func stopTest() { endRun(quit: false) }
    private func endRun(quit: Bool) {
        let id: UUID
        switch activity {
        case .running(let current): id = current; activity = .stopping(current, quit: quit)
        case .cleanupFailed(let current, let pendingQuit): id = current; activity = .stopping(current, quit: pendingQuit || quit)
        case .stopping(let current, let pendingQuit):
            activity = .stopping(current, quit: pendingQuit || quit); return
        case .idle:
            if quit { activity = .closed; NSApplication.shared.terminate(nil) }; return
        case .closed: return
        }
        tasks.forEach { $0.cancel() }; tasks.removeAll(); stopButton.isEnabled = false
        guard let runner else {
            tonePlayer?.stop(); tone?.stop(); activity = .idle; updateControls(busy: false)
            if quit { activity = .closed; NSApplication.shared.terminate(nil) }; return
        }
        runner.finish { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, case .stopping(let current, let pendingQuit) = self.activity, current == id else { return }
                self.tonePlayer?.stop(); self.tone?.stop(); self.tonePlayer = nil; self.tone = nil
                guard result.resourcesReleased else {
                    // Keep the owner and callback memory alive. A new test must never
                    // create another tap over a failed native teardown.
                    self.activity = .cleanupFailed(id, quit: pendingQuit)
                    self.startButton.isEnabled = false; self.stopButton.isEnabled = true
                    self.status.stringValue = "Audio cleanup failed. Start is disabled; press Stop to retry. If needed, force quit only this probe and report the log."
                    return
                }
                self.runner = nil; self.activity = .idle; self.updateControls(busy: false)
                self.status.stringValue = result.passed ? "Test finished. Listening and restoration still need your confirmation." :
                    "Test failed: \(self.failureText ?? result.failure ?? "Inspect the log")"
                if pendingQuit {
                    self.activity = .closed
                    if automaticRun && !result.passed { exit(1) }
                    NSApplication.shared.reply(toApplicationShouldTerminate: true)
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }
    private func updateControls(busy: Bool) {
        startButton.isEnabled = !busy; stopButton.isEnabled = busy
        mode.isEnabled = !busy; reference.isEnabled = !busy
    }
    private func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        tasks.append(Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }; action()
        })
    }
    private func startReferenceTone() throws {
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 { for frame in 0..<48_000 {
            buffer.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 48_000)) * 0.025
        } }
        // Playback only; inputNode is never accessed.
        engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.scheduleBuffer(buffer, at: nil, options: .loops,
            completionCallbackType: .dataConsumed) { (_: AVAudioPlayerNodeCompletionCallbackType) in }
        player.play(); tone = engine; tonePlayer = player
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil); return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if case .closed = activity { return .terminateNow }
        if case .idle = activity { activity = .closed; return .terminateNow }
        endRun(quit: true); return .terminateLater
    }
}

if #available(macOS 14.2, *) {
    signal(SIGPIPE, SIG_IGN)
    let application = NSApplication.shared, delegate = ProbeApp()
    application.setActivationPolicy(.regular); application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
} else { print("Requires macOS 14.2+"); exit(2) }
