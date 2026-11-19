# M2 — Codex App Server answers (2026-10-10)

**Historical milestone:** the current Codex foundation supersedes its per-turn process, read-only policy and interruption behavior. See [CODEX_CLIENT_DESIGN.md](../../agent/CODEX_CLIENT_DESIGN.md) for the current implementation and acceptance status. Evidence below describes M2 as tested at that time.

**Implementation:** finished as a read-only, text-answer vertical slice; Mac input-to-answer acceptance remains a separate end-to-end test.

## Purpose

The default experience is now:

```
hold Command + Option
  → Gemini Live interim transcription beneath pill
release
  → capture hardware stops immediately
  → Gemini final transcript
  → Companion starts a Codex App Server turn
  → streamed answer appears in the second floating panel
  → user asks a follow-up → same Codex thread
```

Groq's existing chunked transcription provider also forwards **final** transcripts to Codex. Neither provisional transcription nor a failed speech session sends an agent turn. Speech capture and Codex execution remain separate, testable components.

## Verified Codex App Server protocol

- Installed on this Mac: `codex-cli 0.157.0`. Contract generated from `codex app-server generate-json-schema`.
- Local config's implicit model `gpt-6.1-sol` failed under the authenticated ChatGPT Codex account; explicitly selected **`gpt-6-luna`** completed a real inference with streamed text. Catalog membership alone is not a promise of entitlement.
- `initialize` then `initialized` notification, followed by `thread/start` or `thread/resume`, `turn/start`, `item/agentMessage/delta` (incremental UTF-8 text), `item/completed` (fallback final answer), and `turn/completed` (authoritative status).
- `turn/completed.status=completed` alone means success. Failed/interrupted statuses never appear as success.
- An unexpected server-originated approval/tool request receives JSON-RPC error. Recognized command/tool item notifications cause a fail-closed turn cancellation.

Official references:
- [Codex App Server documentation](https://developers.openai.com/codex/app-server)
- [App Server architecture](https://openai.com/index/unlocking-the-codex-harness/)

## Architecture and ownership

| Component | Responsibility |
|---|---|
| `VoiceInteractionHandling` | Existing stable PTT interaction for Gemini or Groq |
| `onFinalTranscript` | Sole voice→agent handoff; fires only on a completed, authoritative transcript |
| `AppCoordinator` | Owns voice state and Codex answer state; responds to PTT, menu actions and sleep |
| `CodexRunning` | Testable agent runtime interface; accepts question and streamed text callback |
| `CodexAgentCoordinator` | Single active turn, UI state, 75ms text-paint batching, interruption, persisted conversation ID and late-callback filtering |
| `CodexAppServer` | Spawns Codex CLI subprocess, sends JSON-RPC, reads framed JSONL, coordinates request/turn completion and timeouts |
| `CodexWire` / `CodexLineFramer` | Pure protocol parsing and split-byte framing, including fragmented Unicode and oversized-line rejection |
| `PillView` / `PillPanelController` | Mouse-transparent, non-activating voice/answer surfaces; full answer is also copyable from menu |

Each turn gets a separate **supervised subprocess**. The CLI stores thread state, so follow-ups resume through `thread/resume`. If a turn is interrupted, its subprocess is terminated and its late packets cannot update a new interaction. This avoids a stuck subprocess holding the next turn hostage. It adds startup overhead, which should be measured before optimizing long-lived process reuse.

## Safety boundaries

At M2 we supply `sandbox: "read-only"` and `approvalPolicy: "never"`, use an empty temporary working directory, ask Codex not to call tools, reject hosted approval requests, and stop on recognized command/file/MCP tool items. This reduces accidental side effects **but is not a hard guarantee that the agent process cannot read local files**: read-only Codex sandboxes may permit reads and local MCP configuration may grant separate capabilities. Strong OS-level file-read isolation and explicit tool authorization are required before distributing or describing the assistant as fully tool-isolated.

M2 does not grant macOS Accessibility, Screen Recording, or computer-control permissions. It does not provide a computer-use bridge, screenshots, or file-edit actions. The agent has no API to invoke the computer-use tool from Companion.

The app stores only the Codex thread ID under `companionCodexThread` in UserDefaults. The Codex CLI may separately persist thread contents in its normal local history, and transcribed speech is transmitted to the selected speech provider and Codex's backend. **New conversation** clears Companion's thread pointer, not historical Codex data.

For diagnostic tracing, developers may launch with `COMPANION_CODEX_TRACE=1`. Logging is limited to internal stage names and message byte lengths; it does not print input speech, answers, or credentials. Off by default.

## Reliability design

- Read stdout continuously. A macOS `FileHandle.availableData` reader correctly streams small JSONL messages; the first `read(upToCount: 16384)` implementation waited and timed out on initialize. This was found by a real Swift client test and fixed.
- One request ID → one checked continuation; reply/error/timeout/exited process resolves it once.
- A turn's `turn/completed` notification can arrive before the `turn/start` RPC response; the terminal event is retained and applied when the turn ID is known.
- Server-initiated approval requests fail closed rather than leaving a pending request forever.
- Short RPC deadlines (initialize 12s, resume 20s, thread start 25s, turn start 20s); full Codex turn has a 100s deadline.
- Retain no more than 60,000 answer characters, and batch display updates at ~75ms intervals; full answer is copyable from menu.
- Pressing PTT during agent output interrupts and hides the previous response; physical key-up stops microphone before awaiting remote work.
- New conversation resets thread identity. Stop answer cancels current agent execution while preserving the last good conversation thread.
- The passive floating panel remains `ignoresMouseEvents=true`, `canBecomeKey=false`, `canBecomeMain=false` and never steals keyboard focus.

## Verification

- Existing Gemini Live, Groq, CoreAudio, window and race tests remain green.
- New tests cover RPC packet parsing, split UTF-8/JSONL framing, server-vs-client IDs, terminal failures, forbidden tool detection, streaming delta and item-completed fallback, bounded lines, focus-safe expanded panel, provider-neutral handoff, follow-ups, an interrupted old stream sending stale tokens, and visible terminal failures.
- **Real Swift Codex adapter probe:** first turn completed in ~3.9s with streaming text; second subprocess resumed the **same thread ID** and correctly answered using the previously established code word. This was run independently because `xcodebuild` did not pass the custom environment flag into the optional XCTest network runner.
- The rendered pill preview was inspected separately and saved at `evaluations/evidence/ui-previews/pill-m2-preview.png`.
- Final Debug XCTest run: **56 tests, 55 executed, one optional live test skipped, zero failures**. The conditional XCTest was skipped because `xcodebuild` did not forward the environment flag; the standalone Swift probe above did run real Codex inference and follow-up. Release build is separately verified during commit preparation.

## How to test on your Mac

1. Stop an older running Companion instance in Xcode. Open `MacVoiceCompanion.xcodeproj` and run the `MacVoiceCompanion` scheme.
2. Hold **Command + Option** (either side) briefly to begin, speak “Explain race conditions simply” for 5 seconds, and release. The microphone must go off immediately. The current shortcut uses [modifier-state polling](../../voice/COMMAND_OPTION_SHORTCUT.md) rather than permission-gated global keyboard event monitors.
3. Once the final transcript appears, you should see **Connecting to Codex**, then **Codex responding**, with streamed text in a new panel.
4. Ask “Give me another example” via PTT. The response should remember the topic.
5. Interrupt a long answer by holding PTT again. The previous answer should stop updating, and the new question should take over.
6. Open the Companion menu to scroll/copy the full answer. Use **Stop answer** or **New conversation** as appropriate.
7. To isolate Codex from microphone issues, type a question in the menu field **Test Codex without microphone**, then click **Ask**.
8. Repeat rapidly, including immediately after waking from sleep, and observe whether the pill ever remains stuck or the previous answer reappears.

## Remaining acceptance / deferred work

Physical speech-to-Codex integration, app switching, menu focus, long answers, error recovery in a running Xcode build and repeated rapid PTT require hands-on testing. Voice synthesis, screenshots, file access, computer actions, approvals, and installation/distribution are deliberately deferred to later milestones.
