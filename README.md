# Mac Voice Companion

Status: the current Paper & Ink increment unifies compact pill content and the expanded right panel, retains ordinary chat history/native skills, and binds voice versus composer speech to each submission (October 15, 2026). Workspace selection is Coming soon; new chats use Scratch and historical chats keep their folders. Human-message editing is removed. Automated verification passes; signed acceptance remains pending in [SIDE_PANEL.md](docs/SIDE_PANEL.md); installation/relaunch remains separately authorized.

## Purpose

Computer control has an app-owned executor, forwarding CLI and bundled skill, with background delivery by default and one-request foreground allowance. Signed trials verified native AX discovery and background Notes creation/text edits. Stage Manager thumbnails are rejected as full-window screenshots; broader native input compatibility and visual grounding remain unaccepted. Model coordinates and private routing remain gated. See [COMPUTER_CONTROL.md](docs/COMPUTER_CONTROL.md).

Build a native macOS push-to-talk AI companion. Hold a shortcut, speak, release and receive a streamed spoken answer. Composer submissions stay silent until their speaker icon is clicked. A stable snapshot of the initial app/window accompanies the request. Later work may include browser/native action, task delegation, and cross-app memory.

## Project map
- [Product contract](docs/PRODUCT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Computer control: ownership, commands and acceptance](docs/COMPUTER_CONTROL.md)
- [Decisions](docs/DECISIONS.md)
- [Roadmap](docs/ROADMAP.md)
- [Test plan](docs/TEST_PLAN.md)
- [Integration tests and native Mac acceptance checklist](docs/INTEGRATION_TESTING.md)
- [Experimental local streaming speech (Chatterbox Turbo 4-bit)](docs/LOCAL_TTS.md)
- [M2.5 streaming spoken responses (ElevenLabs)](docs/M2_5_STREAMING_SPEECH.md)
- [Voice capture and transcription recovery diagnostics](docs/VOICE_RELIABILITY.md)
- [OpenClicky evaluation](docs/REFERENCE_OPENCLICKY.md)
- [Risks and questions](docs/QUESTIONS.md)
- [M0 shortcut/overlay research](docs/M0_RESEARCH.md)
- [Current Command + Option modifier-only shortcut](docs/COMMAND_OPTION_SHORTCUT.md)
- [Interaction tracing, timeline export and diagnostic logs](docs/INTERACTION_TRACING.md)
- [Correlated diagnostics, manual content capture and bounded agent inspection](docs/DIAGNOSTICS.md)
- [M0 run and manual verification](docs/M0_RUN.md)
- [M1 live transcription — implementation, validation and run guide](docs/M1_IMPLEMENTATION.md)
- [M1 Gemini Live streaming provider and test evidence](docs/M1_GEMINI_LIVE.md)
- [M2 Codex App Server agent, UI and test guide](docs/M2_CODEX_INTEGRATION.md)
- [Codex client design, runtime ownership and implementation](docs/CODEX_CLIENT_DESIGN.md)
- [Paper & Ink conversation panel, context ownership and acceptance](docs/SIDE_PANEL.md)
- [M1 background voice research](docs/M1_VOICE_RESEARCH.md)
- [M1 same-audio provider benchmarks — Groq/Gemini/Codex](docs/M1_AUDIO_BENCHMARK_2026-10-10.md)
- [Inside Codex — interactive architecture guide](docs/codex/atlas.html)

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Expose a working demo publicly within a bounded seven-day probe; do not confuse a demo with validated product demand.

## Native M0 foundation (implemented)

The `MacVoiceCompanion.xcodeproj` is generated from `project.yml` with XcodeGen. The push-to-talk shortcut is **Command + Option on either side of the keyboard**, held for approximately 120 ms. It polls the macOS login session's modifier state rather than installing global keyboard event monitors. No keyboard permission prompt is requested. A Start/Stop recording action in the Companion menu provides a keyboard-independent fallback. See the [current shortcut guide](docs/COMMAND_OPTION_SHORTCUT.md).

### Cursor-following companion

- The **tiny, 56 × 30-point capsule** appears during interactions, then hides after eight idle seconds. While visible, it tracks each cursor movement unless compact content is being read. It normally sits **18 points diagonally below-right** of the pointer, and flips left and/or above at display edges with anti-flicker hysteresis. No mouse freedom zone or follow delay; native window placement is sampled at up to 120 Hz without rebuilding SwiftUI per tick.
- One content surface is compact beside the pill or expanded into the right panel. **Control + Shift + P** toggles hidden/visible at the last explicitly selected location, defaulting to compact. Expand/Collapse moves the same conversation; Close preserves work and draft.
- Compact content stays fixed while approached or hovered, dismisses when moving away, and preserves its interaction for reopening. The pill and compact card expire after eight idle seconds; hover/previews pause expiry. Dismissal resumes pill cursor tracking. The expanded panel remains visible when another app receives focus.
- The capsule is **click-through, nonactivating**, and cannot become key/main. The separate content card accepts scrolling without stealing keyboard focus. Long drags outside the capsule dim it; the cursor timer stops if explicitly hidden.
- The original 56×30 charcoal pill retains its teal status indicator and adds idle, listening, speaking, and error animations. Speaking is reserved for real speech playback, not text streaming. See [the final architecture](docs/PILL_MAIN_INTEGRATION.md).

Build/run and perform the real Mac manual checklist in [M0_RUN.md](docs/M0_RUN.md). Do not assume the first green unit test run means OS-level shortcut reliability has been verified.

![Rendered M0 pill preview](docs/assets/pill-m0-preview.png)

## Native M1 — microphone + live Gemini / Groq transcription

M1 captures microphone samples while the shortcut is held and displays live text below the pill. **Gemini `gemini-3.5-transcribe-live` is the default** and receives continuous PCM through a WebSocket; it emits explicit interim and finalized transcription segments. Gemini stays selected regardless of recording duration or failure; there is no automatic provider switch. The Groq Whisper overlapping-file path remains selectable in the menu. Typed capture/provider errors remain visible, and the recorder stops immediately at shortcut release. See M2 for the downstream Codex agent.

The developer credentials are loaded from `GEMINI_API_KEY` or `GROQ_API_KEY` (or `~/.config/projects/.env`) at runtime, never embedded in the app or checked in. This is **not** a distributable authentication strategy. Native Groq and Gemini calls both succeeded using a synthetic voice fixture, and the user has confirmed real microphone dictation works. Read [the Gemini Live guide](docs/M1_GEMINI_LIVE.md) and [M1_IMPLEMENTATION.md](docs/M1_IMPLEMENTATION.md).

![Rendered M1 transcript overlay](docs/assets/pill-m1-preview.png)

## Native M2 — Codex reasoning and streamed answers

Final transcripts and typed input share one Codex conversation. Additional requests queue behind active work; a recording press alone no longer interrupts it. The client keeps a healthy server across turns and exposes Stop/Force stop, queue controls and New conversation. Development mode uses explicitly requested **full access**; New conversations use Scratch; workspace selection is disabled as Coming soon. Historical chats retain their working folders. These folders are not filesystem sandboxes in this mode. Approval UI remains an enhancement.

Companion uses its own `~/Library/Application Support/MacVoiceCompanion/Codex/config.toml` and login. Use **Sign in to Companion's Codex** in the menu before submitting work. The installed `codex-cli 0.157.0` is the tested protocol target; the client explicitly requests Luna Low at Standard speed on each turn. Shortcut press and panel opening prepare the runtime without sending a model prompt. See [latency behavior and opt-in benchmark](docs/CODEX_LATENCY.md). See the [current design and implementation record](docs/CODEX_CLIENT_DESIGN.md). The M2 guide below records the earlier read-only prototype and its historical validation.

![Rendered M2 answer overlay](docs/assets/pill-m2-preview.png)

## Window context — stage 1

Voice captures one external window at shortcut press and carries that scene through transcription and queueing. Composer screenshots are explicitly attached; a combined voice/composer submission preserves each separate scene. **Attach window screenshot to Codex** defaults on; **Allow Screen Recording…** requests permission only on your action. Captured PNGs are actual image inputs. Failures report unavailable context without substituting another window. The separate MCP backend provides selected-app AX/native actions and authorized existing-Chrome DOM control; its integration and acceptance limits are documented in [COMPUTER_USE_MCP.md](docs/COMPUTER_USE_MCP.md). See [the current contract and signed-app acceptance checklist](docs/SCENE_CAPTURE.md); automated regressions do not establish native capture or model accuracy.

See [M2 architecture, safety boundaries, verification and manual checklist](docs/M2_CODEX_INTEGRATION.md).

## Paper & Ink conversation panel

**Control + Shift + P** toggles compact/expanded conversation content at the last explicit location. Voice opens compact content when hidden; an open right panel stays open. Explicit expansion focuses its composer, while automatic voice presentation preserves external focus. Both surfaces share streamed Markdown, media, Copy and speech controls; the expanded panel adds history, composition and chronological Working/tool details only when actual activity exists. Final response controls show total Codex turn time. The compact card is 168 points tall with floating glass Expand/Close controls. Routine icons have tooltips and accessibility labels. Hiding preserves draft, work and speech.

Opening captures nothing. **Add current window** or `/context` creates the exact preview used by Send. `/image`, `/file`, paste and drops stage immutable copies; images are native model inputs and other files are local tool references. Assets expire after 24 hours when unpinned; missing historical previews remain unavailable. Skills apply to the next accepted message only.

If the expanded composer was open at voice press, the recording binds that draft. Live transcription appears after preserved typed text; finalization submits combined text, draft inputs and the recording-bound screenshot. Explicit screenshots remain separate. Silence/cancellation/failure preserves the draft without submitting. Speech follows immutable request origin: automatic for voice, manual for composer. New voice capture cancels playback; presentation changes do not change speech policy.

The workspace entry is disabled as **Coming soon**, showing the actual folder. New chat uses Scratch; history reopens earlier chats with their original folder bindings and memory-only drafts. Editing/version controls are removed. Embedded images/manual videos and clickable usage-limit URLs remain supported; video analysis and global `~/.agents/AGENTS.md` bridging are deferred. Slash-freeze cause and signed resolution require targeted evidence. See [the contract and acceptance checklist](docs/SIDE_PANEL.md).

Model selection in the menu bar supports installed local Ollama models alongside Luna. See [Codex model selection](docs/CODEX_MODELS.md) for setup, availability checks and verification limits.

Computer use runs through a separately installed MCP backend and signed helper. See [setup and ownership](docs/COMPUTER_USE_MCP.md).
