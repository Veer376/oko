# Roadmap and learning plan

### M2 Codex streaming answers (2026-10-10)

Read-only Codex App Server integration is implemented: authoritative speech transcription → Codex thread/start or resume → streamed answer → completion/error; interrupt, reset and cross-turn context are included. A real Swift protocol probe completed two turns with retained context; live voice-to-answer desktop acceptance remains pending. See [M2 guide](../milestones/M2_CODEX_INTEGRATION.md). Screen and computer control are deferred.

### Historical M1 live voice milestone (2026-10-10)

Superseded by [local speech](../../voice/LOCAL_VOICE_PACKAGING.md).

**Provider update:** Gemini `gemini-3.5-transcribe-live` is now the default WebSocket streaming transcription engine. Groq chunked-file transcription remains optional. See [Gemini Live implementation](../milestones/M1_GEMINI_LIVE.md) for architecture, measured synthetic-audio results and physical-device acceptance gate.

M1 implementation is complete as a **buildable prototype; physical microphone and live UI acceptance testing pending**. Gemini Live streams real-time PCM and delivers interim/final segments; the optional Groq provider uses short overlapping file uploads and a full-utterance final transcription. Direct Codex audio was independently benchmarked and found unsuitable on the tested models. See [M1 Gemini Live guide](../milestones/M1_GEMINI_LIVE.md), [implementation guide](../milestones/M1_IMPLEMENTATION.md) and [provider benchmark](../milestones/M1_AUDIO_BENCHMARK_2026-10-10.md).

## Stage M0 — safe native overlay and global hotkey (implemented; device QA pending)
- Swift menu bar application and generated Xcode project.
- Configurable Control+Shift+Space global hotkey with key-down/key-up callbacks; avoids CGEvent event tap.
- 198×52pt floating passive capsule with native system typography, pointer placement, no keyboard activation and full mouse-event transparency.
- Pure state reducer, repeated press handling, 20-second missing-release safety reset and sleep/session reset.
- Eight automated tests passed; signed-app and real cross-application hotkey/focus/click-through testing remain the **M0 acceptance gate**.
- See [research](../milestones/M0_RESEARCH.md) and [manual run checklist](../milestones/M0_RUN.md).

## Stage 0 — inspect working systems (now)
- Read OpenClicky: hotkey monitor → dictation → scene capture → Codex process → UI events.
- Install/run a properly signed OpenClicky build in Xcode and test the real flow. Use separate config/credentials; do not replace another installed app or alter TCC permissions casually.
- Inspect Codex App Server thread/turn lifecycle, resume/interrupt/steer, model selection and approval semantics using disposable experiments.
- Capture observed reliability failures rather than assuming the reference project is production-ready.

## Stage 1 — one typed vertical slice
- Create minimal Swift app, native floating pill + expandable plain transcript.
- Start an Agent Client that launches one local runtime and streams agent text.
- Add request IDs and stale-event rejection. Fake client reproduces delayed, failed or reordered events.
- Completion: type a question and see streamed text, clean errors and app restart.

## Stage 2 — PTT/audio
- Register global keyboard shortcut and handle down/up/repeat/cancel.
- One audio recorder, mic permission/onboarding, transcript production.
- Optional spoken output with immediate playback stop; no full-duplex/live support.
- Completion: ten repeated voice requests work without stuck microphone or duplicate turns.

## Stage 3 — stable scene reference
- Capture current app/window and local screenshot at PTT-down.
- Associate immutable scene ID with audio request; verify switch-tab/app race.
- Give authorized screenshot reference to agent; explicit inline image option.
- Completion: a visual question refers to the originally leased scene even after a switch.

## Stage 4 — reliability before breadth
- Recover from denied permission, network failure, unsupported model, subprocess crash, stale TTS/STT, interrupted response and process restart.
- Instrument latencies: hotkey-to-record, release-to-transcript, first-model-text, first-audio, total turn.
- Tests cover privacy, screenshot cleanup, no cross-request data leakage.

## Stage 5 — external exposure
- Dogfood during real work; record 3 genuine pain points and 3 successful sessions.
- Publish a real 30–60 second demonstration by approximately day 7, invite user reactions and trial interest.
- Do NOT declare product-market fit on views or superficial praise.
- Public installable alpha only after signed/notarized distribution, mic/screen onboarding, privacy disclosure, account/auth model, usage quotas, crash reporting and updates are addressed.

## Earn future features from evidence
If users need more reliable actions → improve existing scoped native CUA tools and exact target authority. If work takes minutes → background task handoff. If user asks about previous app/task → separate surface/task threads and global continuity. If PTT feels limiting → evaluate LiveKit/full-duplex. If model performance differs materially → route models and define delegation handoffs.

## Engineering practice
For each milestone: write scenario and failure invariant → design narrow ownership/interface → implement vertical slice → write unit/component/E2E tests → observe results → update decision log. Do not pre-build a generic orchestrator.
