# Command + Option push-to-talk — current design

**Shortcut:** hold either Command (⌘) and either Option (⌥) together for approximately 120 ms; release either to stop recording. Holding Shift or Control at the same time disqualifies the chord.

## Why this replaced the event monitors

The earlier AppKit global event monitor required Accessibility trust; a subsequent fallback used a passive Core Graphics event tap requiring Input Monitoring or Accessibility. On the development machine the TCC service logged **“Failed to match existing code requirement”** for Companion, and the user repeatedly saw permission prompts without receiving keyboard events.

The current implementation observes only the global modifier state maintained by the current macOS login session using `CGEventSource.flagsState(.combinedSessionState)`. It polls every 25 ms. It **does not** request Accessibility permission, Input Monitoring permission, event taps, key-down events, keycodes, or typed text. Apple's [CGEventSourceStateID documentation](https://developer.apple.com/documentation/coregraphics/cgeventsourcestateid) describes the combined session state used by this API.

This is a targeted workaround for the permission-gated event pipeline, not proof that all macOS setups report global flags identically. Apple does not document a guarantee that this API works for every restricted environment. The menu displays the **actual observed modifier state** to make failures diagnosable.

## Runtime sequence

1. The monitor starts after app initialization, observing the current modifier state. It will not start if the chord was already held before launch.
2. The first exact chord sample silences speech without cancelling agent/tool work. Both Command and Option must remain active for approximately 120 ms before the monitor sends the recording callback. Releasing earlier records/submits nothing.
3. Releasing either modifier or pressing Shift/Control causes exactly one release callback. A missed OS key-up event is harmless: the next polling sample detects the release.
4. A manual Reset while either modifier is held requires **both** to be released before rearming.
5. Restarting or sleeping cancels the old monitor/task and resets the shortcut. No keyboard authorization prompts are part of this path.
6. Manual recording is independent of the global keyboard detector and uses the selected transcription pipeline. The automatic shortcut ignores presses during manual recording. Final shortcut transcripts steer an active agent turn or start normally if it has ended; silence/obsolete transcripts send nothing. Explicit Stop cancels capture, pending handoff, speech and agent work.

## How to diagnose without permission prompts

Run the latest app from Xcode. Open the Companion menu and check:

- **Command + Option active — no keyboard permission required**: the polling task started, **not** proof that physical keys are visible.
- **Modifier state: None / Command / Option / Command + Option**: this field reports actual modifiers the system API returned at the last change. Hold Command and Option and see whether it updates.
- **chords: N**: increments only when the combination crosses the hold threshold and invokes the recording callback.
- **Start recording manually**: verifies microphone, Gemini and Codex independently of the shortcut.

If the modifier-state label never changes even when keys are physically down, the OS is not delivering usable global flags for this app/session and the polling shortcut cannot work here. Do **not** repeatedly grant Accessibility or Input Monitoring; use the manual action while investigating the system/keyboard environment.

## Automated verification

Tests cover either modifier press order, short accidental chords, Shift/Control interference, missed releases, 200 repetition cycles, launch with keys already held, reset suppression, simulated monitor callback delivery, and a running 25 ms polling task with an injected flags source. **Real keyboard input on this specific login session is still a separate acceptance gate.**

The shortcut leaves provider selection and panel steering unchanged. Speech resumes for an updated answer only after the exact steering input echo; RPC acknowledgement alone is insufficient.
