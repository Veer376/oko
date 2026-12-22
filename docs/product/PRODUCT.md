# V0 product contract

## User
Mac power users/developers already using AI, who want to discuss their current application without opening a chat. This target is a hypothesis, not validated demand.

## First complete experience
1. User holds push-to-talk; the small cursor-adjacent pill shows Listening.
2. App records one audio session and captures an immutable scene: time, active app, window, display, optional URL and local screenshot handle.
3. On release, audio is transcribed and attached to a unique interaction and scene ID.
4. Agent receives the transcript, scene metadata and a permitted local image reference; explicitly visual prompts can include image input directly.
5. Text streams into a minimal transcript/pill. Optional TTS speaks stable chunks.
6. Pressing PTT during playback stops speech, not automatically the agent's work.
7. Changing tabs/apps during speech does not change the original referent.
8. Errors recover to usable state; permission denials receive clear instructions.

## In scope
- Native Swift/AppKit/SwiftUI overlay, hidden/idle, listening, processing, speaking.
- PTT microphone capture, STT, streamed agent text, optional TTS, typed fallback.
- Local scene capture and bounded cleanup; no continuous recording.
- One agent-facing conversation with stable turn identity and simple transcript view.
- One runtime adapter implementation for the first prototype; auth uses existing local supported login in development.
- Failure handling, status, basic privacy disclosure, screenshots only accessed through authorized paths.

## Not V0
Full-duplex/live voice, LiveKit, cameras, automatic screen-history recording, contact sheets, cross-app memory, autonomous UI clicks, task delegation, advanced visual drawing, multiple model routing, multiple agents, dynamic tool groups, second macOS login session or production OAuth/billing.

## Longer vision, not a commitment
Separate task/surface threads with one ambient continuity layer; scene timelines; tool selection by active surface; background agents on an isolated Mac session; visual pointing; explicit target validation; optional LiveKit voice transport; stronger models for delegated work.

## Signal
A good demo is not product-market fit. Verify daily self-use, then expose a usable demonstration to people outside the project within seven days. Record whether they want to try it, repeat a task or ask for a concrete missing capability.

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Do not confuse a demo with validated product demand.
