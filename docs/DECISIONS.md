# Decisions and status — 2026-10-10

### M1 voice research update (same date)

The user paused voice implementation before any code changes. **Live partial transcription is NOT an M1 prerequisite.** First compare direct recorded audio into a Codex App Server turn (`localAudio` is present in the installed v2 schema, model compatibility untested) against Groq full-utterance Whisper STT followed by text input. A transcript below the pill appears only if there is a real ASR text result. Details, edge cases and future test design: [M1 Voice Research](history/milestones/M1_VOICE_RESEARCH.md).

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
| 10 | Open | Long-term Codex vs LangGraph/Aegra vs another runtime. Decide from task results, latency, permissions, persistence, cost and distribution. **2026-11-15:** stay on Codex for the private beta, build no custom harness now, and stop deepening Codex coupling. See the update below. **2026-11-16:** reopened on a latency measurement; a Swift harness is planned in [HARNESS_PLAN.md](HARNESS_PLAN.md), Codex stays the default until it is compared. |
| 11 | Later | LiveKit/continuous realtime voice; optional independent voice transport over an agent runtime. |
| 12 | Later | Smaller models for simple questions, stronger ones for tool tasks/subagents; define state handoff later. |
| 13 | Later | Separate threads per app/surface/task plus small global continuity layer. Not one giant thread. |
| 14 | Later | Dynamic tool loading, app-aware permissions, Local System/Playwright/native computer-use actuation. |
| 15 | Settled | V0 is read/answer only; no unattended mouse/UI mutation. |
| 16 | Settled | Review existing OpenClicky implementation; do not inherit its full architecture by default. Respect MIT attribution. |
| 17 | Working | Bounded seven-day public demo and user observation; authenticated signed alpha requires release gates. |
| 18 | Open | Product brand/domain; previously proposed names are not accepted decisions. |
| 19 | Open | Public OAuth/model billing and app distribution strategy. Local Codex auth does not automatically solve commercial use. **2026-11-15:** OpenAI documents a "Sign in with ChatGPT" route for third-party apps; whether Oko qualifies is unconfirmed. See the update below. |

### Runtime update — 2026-11-15 (decisions 08, 10, 19)

Aryaveer decided to keep Codex for the private beta and not build a custom harness now. Long-term runtime choice stays open.

**Why not now.** Codex's prompts and tool shapes are tuned by OpenAI against its model; matching that quality needs many live runs. Oko already ships steer, Stop and Force stop, queued turns, history paging, skills and sandboxed commands, so a simpler loop would be a regression. Launch scope is to cut, not add. Rough estimate for parity: about a week of AI-written code and fixture tests, three to five calendar weeks to trust it. This is judgment, not measurement.

**Sign-in is not the blocker.** OpenAI's [integration guide](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt) and [plan usage page](https://developers.openai.com/siwc/token-sharing-open-source) describe third-party apps calling the Responses API on a user's ChatGPT plan without Codex. Stated eligibility is open-source projects, personal projects that run locally and selected private apps; paid or remotely hosted apps use an interest form. Read from summaries on 2026-11-15, not the full pages. Oko's eligibility as a free, locally run app distributed to others is unconfirmed, and the pages' preview limitations were not reviewed.

**Rule for new work.** Decision 08 is now enforced by the "Keep Codex replaceable" bullet in [AGENTS.md](../AGENTS.md). On 2026-11-15, thirty files outside `Sources/Agent` referenced Codex types, with 64 uses of raw `CodexJSON`. For example, the consent logic in `ResourcePermissions.swift` is Oko's own, but it speaks Codex's payload format. No cleanup pass is planned; leaks are fixed when a file is already being changed.

**Reopen when** Oko moves to its own billing, the product narrows to voice plus computer use without shell or file access, Codex version pinning or shipping its binary blocks distribution, or live measurement shows the harness is the slow part.

### Runtime update — 2026-11-16 (decision 10)

The last reopen condition was met. Aryaveer reported that calling the model without Codex cut the wait by 3.77 s (72%) across three prompts, and decided to build Oko's own harness. The test is not in the repository; what it sent and how it signed in are unchecked, so the plan's first step repeats it under equal conditions and can still stop the work.

The plan is in [HARNESS_PLAN.md](HARNESS_PLAN.md): Swift, inside the app, a second implementation of `CodexRunning` behind a flag. The first version has one chat, one work folder, a sandboxed `execute_command`, the existing consent UI and an ask tool. It leaves out `apply_patch`, skills, compaction, steering and multiple chats. The sign-in route (decision 19) is still open and is settled in that first step.

## Verified experiments before project creation
- Installed Codex CLI 0.157.0. App Server initialized and created a thread, streamed a response, and completed.
- Explicit supported model succeeded; personal config default gpt-6.1-sol failed with ChatGPT login. Global setting unchanged.
- Local image input (synthetic red PNG) succeeded; model answered red.
- Screen capture on this Mac succeeded at 2560x1600 and was deleted.
- Audio device: mono 48 kHz, microphone authorization undetermined; no recording performed.

## Not yet verified
Real PTT/scene lease, signed app permissions, mic STT/TTS, persistent thread resume, interrupt/steer events, runtime-agnostic swap, OpenClicky real-world reliability, public alpha sign-in and secrets policy.
