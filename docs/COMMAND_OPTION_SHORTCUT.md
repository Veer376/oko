# Voice shortcuts — current design

| Gesture | Behavior |
| --- | --- |
| Tap Command + Option, release within 250 ms | Start listening immediately and keep listening after release. |
| Press Command + Option while listening is latched | Stop recording and send immediately. Holding/releasing this press cannot start another recording. |
| Hold Command + Option for 250 ms or more | Record while held; release either modifier to send. |
| Press Control + Option | Cancel recording without sending, cancel pending transcript/context handoff, stop speech and interrupt agent work. |
| Control + Space | Open/close the conversation panel; unchanged. |

Either side of the keyboard works. Starting Command–Option always silences local speech while leaving agent/tool work running. A final transcript steers the active turn or starts a new turn in the same conversation if it has ended. Stop does not undo completed actions.

Ending a recording with no audio, less audio than the selected provider accepts, or no recognized speech closes the voice activity quietly without submitting to Codex. The app checks the retained clip after stopping and draining the microphone. The minimum clip length does not delay Listening. Microphone startup and transcription failures still report errors.

## Gesture recognition and ownership

`ModifierHotkeyMonitor` owns one 25 ms polling task sampling `CGEventSource.flagsState(.combinedSessionState)`. It observes only aggregate modifiers: no keycodes, typed text, Accessibility/Input Monitoring prompt or event tap. This existing backend replaced event monitors that did not receive events on the development login session. Apple's [state documentation](https://developer.apple.com/documentation/coregraphics/cgeventsourcestateid) describes the API; it does not guarantee delivery in every environment.

`ModifierHotkeyLatch` emits an initial press, hold recognition, short release, hold release or invalidation. The initial press starts capture, so the 250 ms distinction does not delay microphone startup. This replaces the previous 120 ms capture-start gate: idle taps now intentionally record. If a busy poll sees the first release only after the threshold, it treats the gesture as a hold release rather than latching the microphone on.

`AppCoordinator.recordingGesture` is the single owner of provisional, held, latched and manual recording modes; `isRecordingHeld` is its derived UI flag. A provisional recording becomes held after the threshold or latched after a short release. A press during latched recording finishes it and resets the detector before that press can also become a hold. Finalization/context handoff blocks new shortcut/manual recording starts instead of discarding pending input. Such a press may still silence playback; it is not replayed when finalization finishes.

The tap that finishes a latched recording preserves that invocation's automatic narration eligibility. It stops any current playback but does not mark its pending answer as silenced. Tap and hold therefore use the same narration path for both fresh turns and accepted steering; steering still waits for the exact input echo. Regression coverage verifies synthesis text and audio delivery, rather than only transcript submission.

After a partial release, both Command and Option must be observed released before another talk press is accepted. Dropping/repressing just one modifier cannot turn a latched session off or restart a completed hold. A Shift/Control modifier invalidates a talk gesture and discards its capture rather than accidentally submitting it. Exact Control–Option is recognized by a separate one-shot press latch in the same polling owner and preempts any talk release. Both Stop modifiers must be released before it can fire again. Held-at-launch chords are ignored until neutral.

Manual recording ignores Command–Option and can be finished from its existing menu/settings action. Control–Option also stops manual recording. Stop uses the existing interruption path, without shutting down/rebuilding the agent runtime. Reset/sleep/session deactivation, monitor restart, terminal voice failure/idle/ready/finalization clear the recording gesture. The recording-ID/context binding still rejects late or cancelled transcripts. Quit prevents late callbacks from reopening capture.

## Delivery boundaries and diagnostics

The modifier monitor cannot reserve a modifier-only chord or detect whether a non-modifier key accompanies it. Both chords can therefore also be observed during other applications' modifier combinations, including Control–Option accessibility commands. They are not advertised as exclusive global registrations. Transitions entirely between polling samples, or while the main actor is blocked, may be missed. The settings page displays both gestures, observed modifier flags, talk/Stop counts and the last recognized transition.

The existing `shortcutPressed` trace milestone marks capture start. `shortcutReleased` marks logical recording completion, including the second toggle press; it no longer always means a physical key release. Talk/Stop gesture classification is also visible in the shortcut diagnostics.

Restart shortcut monitor cancels pending voice input, then re-arms only after neutral. Use Start recording manually to distinguish capture/transcription failures from keyboard visibility. If observed flags never change, do not repeatedly grant keyboard permissions: the polling API is not delivering usable state in that session.

## Verification

Deterministic latch/monitor tests cover tap/hold classification, either press order, partial releases, full-neutral rearming, missed threshold samples, extra modifiers, 200 cycles, startup/reset suppression, one-shot Stop and Stop precedence over hold release. Injected coordinator fixtures cover immediate speech interruption, toggle-to-steer, no duplicate sends after the second press, finalization exclusion, manual recording, held/latched cancellation, pending handoff, late transcript/audio rejection and failure/reset recovery. Existing voice-session tests cover native-capture boundary mocks and provider lifecycles.

Automated tests do not establish physical keyboard behavior, audible interruption or Bluetooth capture acceptance. The rebuilt signed app is supplied for the user's requested acceptance test; deployment identity and results are recorded in `notes.md`.

27 October 2026: all 491 Swift tests in the automated selection and 11 Python tests passed when run in three fresh-host groups (73 shortcut/coordinator, 409 service/pipeline, 9 native UI). Existing visual fixtures were restored byte-for-byte. The initial single-host run reached the dispatch thread limit with blocked AppKit animations and stalled later subprocess fixtures; that test-host issue remains open, rather than being reported as a passing monolithic run. Logs: `/tmp/companion-hybrid-{shortcuts,services,native}-tests.log`; host sample: `/tmp/companion-hybrid-test-host-sample.txt`.
