import AppKit

/// Queue-confined timing only; never accesses AppKit or input. Each observation
/// owns a fresh instance. stop() drains in-flight work before returning its trace.
private final class ObservationHeartbeat: @unchecked Sendable {
    private let queue = DispatchQueue(label: "companion.sentinel.heartbeat", qos: .userInitiated)
    private let timer: DispatchSourceTimer
    private var running = true
    private var uptimes: [Double] = []
    private var dropped = 0
    init(strict: Bool) {
        timer = DispatchSource.makeTimerSource(flags: strict ? .strict : [], queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            if self.uptimes.count < 4096 {
                self.uptimes.append(ProcessInfo.processInfo.systemUptime * 1000)
            } else { self.dropped += 1 }
        }
        timer.resume()
    }
    func stop() -> ([Double], Int) {
        timer.cancel()
        return queue.sync {
            running = false
            return (uptimes, dropped)
        }
    }
    deinit { timer.cancel() }
}

/// Disposable foreground oracle; records only its own events and global pointer coordinates.
@MainActor
final class ForegroundSentinel: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
    let directory: URL
    var window: NSWindow!
    var field: NSTextField!
    var events: [[String: Any]] = []
    var sequence = 0
    var lastCommand = ""
    var timer: Timer?
    var pointerOrigin = NSEvent.mouseLocation
    var pointerMaxDistance = 0.0
    var inputEvents = 0
    private var eventsDropped = 0
    private var observationID: String?
    private var samples: [[String: Any]] = []
    private var observedEvents: [[String: Any]] = []
    private var samplesDropped = 0
    private var observationEventsDropped = 0
    private var lastSampleUptime: Double?
    private var maxSampleGapMs = 0.0
    private var observationStarted = 0.0
    private var lastPublished = 0.0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var observationStatus = "not_started"
    private var observationExport = ""
    private var observationInputCounts: [String: Int] = [:]
    private var observationActivity: NSObjectProtocol?
    private var observationActivityRequested = false
    private var tickWorkMs: [Double] = []
    private var tickWorkDropped = 0
    private var heartbeat: ObservationHeartbeat?
    private var heartbeatStrict = false
    private var samplingTimer: DispatchSourceTimer?
    private var strictSamplingRequested = false
    init(directory: URL) { self.directory = directory; super.init() }
    func record(_ kind: String) {
        sequence += 1
        let entry: [String: Any] = ["sequence": sequence, "kind": kind, "at": Date().timeIntervalSince1970,
                                   "uptimeMs": ProcessInfo.processInfo.systemUptime * 1000]
        events.append(entry)
        if events.count > 512 { eventsDropped += events.count - 512; events.removeFirst(events.count - 512) }
        if observationID != nil {
            observedEvents.append(entry)
            if observedEvents.count > 512 {
                observationEventsDropped += observedEvents.count - 512
                observedEvents.removeFirst(observedEvents.count - 512)
            }
        }
        publish()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 340, y: 620, width: 450, height: 160),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Companion Foreground Sentinel"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 450, height: 160))
        let label = NSTextField(labelWithString: "Disposable foreground preservation oracle")
        label.frame = NSRect(x: 20, y: 110, width: 410, height: 24)
        field = NSTextField(string: "SENTINEL must remain untouched 👋")
        field.frame = NSRect(x: 20, y: 50, width: 410, height: 32)
        field.delegate = self
        view.addSubview(label); view.addSubview(field); window.contentView = view
        timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(field)
        record("launched")
    }
    func applicationDidBecomeActive(_ notification: Notification) { record("becameActive") }
    func applicationDidResignActive(_ notification: Notification) { record("resignedActive") }
    func windowDidBecomeKey(_ notification: Notification) { record("becameKey") }
    func windowDidResignKey(_ notification: Notification) { record("resignedKey") }
    func controlTextDidChange(_ notification: Notification) { record("textChanged") }
    func noteInput(_ event: NSEvent) {
        inputEvents += 1
        if observationID != nil { observationInputCounts[String(describing: event.type), default: 0] += 1 }
        record("inputEvent")
    }
    private func beginObservation(_ id: String, keepResponsive: Bool, strictHeartbeat: Bool, strictSampling: Bool) {
        guard observationID == nil, UUID(uuidString: id) != nil else { return }
        observationID = id; samples.removeAll(); observedEvents.removeAll()
        heartbeatStrict = strictHeartbeat
        heartbeat = ObservationHeartbeat(strict: strictHeartbeat)
        strictSamplingRequested = strictSampling
        if strictSampling {
            // A single active main sampler: park the ordinary idle timer while
            // the bounded strict source owns observation. Fence queued handlers.
            timer?.fireDate = .distantFuture
            let source = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
            source.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(1))
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.observationID == id else { return }
                    self.tick()
                }
            }
            samplingTimer = source
            source.resume()
        }
        tickWorkMs.removeAll(); tickWorkDropped = 0
        observationActivityRequested = keepResponsive
        if keepResponsive {
            observationActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Bounded disposable computer-use observation")
        }
        samplesDropped = 0; observationEventsDropped = 0; lastSampleUptime = nil
        maxSampleGapMs = 0; observationInputCounts.removeAll()
        observationStarted = ProcessInfo.processInfo.systemUptime
        observationStatus = "recording"; observationExport = ""
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let eventName = note.name.rawValue
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier ?? 0
                MainActor.assumeIsolated {
                    guard let self, self.observationID == id else { return }
                    self.record("workspace:\(eventName):pid:\(pid)")
                }
            })
        }
        record("observationStarted")
        sampleObservation()
    }
    private func sampleObservation() {
        guard observationID != nil else { return }
        let uptime = ProcessInfo.processInfo.systemUptime * 1000
        if let lastSampleUptime { maxSampleGapMs = max(maxSampleGapMs, uptime - lastSampleUptime) }
        lastSampleUptime = uptime
        let point = NSEvent.mouseLocation
        let frontmostPid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let sampleWorkMs = ProcessInfo.processInfo.systemUptime * 1000 - uptime
        samples.append(["uptimeMs": uptime, "wallMs": Date().timeIntervalSince1970 * 1000,
                        "frontmostPid": frontmostPid, "sampleWorkMs": sampleWorkMs,
                        "sentinelActive": NSApp.isActive, "sentinelKey": window.isKeyWindow,
                        "appHidden": NSApp.isHidden, "windowVisible": window.isVisible,
                        "windowMiniaturized": window.isMiniaturized,
                        "windowOcclusionVisible": window.occlusionState.contains(.visible),
                        "pointer": [point.x, point.y]])
        if samples.count > 4096 { samplesDropped += samples.count - 4096; samples.removeFirst(samples.count - 4096) }
    }
    private func endObservation(_ reason: String) {
        guard let id = observationID else { return }
        sampleObservation(); record("observationEnded:" + reason)
        let (heartbeatUptimes, heartbeatDropped) = heartbeat?.stop() ?? ([], 0)
        heartbeat = nil
        samplingTimer?.cancel(); samplingTimer = nil
        timer?.fireDate = Date(timeIntervalSinceNow: 0.01)
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        if let observationActivity { ProcessInfo.processInfo.endActivity(observationActivity) }
        observationActivity = nil
        let report: [String: Any] = ["id": id, "pid": ProcessInfo.processInfo.processIdentifier,
            "startedUptimeMs": observationStarted * 1000, "endedUptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
            "reason": reason, "samples": samples, "events": observedEvents,
            "samplesDropped": samplesDropped, "eventsDropped": observationEventsDropped,
            "maxSampleGapMs": maxSampleGapMs, "ownInputCounts": observationInputCounts,
            "activityRequested": observationActivityRequested, "activityReleased": observationActivity == nil,
            "tickWorkMs": tickWorkMs, "tickWorkDropped": tickWorkDropped,
            "heartbeatUptimeMs": heartbeatUptimes, "heartbeatDropped": heartbeatDropped,
            "heartbeatStopped": heartbeat == nil, "heartbeatStrict": heartbeatStrict,
            "strictSamplingRequested": strictSamplingRequested, "strictSamplingStopped": samplingTimer == nil,
            "inputCoverage": "Sentinel's own events only; no global keyboard or mouse event tap",
            "pointerCoverage": "10ms requested sampling; shorter excursions may be missed"]
        let filename = "observation-\(id).json"
        observationID = nil
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
            observationStatus = reason == "requested" ? "completed" : "ended_" + reason
            observationExport = filename
        } catch { observationStatus = "export_failed" }
        samples.removeAll(); observedEvents.removeAll()
    }
    func tick() {
        let tickStarted = ProcessInfo.processInfo.systemUptime
        let tickObservationID = observationID
        defer {
            // Only complete callbacks wholly inside this observation contribute.
            if let tickObservationID, observationID == tickObservationID {
                tickWorkMs.append((ProcessInfo.processInfo.systemUptime - tickStarted) * 1000)
                if tickWorkMs.count > 4096 { tickWorkDropped += 1; tickWorkMs.removeFirst() }
            }
        }
        let point = NSEvent.mouseLocation
        pointerMaxDistance = max(pointerMaxDistance, hypot(point.x - pointerOrigin.x, point.y - pointerOrigin.y))
        sampleObservation()
        if observationID != nil, ProcessInfo.processInfo.systemUptime - observationStarted > 30 { endObservation("deadline") }
        let path = directory.appendingPathComponent("command.json")
        if let data = try? Data(contentsOf: path),
           let command = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let id = command["id"] as? String, id != lastCommand {
            lastCommand = id
            switch command["action"] as? String {
            case "focus":
                NSApplication.shared.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil); window.makeFirstResponder(field)
            case "baseline": pointerOrigin = point; pointerMaxDistance = 0
            case "shareStageWithApplications":
                // Opt-in disposable observer setup; leaves system Stage Manager unchanged.
                if #available(macOS 13.0, *) { window.collectionBehavior.insert(.canJoinAllApplications) }
                record("sharedApplicationSets")
            case "yieldToFixture":
                // Positive-control setup only. Never yield to an arbitrary app
                // or treat an unsuccessful activation request as protection.
                if #available(macOS 14.0, *), NSApp.isActive,
                   let pid = command["pid"] as? Int32,
                   let target = NSRunningApplication(processIdentifier: pid),
                   target.bundleIdentifier == "dev.macvoicecompanion.computeruse.fixture" {
                    NSApp.yieldActivation(to: target)
                    record("activationYielded:pid:\(pid)")
                } else { record("activationYieldRefused") }
            case "beginObservation": beginObservation(id,
                keepResponsive: command["keepResponsive"] as? Bool ?? false,
                strictHeartbeat: command["strictHeartbeat"] as? Bool ?? false,
                strictSampling: command["strictSampling"] as? Bool ?? false)
            case "endObservation": endObservation("requested")
            case "stallObservationMainThread":
                // Fixed-duration positive control for this disposable observer only.
                if observationID != nil {
                    record("mainThreadStallStarted")
                    Thread.sleep(forTimeInterval: 0.12)
                    record("mainThreadStallEnded")
                }
            case "quit": NSApplication.shared.terminate(nil)
            default: break
            }
            record("command:" + (command["action"] as? String ?? "unknown"))
        }
        // Sampling stays at 10ms; avoid rewriting a growing trace. Publish
        // bounded status at 100ms while observing, plus event/command receipts.
        let now = ProcessInfo.processInfo.systemUptime
        if observationID == nil || now - lastPublished >= 0.1 { publish() }
    }
    func publish() {
        guard field != nil else { return }
        lastPublished = ProcessInfo.processInfo.systemUptime
        let pointer = NSEvent.mouseLocation
        let editor = field.currentEditor()
        let state: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier,
            "active": NSApplication.shared.isActive, "key": window.isKeyWindow,
            "windowCollectionBehavior": window.collectionBehavior.rawValue,
            "text": editor?.string ?? field.stringValue, "inputEvents": inputEvents,
            "selection": editor.map { [$0.selectedRange.location, $0.selectedRange.length] } ?? [],
            "lastCommand": lastCommand, "sequence": sequence, "events": events,
            "eventsDropped": eventsDropped, "clockUptimeMs": ProcessInfo.processInfo.systemUptime * 1000,
            "observation": ["id": observationID ?? "", "status": observationStatus,
                "export": observationExport, "sampleCount": samples.count,
                "activityActive": observationActivity != nil, "strictSamplingActive": samplingTimer != nil,
                "samplesDropped": samplesDropped, "eventsDropped": observationEventsDropped,
                "maxSampleGapMs": maxSampleGapMs],
            "pointer": [pointer.x, pointer.y], "pointerMaxDistance": pointerMaxDistance,
            "at": Date().timeIntervalSince1970]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate(); endObservation("terminated"); record("terminated")
    }
}

@MainActor
final class SentinelApplication: NSApplication {
    weak var oracle: ForegroundSentinel?
    override func sendEvent(_ event: NSEvent) {
        if [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel].contains(event.type) {
            oracle?.noteInput(event)
        }
        super.sendEvent(event)
    }
}
guard CommandLine.arguments.count == 2 else { fatalError("Expected disposable oracle directory") }
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let application = SentinelApplication.shared as! SentinelApplication
let delegate = ForegroundSentinel(directory: directory)
application.oracle = delegate
application.setActivationPolicy(.regular); application.delegate = delegate
application.run()
