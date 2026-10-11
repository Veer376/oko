import Carbon
import Foundation

/// Control+Shift+P. Carbon hot keys work while
/// another app owns focus and don't require Accessibility / Input Monitoring.
@MainActor
final class ResponseHotkeyMonitor {
    // Carbon's opaque handles are only touched during main-thread install or
    // teardown. Nonisolated deinit in Swift 6 needs explicit unsafe isolation.
    nonisolated(unsafe) private var hotkey: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandler: EventHandlerRef?
    private let onToggle: @MainActor () -> Void
    var isRegistered: Bool { hotkey != nil }

    init(onToggle: @escaping @MainActor () -> Void) {
        self.onToggle = onToggle
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed))
        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                let monitor = Unmanaged<ResponseHotkeyMonitor>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { monitor.onToggle() }
                return noErr
            },
            1, &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard installed == noErr else {
            NSLog("Companion: response shortcut event handler failed (%d)", installed)
            return
        }
        let keyID = EventHotKeyID(signature: 0x4D564350, id: 1) // MVCP
        let registered = RegisterEventHotKey(
            UInt32(kVK_ANSI_P), UInt32(controlKey | shiftKey),
            keyID, GetApplicationEventTarget(), 0, &hotkey)
        if registered != noErr {
            NSLog("Companion: Control+Shift+P shortcut registration failed (%d)", registered)
        } else {
            NSLog("Companion: Control+Shift+P shortcut registered")
        }
    }

    deinit {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
