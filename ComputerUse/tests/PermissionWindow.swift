import AppKit
import Darwin

// Signed permission acceptance launches two copies under distinct temporary
// bundle IDs. Neither app activates, receives input, nor opens a document.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSPanel(contentRect: .init(x: 80, y: 80, width: 240, height: 90),
                     styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
window.title = "Oko disposable permission window"
window.collectionBehavior = [.canJoinAllApplications, .moveToActiveSpace, .ignoresCycle]
window.hidesOnDeactivate = false
window.contentView = NSTextField(labelWithString: "Permission fixture")
window.orderFrontRegardless()
if let owner = CommandLine.arguments.dropFirst().first.flatMap(Int32.init) {
    _ = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        if kill(owner, 0) != 0 { NSApplication.shared.terminate(nil) }
    }
}
// Crash/timeout cleanup is also bounded if the test host disappears.
DispatchQueue.main.asyncAfter(deadline: .now() + 180) { NSApplication.shared.terminate(nil) }
app.run()
