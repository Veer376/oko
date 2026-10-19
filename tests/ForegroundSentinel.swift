import AppKit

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
    init(directory: URL) { self.directory = directory; super.init() }
    func record(_ kind: String) {
        sequence += 1
        events.append(["sequence": sequence, "kind": kind, "at": Date().timeIntervalSince1970])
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
    func noteInput() { inputEvents += 1; record("inputEvent") }
    func tick() {
        let point = NSEvent.mouseLocation
        pointerMaxDistance = max(pointerMaxDistance, hypot(point.x - pointerOrigin.x, point.y - pointerOrigin.y))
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
            case "quit": NSApplication.shared.terminate(nil)
            default: break
            }
            record("command:" + (command["action"] as? String ?? "unknown"))
        }
        publish()
    }
    func publish() {
        guard field != nil else { return }
        let pointer = NSEvent.mouseLocation
        let editor = field.currentEditor()
        let state: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier,
            "active": NSApplication.shared.isActive, "key": window.isKeyWindow,
            "text": editor?.string ?? field.stringValue, "inputEvents": inputEvents,
            "selection": editor.map { [$0.selectedRange.location, $0.selectedRange.length] } ?? [],
            "lastCommand": lastCommand, "sequence": sequence, "events": events,
            "pointer": [pointer.x, pointer.y], "pointerMaxDistance": pointerMaxDistance,
            "at": Date().timeIntervalSince1970]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
        }
    }
    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate(); record("terminated") }
}

@MainActor
final class SentinelApplication: NSApplication {
    weak var oracle: ForegroundSentinel?
    override func sendEvent(_ event: NSEvent) {
        if [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel].contains(event.type) {
            oracle?.noteInput()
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
