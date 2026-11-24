// A disposable work window for the canvas web view proof (scripts/test-integration.sh native-canvas).
// It stands in for the app the user is working in: it takes the front with a text field focused and
// logs every activation, key-window change, click and key press, so the test can tell whether the
// canvas panel beside it ever took the keyboard or caught a click meant for this window.
//
//   CanvasWorkWindow <log> <x> <y> <w> <h> <owner pid>     frame in AppKit screen points
//
//   log lines, one per event:  <seconds since boot> <event> [x y | characters]
//     launched · active · inactive · key · unkey · click x y · key-down characters
import AppKit
import Darwin

let arguments = CommandLine.arguments
guard arguments.count >= 7, let x = Double(arguments[2]), let y = Double(arguments[3]),
      let w = Double(arguments[4]), let h = Double(arguments[5]), let owner = Int32(arguments[6]) else {
    FileHandle.standardError.write(Data("usage: CanvasWorkWindow <log> <x> <y> <w> <h> <owner pid>\n".utf8))
    exit(2)
}
FileManager.default.createFile(atPath: arguments[1], contents: nil)
guard let log = FileHandle(forWritingAtPath: arguments[1]) else { exit(1) }

func record(_ line: String) {
    log.write(Data("\(String(format: "%.6f", ProcessInfo.processInfo.systemUptime)) \(line)\n".utf8))
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let window = NSWindow(contentRect: NSRect(x: x, y: y, width: w, height: h),
                      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
window.title = "Oko canvas proof: work window"
let field = NSTextField(frame: NSRect(x: 24, y: h - 64, width: min(w - 48, 420), height: 28))
field.placeholderString = "Keys typed here are logged"
window.contentView?.addSubview(field)
window.makeFirstResponder(field)

let center = NotificationCenter.default
center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in record("active") }
center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in record("inactive") }
center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in record("key") }
center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { _ in record("unkey") }
NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
    let p = NSEvent.mouseLocation
    record("click \(Int(p.x.rounded())) \(Int(p.y.rounded()))")
    return event
}
NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
    record("key-down \(event.charactersIgnoringModifiers ?? "")")
    return event
}

// Ends with the test host, or after ten minutes whatever happens.
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
    if kill(owner, 0) != 0 { exit(0) }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 600) { exit(0) }

record("launched")
window.makeKeyAndOrderFront(nil)
app.activate()
app.run()
