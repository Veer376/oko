# Voice shortcuts — current design

| Oko's state | Gesture | Behavior |
| --- | --- | --- |
| Any, no conversation | Press Command + Option (held >= 40 ms, released within 400 ms of chord start) | Talk hands-free: recording goes on after the keys are up, and Oko sends when you finish speaking. See [live mode](LIVE_MODE.md). |
| Any, no conversation | Hold Command + Option (>= 400 ms) and speak | Ask once: releasing both keys sends. |
| Listening hands-free | Press or hold Command + Option, later than 1.5 s after the press that began it | Send now. If nothing was said yet, the conversation ends. |
| Answering in a hands-free conversation | Press Command + Option | Stop the answer and end the conversation; it does not listen again. |
| Answering in a hands-free conversation | Hold Command + Option and speak | Ask once more, and the conversation is over. |
| Answering in a hands-free conversation | Start talking (no keys) | Oko's voice fades, then it stops and listens. If there were no words in it, its voice comes back and goes on. |
| Any | Control + Option | No action. This shortcut has been removed. |
| Any | Control + Space | Open/close the conversation panel; unchanged. |

Either side of the keyboard works. Recording always starts as soon as Command + Option crosses the 40 ms confirmation threshold (`.down`), before Oko knows whether the press is short or long, so neither loses a word or waits.

**Outside a conversation a press never stops Oko's work.** It silences Oko's voice at once and leaves the running turn alone; what you then say joins that turn. To stop the work, use Stop in the notch or the menu. Stop does not undo completed actions.

Ending a recording with no audio, less audio than the selected provider accepts, or no recognized speech closes voice activity quietly without submitting to the agent. The app checks the retained clip after stopping and draining the microphone; a microphone that does not start, a model that does not load and a transcription that fails each report their own error. A held recording has no time limit: letting go or Stop ends it. Without the keys, **Start recording** and **Finish recording** in the Oko menu do the same.

## Gesture recognition and ownership

`ModifierHotkeyMonitor` (`Sources/ModifierShortcut.swift`) reads `CGEventSource.flagsState(.combinedSessionState)` and `CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)` every 15 ms, off the main actor. Each reading carries its time and reaches the latch on the main actor in order. This matters because a press starts the microphone, which holds the main actor for about 0.1 s, just when a short press ends. Read on the main actor, quick presses were often missed or measured too long. It observes only aggregate modifier flags and the session's monotonic key-down counter — no keycodes, typed text, event tap, or Accessibility/Input Monitoring TCC permission.

`ModifierHotkeyLatch` owns gesture timing and classification:
- **Start confirmation (`40 ms`)**: both Command and Option must be held without Shift or Control for `0.04 s` before emitting `.down`. Shorter brushes are ignored.
- **Tap vs. hold (`400 ms`)**: `pressedAt` records when the exact chord was first observed. Once `.down` has fired, capture stays active while either Command or Option remains held. When both keys are released, the latch emits `.up(.tap)` if `releaseTime - pressedAt < 0.4 s`, or `.up(.hold)` otherwise. If a missed poll crosses `400 ms`, the release is reported as `.up(.hold)`. The founder's presses last 75 to 260 ms, and nobody asks for anything in 0.4 s. A hold that turns out shorter still loses nothing: its words are sent when the person stops talking.
- **Invalidation**: adding Shift or Control, or pressing any non-modifier key during the chord (detected via an increment in `CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)`, such as Command + Option + V in Finder or Command + Option + Arrow in a browser), invalidates the gesture. During confirmation this aborts silently; once held it emits `.invalidated`, which discards capture without submitting and never stops a running turn.
- **Extra taps (`1.5 s`)**: fast fingers tap more than once. After a press that counted, `AppCoordinator` calls `absorbExtraTaps()`; presses whose chord starts within `1.5 s` of its release set `pressIsExtraTap` and do nothing while the conversation is on.
- **Re-arming**: after an aborted candidate, invalidation, cancellation, or startup-held chord, both Command and Option must return to neutral before a new chord is accepted.

`AppCoordinator` (`Sources/AppCoordinator.swift`) owns the meaning of `.down`, `.up(.tap)`, `.up(.hold)`, and `.invalidated`:
- **"Working" (`AppCoordinator.isWorking`)**: true when any of the following is active:
  - `agent.display.phase.isRunning || agent.display.phase == .stopping || agentDisplay.phase.isRunning || agentDisplay.phase == .stopping`
  - `speech.isPlaying`
  - `stage.isActive` (active `wait_for`, stale watch, stage notch activity, or `StagePacer` pending marks/canvas statements/timers)
  - `stageOverlay.isActive` (non-idle overlay view model)
  - `quickActions.isRunning` (enqueued quick desktop action task)
  - `hostEventTask != nil` (pending host event wakeup)
- **One press, one action (`TalkPress`)**: what a press does is settled as the keys go down, from what Oko was doing then. The release only says whether it was short or long.

  | At `.down` | `TalkPress` | Short | Long |
  | --- | --- | --- | --- |
  | no conversation | `.talk` | `beginLiveConversation()` | `keyUp()`: sent |
  | the conversation's answer is under way | `.leave` | `stopAnswer()` | `keyUp()`: sent, conversation over |
  | listening hands-free | `.send` | `keyUp()`: sent, or over if nothing was said | the same |
  | an extra tap, a manual recording, or a request whose words are still on their way | none | nothing | nothing |

- **Going hands-free**: `beginLiveConversation()` turns the recording begun at `.down` into `RecordingGesture.live`. The capture that began with the press stays until the first pause, which [takes a newer one](LIVE_MODE.md#what-oko-sees). After the answer and its speech, Oko starts the next hands-free recording by itself; see [live mode](LIVE_MODE.md). If the recording cannot go on by itself, the press ends it as a hold would. The setup's trial question is asked by holding; a short press there starts no conversation.
- **Another key** during the press makes it some other shortcut: its recording is discarded and no work stops. While Oko listens hands-free, it goes on listening. A press during a conversation's answer has already ended the conversation by then.
- **Sounds**: a tick when it starts listening, a pop when it sends, a bottle when it is cancelled or left. Inside a conversation they come with every turn, so they play at half the volume (`ShortcutSoundPlayer.conversationLevel`).
- **Manual and handoff recording**: manual and composer recordings ignore Command + Option; an active iPhone handoff recording finishes and resets the latch at `.down`, so its release does nothing more.

## Delivery boundaries and diagnostics

Because the monitor polls `CGEventSource` every 15 ms rather than intercepting events with an event tap, it cannot reserve Command + Option exclusively from other apps, and transitions occurring entirely between two readings may be missed. While the main actor is busy, a press is acted on late but not lost. A non-modifier key pressed in the exact same 15 ms window *before* Command + Option is first sampled will already be included in the baseline counter; any non-modifier key pressed after the chord is observed increments the counter and invalidates the chord.

Settings → General → Shortcuts displays the active shortcuts (**Live mode: Press ⌘⌥**, **Hold to talk: ⌘⌥**, **Conversation: ⌃Space**), observed modifier flags, chord/poll counts, and the last recognized transition, along with manual recording and monitor restart controls.

## Verification

Deterministic unit and coordinator tests (`ModifierShortcutTests`, `ModifierHotkeyMonitorTests`, `SpeechCoordinatorTests`) cover:
- Latch tap/hold classification on both sides of the 400 ms limit, extra taps, either key order, missed samples across the limit, extra-modifier invalidation, and non-modifier key-down counter invalidation.
- A short press while working (agent running, or Oko speaking): one recording from `.down` that goes on hands-free, `stopAnswer()` not called, the words steer the running turn; another key during it starts and stops nothing.
- A conversation from one press: extra taps, sending, leaving, holding during an answer, and a press while a request is on its way, which loses neither the request nor its answer. Cue levels in and out of it.
- Hold while working: recording submitted to steer the running turn, `stopAnswer()` not called.
- The setup's keys step: a short press starts no conversation.
- Control + Option: ignored in all states (idle, agent running, speech playing, manual recording).

Automated tests use injected modifier/key-down samples and fixture doubles; they do not verify physical keyboard timing, audible playback, or hardware microphone capture.
