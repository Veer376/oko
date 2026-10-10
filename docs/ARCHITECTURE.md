# System architecture — working baseline

## One native app, logical boundaries

Native Swift app (one process):

- Floating pill and expandable transcript UI: render events, do not own business logic.
- Interaction coordinator: allocates interaction ID, manages request lifecycle, rejects stale callbacks.
- Hotkey / audio input: one recording session at a time; explicit PTT begin/end.
- Scene manager: scene captured at hotkey-down; immutable reference to active app/window, screenshot, URL if known.
- STT/TTS providers: independent input/output transports, with playback stopped separately from agent cancellation.
- Conversation store: thread mapping and minimal local transcript metadata.
- Agent client: stream request/response events from replaceable runtime implementation.

Initial runtime implementation: local Codex App Server subprocess. LangGraph/Aegra or another engine is an alternative behind this client, NOT a dependency of the Swift UI.

## Event contract
Conceptual agent events: message-delta, tool-started, tool-finished, approval-requested, turn-completed, interrupted, error. Adapt runtime-specific event names only at the agent-client boundary.

## Identifiers
- Interaction ID: correlates UI, scene, transcription and agent result.
- Scene ID: one stable captured referent, independent of current foreground app.
- Recording ID: microphone capture session; old transcription cannot complete a new interaction.
- Thread ID: durable conversation identity, not equal to window ID.
- Turn ID: one execution in one agent thread.
- Playback ID: audio output can stop while other work continues.

## Data path
PTT-down → assign interaction + lease scene → microphone capture → PTT-up → STT → construct agent input → stream events → UI and optionally TTS. App/window changes after key-down cannot silently swap the leased referent.

Screenshot is captured locally and offered as a permitted path. A path is not image content; an agent reading or sending the image may disclose it to the model. Explicitly visual requests may send local-image input instead. No speculative context classifier required in V0.

## Reliability rules
- Only one app-owned microphone recording session active at a time.
- Request/scene/thread ownership must be stable across async callbacks.
- Stale model/tool/transcription events cannot overwrite a newer user interaction.
- Stop speech without assuming an agent turn has been cancelled.
- After a crash, permission denial, network error or interrupted turn, UI returns to usable state.
- Screenshots are ephemeral by default, deleted after a bounded retention window.
- Future UI actions need permissions, session+PID+window+element targeting, freshness checks and verified postconditions.

## Future live voice
Voice transport is not agent logic. LiveKit can later own VAD, turn detection, WebRTC and interruptions, while a LangGraph adapter or custom agent bridge owns reasoning/tools. Adding LiveKit must not require rewriting the scene manager or native UI.
