# Mac Voice Companion

Status: Codex client foundation implemented (October 12, 2026): isolated runtime home, persistent process, queued chat turns and explicit Stop. Signed-app login and real agent-work acceptance remain pending. Working name is not a brand decision.

## Purpose
Build a native macOS push-to-talk AI companion. Hold a shortcut, speak, release, receive a streamed answer, optionally spoken aloud. A stable snapshot of the initial app/window accompanies the request. Later work may include browser/native action, task delegation, and cross-app memory.

## Project map
- [Product contract](docs/PRODUCT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Decisions](docs/DECISIONS.md)
- [Roadmap](docs/ROADMAP.md)
- [Test plan](docs/TEST_PLAN.md)
- [Integration tests and native Mac acceptance checklist](docs/INTEGRATION_TESTING.md)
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
- [M1 background voice research](docs/M1_VOICE_RESEARCH.md)
- [M1 same-audio provider benchmarks — Groq/Gemini/Codex](docs/M1_AUDIO_BENCHMARK_2026-10-10.md)
- [Inside Codex — interactive architecture guide](docs/codex/atlas.html)

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Expose a working demo publicly within a bounded seven-day probe; do not confuse a demo with validated product demand.

## Native M0 foundation (implemented)

The `MacVoiceCompanion.xcodeproj` is generated from `project.yml` with XcodeGen. The push-to-talk shortcut is **Command + Option on either side of the keyboard**, held for approximately 120 ms. It polls the macOS login session's modifier state rather than installing global keyboard event monitors. No keyboard permission prompt is requested. A Start/Stop recording action in the Companion menu provides a keyboard-independent fallback. See the [current shortcut guide](docs/COMMAND_OPTION_SHORTCUT.md).

### Cursor-following companion

- The **tiny, 56 × 30-point capsule** stays visible and tracks each cursor movement, including idle. It normally sits **18 points diagonally below-right** of the pointer, and flips left and/or above at display edges with anti-flicker hysteresis. No mouse freedom zone or follow delay; native window placement is sampled at up to 120 Hz without rebuilding SwiftUI per tick.
- The capsule remains visible in idle and during voice/Codex activity. **Control + Shift + P** opens a separate card below it containing exactly one transcription, response, or error. The character stays anchored during the expansion. The card scrolls after reaching 280 points high.
- You can move the cursor into the content card to scroll; moving well outside the pill/content area collapses it and resumes cursor tracking. Repeating the shortcut also collapses.
- The capsule is **click-through, nonactivating**, and cannot become key/main. The separate content card accepts scrolling without stealing keyboard focus. Long drags outside the capsule dim it; the cursor timer stops if explicitly hidden.
- The original 56×30 charcoal pill retains its teal status indicator and adds idle, listening, speaking, and error animations. Speaking is reserved for real speech playback, not text streaming. See [the final architecture](docs/PILL_MAIN_INTEGRATION.md).

Build/run and perform the real Mac manual checklist in [M0_RUN.md](docs/M0_RUN.md). Do not assume the first green unit test run means OS-level shortcut reliability has been verified.

![Rendered M0 pill preview](docs/assets/pill-m0-preview.png)

## Native M1 — microphone + live Gemini / Groq transcription

M1 captures microphone samples while the shortcut is held and displays live text below the pill. **Gemini `gemini-3.5-transcribe-live` is the default** and receives continuous PCM through a WebSocket; it emits explicit interim and finalized transcription segments. Gemini stays selected regardless of recording duration or failure; there is no automatic provider switch. The Groq Whisper overlapping-file path remains selectable in the menu. Typed capture/provider errors remain visible, and the recorder stops immediately at shortcut release. See M2 for the downstream Codex agent.

The developer credentials are loaded from `GEMINI_API_KEY` or `GROQ_API_KEY` (or `~/.config/projects/.env`) at runtime, never embedded in the app or checked in. This is **not** a distributable authentication strategy. Native Groq and Gemini calls both succeeded using a synthetic voice fixture, and the user has confirmed real microphone dictation works. Read [the Gemini Live guide](docs/M1_GEMINI_LIVE.md) and [M1_IMPLEMENTATION.md](docs/M1_IMPLEMENTATION.md).

![Rendered M1 transcript overlay](docs/assets/pill-m1-preview.png)

## Native M2 — Codex reasoning and streamed answers

Final transcripts and typed input share one Codex conversation. Additional requests queue behind active work; a recording press alone no longer interrupts it. The client keeps a healthy server across turns and exposes Stop/Force stop, queue controls and New conversation. Development mode uses explicitly requested **full access**, with scratch as the working directory rather than a filesystem sandbox. Approval UI remains an enhancement.

Companion uses its own `~/Library/Application Support/MacVoiceCompanion/Codex/config.toml` and login. Use **Sign in to Companion's Codex** in the menu before submitting work. The installed `codex-cli 0.157.0` is the tested protocol target; model defaults are in the app-owned config. See the [current design and implementation record](docs/CODEX_CLIENT_DESIGN.md). The M2 guide below records the earlier read-only prototype and its historical validation.

![Rendered M2 answer overlay](docs/assets/pill-m2-preview.png)

## Window context — stage 1

The source captures one external window and carries its original scene through transcription and queued requests. **Attach window screenshot to Codex** defaults on; **Allow Screen Recording…** requests permission only on your action. Captured PNGs are actual image inputs. Failures report unavailable context without substituting another window. AX snapshots and native Mac actions are not implemented. See [the current contract and signed-app acceptance checklist](docs/SCENE_CAPTURE.md); automated regressions do not establish native capture or model accuracy.

See [M2 architecture, safety boundaries, verification and manual checklist](docs/M2_CODEX_INTEGRATION.md).
