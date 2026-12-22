# Voice shortcuts — current design

| Oko's state | Gesture | Behavior |
| --- | --- | --- |
| Working | Tap Command + Option (held >= 40 ms, released within 250 ms of chord start) | Discard the short recording, play the cancel sound once, and stop everything via `stopAnswer()`. Nothing is submitted. |
| Working | Hold Command + Option (>= 250 ms) and speak | Start recording at `.down` (40 ms); releasing both keys submits the transcript to steer the active turn. |
| Idle | Tap or hold Command + Option | Start recording at `.down` (40 ms); releasing both keys ends capture and submits if speech was recognized. |
| Idle | Double-tap Command + Option (second press within 400 ms of the first tap's release) | Talk hands-free: recording continues after the keys are up, and Oko sends when you finish speaking. See [live mode](LIVE_MODE.md). |
| Listening hands-free | Tap or hold Command + Option, later than 1.5 s after the double tap | Send now. If nothing was said yet, the conversation ends. |
| Answering in a hands-free conversation | Tap Command + Option | Stop the answer and end the conversation; it does not listen again. |
| Answering in a hands-free conversation | Start talking (no keys) | Oko's voice fades, then it stops and listens. If there were no words in it, its voice comes back and goes on. |
| Any | Control + Option | No action. This shortcut has been removed. |
| Any | Control + Space | Open/close the conversation panel; unchanged. |

Either side of the keyboard works. Recording always starts as soon as Command + Option crosses the 40 ms confirmation threshold (`.down`), so holding to talk incurs no extra startup delay. Starting Command + Option silences local speech immediately while leaving any running agent turn active until release decides whether the gesture was a tap (Stop) or a hold (steer/submit). Stop does not undo completed actions.

Ending a recording with no audio, less audio than the selected provider accepts, or no recognized speech closes voice activity quietly without submitting to the agent. The app checks the retained clip after stopping and draining the microphone; a microphone that does not start, a model that does not load and a transcription that fails each report their own error. A held recording has no time limit: letting go or Stop ends it. Without the keys, **Start recording** and **Finish recording** in the Oko menu do the same.

## Gesture recognition and ownership

`ModifierHotkeyMonitor` (`Sources/ModifierShortcut.swift`) reads `CGEventSource.flagsState(.combinedSessionState)` and `CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)` every 15 ms, off the main actor. Each reading carries its time and reaches the latch on the main actor in order. This matters because a press starts the microphone, which holds the main actor for about 0.1 s, just when the second press of a double tap comes. Read on the main actor, that press was usually missed: on 18 December about 14 of the founder's 49 double taps were heard. It observes only aggregate modifier flags and the session's monotonic key-down counter — no keycodes, typed text, event tap, or Accessibility/Input Monitoring TCC permission.

`ModifierHotkeyLatch` owns gesture timing and classification:
- **Start confirmation (`40 ms`)**: both Command and Option must be held without Shift or Control for `0.04 s` before emitting `.down`. Shorter brushes are ignored.
- **Tap vs. hold (`250 ms`)**: `pressedAt` records when the exact chord was first observed. Once `.down` has fired, capture stays active while either Command or Option remains held. When both keys are released, the latch emits `.up(.tap)` if `releaseTime - pressedAt < 0.25 s`, or `.up(.hold)` otherwise. If a delayed or missed poll crosses `250 ms`, the release is reported as `.up(.hold)`.
- **Invalidation**: adding Shift or Control, or pressing any non-modifier key during the chord (detected via an increment in `CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)`, such as Command + Option + V in Finder or Command + Option + Arrow in a browser), invalidates the gesture. During confirmation this aborts silently; once held it emits `.invalidated`, which discards capture without submitting and never stops a running turn.
- **Double tap (`400 ms`)**: a tap's release time is kept. A press whose chord starts within `0.4 s` of it sets `pressFollowsTap`, and the monitor reports it through `onDoubleTap` in place of `onDown`. Two readings confirm that press instead of 40 ms. Fingers are quick and uneven, so the first tap may be too brief to start a recording of its own, and one key may stay down between the taps when both are together again within 250 ms of the first press. The tap that completes a double tap starts no third, and presses within `1.5 s` of a double tap set `pressIsExtraTap`; a hold, an invalidation or a key typed in between forgets the tap.
- **Re-arming**: after an aborted candidate, invalidation, cancellation, or startup-held chord, both Command and Option must return to neutral before a new chord is accepted.

`AppCoordinator` (`Sources/AppCoordinator.swift`) owns the meaning of `.down`, `.up(.tap)`, `.up(.hold)`, and `.invalidated`:
- **"Working" (`AppCoordinator.isWorking`)**: true when any of the following is active:
  - `agent.display.phase.isRunning || agent.display.phase == .stopping || agentDisplay.phase.isRunning || agentDisplay.phase == .stopping`
  - `speech.isPlaying`
  - `stage.isActive` (active `wait_for`, stale watch, stage notch activity, or `StagePacer` pending marks/canvas statements/timers)
  - `stageOverlay.isActive` (non-idle overlay view model)
  - `quickActions.isRunning` (enqueued quick desktop action task)
  - `hostEventTask != nil` (pending host event wakeup)
- **Snapshot before `.down` side effects**: because `onDown` and `beginRecording(.hold)` immediately silence speech and clear stage/overlay/quick-action/host-event state, `AppCoordinator` snapshots `isWorking` into `wasWorkingAtShortcutDown` at the start of `onDown` before clearing anything.
- **Tap-to-stop**: on `.up(.tap)`, if `wasWorkingAtShortcutDown` is true OR the agent is running at release, `AppCoordinator` plays `.cancel` once (not `.release`) and calls `stopAnswer()` once, which discards the short recording, cancels pending voice handoff, stops speech, cancels pending host events and quick actions, dismisses the stage overlay, stops stage pacing, settles the active timeline turn as interrupted, and interrupts the agent without tearing down its runtime.
- **Double tap**: the first tap is an ordinary tap (a tiny recording that ends quietly, or Stop while working). The second press starts a new recording and turns it hands-free (`RecordingGesture.live`); its own release is ignored, and so are extra taps right after it: fast fingers add them. Another key during the second press makes it some other shortcut, and nothing listens. A later press sends at once, or ends the conversation when nothing was said, and the turn detector's decision sends through the same `keyUp()`. After the answer and its speech, Oko starts the next hands-free recording by itself; see [live mode](LIVE_MODE.md).
- **Manual and handoff recording**: manual and composer recordings ignore Command + Option; an active iPhone handoff recording finishes and resets the latch at `.down` so its release cannot trigger a stop.

## Delivery boundaries and diagnostics

Because the monitor polls `CGEventSource` every 15 ms rather than intercepting events with an event tap, it cannot reserve Command + Option exclusively from other apps, and transitions occurring entirely between two readings may be missed. While the main actor is busy, a press is acted on late but not lost. A non-modifier key pressed in the exact same 15 ms window *before* Command + Option is first sampled will already be included in the baseline counter; any non-modifier key pressed after the chord is observed increments the counter and invalidates the chord.

Settings → General → Shortcuts displays the active shortcuts (**Hold to talk: ⌘⌥**, **Stop while working: Tap ⌘⌥**, **Conversation: ⌃Space**), observed modifier flags, chord/poll counts, and the last recognized transition, along with manual recording and monitor restart controls.

## Verification

Deterministic unit and coordinator tests (`ModifierShortcutTests`, `ModifierHotkeyMonitorTests`, `SpeechCoordinatorTests`) cover:
- Latch tap/hold classification on both sides of the 250 ms limit, either key order, missed samples across the limit, extra-modifier invalidation, and non-modifier key-down counter invalidation.
- Tap while working (agent running and speech-only pre-`.down` snapshot): `stopAnswer()` called once, short recording discarded, cancel cue played once (no release cue), nothing submitted, and non-modifier key chords do not stop the turn.
- Hold while working: recording submitted to steer the running turn, `stopAnswer()` not called.
- Tap while idle: unchanged release/submit path.
- Control + Option: ignored in all states (idle, agent running, speech playing, manual recording).

Automated tests use injected modifier/key-down samples and fixture doubles; they do not verify physical keyboard timing, audible playback, or hardware microphone capture.
