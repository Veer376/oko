# Decisions and status — 2026-10-10

### M1 voice research update (same date)

The user paused voice implementation before any code changes. **Live partial transcription is NOT an M1 prerequisite.** First compare direct recorded audio into a Codex App Server turn (`localAudio` is present in the installed v2 schema, model compatibility untested) against Groq full-utterance Whisper STT followed by text input. A transcript below the pill appears only if there is a real ASR text result. Details, edge cases and future test design: [M1 Voice Research](M1_VOICE_RESEARCH.md).

**Settled** means currently agreed; **Working** means initial experiment; **Open** means no final decision; **Later** means deliberately deferred.

| ID | Status | Decision / constraint |
|---|---|---|
| 01 | Settled | Native macOS Swift/AppKit/SwiftUI shell, not Electron-first. |
| 02 | Settled | PTT with explicit hotkey-down/hotkey-up. No full-duplex live voice for V0. |
| 03 | Working | Small non-activating floating pill near cursor; notch is not required. |
| 04 | Settled | Locally capture scene at PTT-down; immutable scene reference survives app/tab switches. |
| 05 | Working | Agent gets screenshot path and scene metadata; inline image for explicit visual question. No classifier yet. |
| 06 | Settled | Speech stop and agent cancellation are different operations. |
| 07 | Settled | One agent-facing conversation, not a separate simple-chat and action-chat product. |
| 08 | Settled | Agent runtime stays behind a replaceable Swift-facing adapter. |
| 09 | Working | Codex App Server is first adapter for development; existing local ChatGPT authentication works. |
| 10 | Open | Long-term Codex vs LangGraph/Aegra vs another runtime. Decide from task results, latency, permissions, persistence, cost and distribution. |
| 11 | Later | LiveKit/continuous realtime voice; optional independent voice transport over an agent runtime. |
| 12 | Later | Smaller models for simple questions, stronger ones for tool tasks/subagents; define state handoff later. |
| 13 | Later | Separate threads per app/surface/task plus small global continuity layer. Not one giant thread. |
| 14 | Later | Dynamic tool loading, app-aware permissions, Local System/Playwright/native computer-use actuation. |
| 15 | Settled | V0 is read/answer only; no unattended mouse/UI mutation. |
| 16 | Settled | Review existing OpenClicky implementation; do not inherit its full architecture by default. Respect MIT attribution. |
| 17 | Working | Bounded seven-day public demo and user observation; authenticated signed alpha requires release gates. |
| 18 | Open | Product brand/domain; previously proposed names are not accepted decisions. |
| 19 | Open | Public OAuth/model billing and app distribution strategy. Local Codex auth does not automatically solve commercial use. |

## Verified experiments before project creation
- Installed Codex CLI 0.157.0. App Server initialized and created a thread, streamed a response, and completed.
- Explicit supported model succeeded; personal config default gpt-6.1-sol failed with ChatGPT login. Global setting unchanged.
- Local image input (synthetic red PNG) succeeded; model answered red.
- Screen capture on this Mac succeeded at 2560x1600 and was deleted.
- Audio device: mono 48 kHz, microphone authorization undetermined; no recording performed.

## Not yet verified
Real PTT/scene lease, signed app permissions, mic STT/TTS, persistent thread resume, interrupt/steer events, runtime-agnostic swap, OpenClicky real-world reliability, public alpha sign-in and secrets policy.
