# M0 native prototype — run and verify

> Historical M0 steps below show the original Control+Shift+Space shortcut. For the current **Command + Option** combination and its permission-free polling implementation, see [current shortcut guide](../../voice/COMMAND_OPTION_SHORTCUT.md).

**Prototype scope:** global keyboard shortcut plus non-activating, click-through floating pill. There is no audio capture, screenshot collection, AI request or Accessibility tool.

## Build

Requires macOS 14+, Xcode 27 and XcodeGen.

```sh
cd /Users/aryaveer/Projects/mac-voice-companion
xcodegen generate
open MacVoiceCompanion.xcodeproj
```

Select scheme `MacVoiceCompanion`, select **My Mac**, run with Command-R. Since M0 requests no protected device permissions, there should be no mic/screen/accessibility dialog. Xcode signing may be needed for later permission-based milestones; use a stable bundle identity.

Run automatic tests:

```sh
xcodebuild -project MacVoiceCompanion.xcodeproj \
  -scheme MacVoiceCompanion -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath DerivedData \
  CODE_SIGNING_ALLOWED=NO test
```

## Manual acceptance checklist (not yet claimed to pass)

- [ ] Menu bar shows Companion (waveform icon), with no Dock icon.
- [ ] Default shortcut is **Control + Shift + Space**. Hold it: capsule appears by pointer and says **Shortcut active**.
- [ ] Release: capsule says **Shortcut received**, then disappears shortly afterward.
- [ ] Repeated key presses never leave stuck capsule. Test 20 times, including quick re-press while previous acknowledgment is visible.
- [ ] Open Chrome or Finder and test; keyboard focus remains in that app.
- [ ] Click exactly where capsule is visible: original underlying app should still receive the click. Try with the pointer moving under it.
- [ ] Trigger near screen corners, Dock, menu bar, another display and a fullscreen Space; capsule stays onscreen.
- [ ] Record a different shortcut in the menu and repeat. If a shortcut is intercepted elsewhere, the menu's last-event label won't change; choose another shortcut.
- [ ] Press Preview pill in the menu to verify the overlay independently of shortcut registration; press Reset to force-hide.
- [ ] Suspend/lock Mac during test only if convenient; stuck shortcut should clear on wake. The 20-second hold safety fallback is intentionally bounded.
- [ ] Verify light/dark appearances, macOS Reduce Motion setting and high-resolution display text.

## If it doesn't work

- Preview succeeds but hotkey fails: investigate keyboard layout, system shortcut conflicts or third-party app interception; don't start debugging the pill.
- Shortcut event registers but pill doesn't show: inspect app window visibility/Spaces or focus/placement code.
- Shortcut and Preview both fail: confirm app launched with the correct scheme and that it has a visible menu bar icon.
- Pill blocks mouse input: fail M0; inspect the panel's `ignoresMouseEvents`, `canBecomeKey`, window level and SwiftUI hosting behavior.

## Test results

First automated run on 2026-10-10: **8 tests passed** (state transitions, stale completion/timeout rejection, display-edge placement and panel click-through/focus invariants). This is not an OS-level hotkey delivery or cross-application input validation.

An offscreen SwiftUI render of the **actual `PillView`** was inspected and saved as [pill-m0-preview.png](../../../evaluations/evidence/ui-previews/pill-m0-preview.png). Visual preview does not establish live animation or window focus behavior.
