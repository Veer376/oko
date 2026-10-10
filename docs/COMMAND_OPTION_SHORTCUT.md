# Command + Option push-to-talk shortcut

**Current shortcut:** Hold **Command (⌘) + Option (⌥)**, on either side of the keyboard and in either order. Release either key to finish speaking. The shortcut is modifier-only; there is no Space key.

## Implementation

The app uses one AppKit global `NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged)` observer and one local monitor. Both observe modifier transitions without suppressing input, reading typed keys, or taking focus. A small `ModifierHotkeyLatch` translates the pair into exactly one press and one release. The existing voice capture, Gemini, Groq, Codex, pill and menu actions are unchanged.

Apple documents that global key-related event monitors require **Accessibility trust**. This is not the Input Monitoring permission required by the previous Core Graphics approach. If the app menu says **Allow Accessibility to use global shortcut**, click **Allow Accessibility**, enable Companion under **System Settings → Privacy & Security → Accessibility**, and press **Retry** (or relaunch Xcode's app). When running under Xcode, you may also need to authorize Xcode.

This uses modifier-only monitoring because Carbon hotkeys and the old KeyboardShortcuts registration require a nonmodifier key. If permission is denied, the app does not silently activate an alternative shortcut.

## Acceptance checks

- Press left Command then left Option; release either. Repeat in reverse order.
- Press right Command then right Option; release either. Mixed left/right key combinations also work.
- Press Command alone or Option alone: nothing should start.
- Repeat rapid press/release 20 times. Reset while holding both keys must prevent immediate reactivation until the keys are released.
- Test with Finder or a browser focused, then with the Companion menu open; the pill should not steal input focus.
- Check after sleep/wake. If no shortcut events arrive, confirm Accessibility permission and use Retry.

Automated tests exercise both key orders, all physical side combinations, exact modifier requirements, repeated events, resets, recovery and 200 rapid cycles. **Real OS permission and physical keyboard delivery still require human acceptance.**

Sources: [Apple global monitor](https://developer.apple.com/documentation/appkit/nsevent/addglobalmonitorforevents%28matching%3Ahandler%3A%29) and [Apple event monitoring guide](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/MonitoringEvents/MonitoringEvents.html).
