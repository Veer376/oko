# Reliability and test plan

## M2 Codex agent verification, October 10, 2026

Tests cover split UTF-8 JSONL, late/reordered notifications, failed versus successful turns, unsupported approval/tool requests, non-activating overlay properties, mid-stream interruption, stale token rejection, conversational follow-up and failure presentation. The real authenticated Swift Codex App Server test completed two turns across subprocess restarts and preserved thread context. See [M2 guide](../milestones/M2_CODEX_INTEGRATION.md) for scoped safety limitations and the manual acceptance checklist.

## M1 implementation verification, October 10, 2026

The M1 Xcode suite covers microphone-session races, 50 repeated shortcut cycles under a fake recorder, empty PCM, WAV headers, sample-rate conversion/tail flush, transcript overlap/finality, malformed Groq responses, authorization, Cloudflare rejection, rate-limit budgeting, interruption and stale callbacks. A separate native Swift `URLSession` probe successfully transcribed a previously synthesized local voice fixture with Groq in 327 ms. **Those checks do not validate the hardware microphone, permissions, end-to-end PTT timing or headset-disconnection recovery on a real computer.** See [M1 implementation](../milestones/M1_IMPLEMENTATION.md).

## M0 result, October 10, 2026

Eight Xcode unit tests pass: five interaction-state transitions, two multi-display placement scenarios, and one non-activating/click-through panel property test. The unsigned app launched for a three-second smoke check without immediately crashing, then the smoke process was terminated. Real keyboard-event delivery, full-screen Spaces, focus preservation and click-through under other apps are **not yet verified**. [M0 checklist](../milestones/M0_RUN.md) lists the required manual checks.

## Unit tests (fake time, no Mac permissions)
- Scene lease: a request always resolves original scene despite app/window changes.
- Mic lifecycle: second PTT cannot cause two concurrent app-owned recordings.
- Old STT/model/TTS callback cannot replace the current interaction.
- Stopping TTS does not call runtime cancel unless separately requested.
- Screenshot retention and access rules enforce cleanup and authorization.
- UI state reducer recovers from every failure transition, including model disconnect.
- Context policy: explicit visual requests may attach image; ordinary prompts only get a path. This verifies rules, not semantic classification accuracy.

## Component tests (fake runtime)
- Stream message deltas, tool start/end, approval, completion and errors.
- Simulate malformed frames, duplicate event, late result, timeout, cancelled stream and child process exit.
- Confirm thread mapping persists only when capability is implemented and tested.
- Provider switches must not change UI event vocabulary.

## Native end-to-end scenarios
1. Hold shortcut, speak, release; observe transcript and answer.
2. Trigger rapid 10 repeated PTT requests; no double microphone or lost focus.
3. Press PTT while app is speaking; playback stops; old agent status remains correct.
4. Begin voice request on GitHub, switch to Finder before release; referenced screen remains GitHub.
5. Ask a nonvisual question; no image bytes transmitted unless agent explicitly reads image.
6. Ask a visual question; correct image is accessible with proper permission and scoped handle.
7. Deny microphone/screen recording; see actionable guidance, no stuck state.
8. Restart runtime or disconnect network mid-turn; recover with safe retry policy.
9. Run on multiple display setups later; avoid coordinate assumptions.

## Instrumentation
Track (with no private content logged): request ID, state transition timestamps, scene ID, model/provider, image tool use, time to first text/audio, errors, reconnects, user cancellation. Avoid retaining raw screenshots, audio or secrets in diagnostic traces.

## Evidence gate
Mark a milestone done only when a running build and tests prove its acceptance conditions. Cloned source claiming a feature is not proof of real-world reliability.
