# Mac Voice Companion

Status: M1 live-transcription prototype implemented; real microphone permission/device QA pending (October 10, 2026). Working name is not a brand decision.

## Purpose
Build a native macOS push-to-talk AI companion. Hold a shortcut, speak, release, receive a streamed answer, optionally spoken aloud. A stable snapshot of the initial app/window accompanies the request. Later work may include browser/native action, task delegation, and cross-app memory.

## Project map
- [Product contract](docs/PRODUCT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Decisions](docs/DECISIONS.md)
- [Roadmap](docs/ROADMAP.md)
- [Test plan](docs/TEST_PLAN.md)
- [OpenClicky evaluation](docs/REFERENCE_OPENCLICKY.md)
- [Risks and questions](docs/QUESTIONS.md)
- [M0 shortcut/overlay research](docs/M0_RESEARCH.md)
- [M0 run and manual verification](docs/M0_RUN.md)
- [M1 live transcription — implementation, validation and run guide](docs/M1_IMPLEMENTATION.md)
- [M1 background voice research](docs/M1_VOICE_RESEARCH.md)
- [M1 same-audio provider benchmarks — Groq/Gemini/Codex](docs/M1_AUDIO_BENCHMARK_2026-10-10.md)
- [Inside Codex — interactive architecture guide](docs/codex/atlas.html)

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Expose a working demo publicly within a bounded seven-day probe; do not confuse a demo with validated product demand.

## Native M0 foundation (implemented)

The `MacVoiceCompanion.xcodeproj` is generated from `project.yml` with XcodeGen. It uses a small SwiftUI menu bar shell, Sindre Sorhus' KeyboardShortcuts 3.1.0, and a non-activating mouse-transparent AppKit panel. Default push-to-talk shortcut: **Control + Shift + Space**, customizable from the menu. The standalone M0 milestone had no microphone; M1 now adds it.

Build/run and perform the real Mac manual checklist in [M0_RUN.md](docs/M0_RUN.md). Do not assume the first green unit test run means OS-level shortcut reliability has been verified.

![Rendered M0 pill preview](docs/assets/pill-m0-preview.png)

## Native M1 — microphone + incremental Groq transcription

M1 captures microphone samples while the shortcut is held, displays overlapping short-clip Groq Whisper previews below the pill, and replaces provisional text with authoritative full-utterance transcription on release. Typed capture/provider errors remain visible, and the recorder stops before final network requests. No Codex agent or screenshot integration yet.

The developer credential is loaded from `GROQ_API_KEY` or `~/.config/projects/.env` at runtime, never embedded in the app or checked in. This is **not** a distributable authentication strategy. A native `URLSession` Groq request succeeded using a synthetic voice fixture; hardware microphone tests are pending. Run the app and review [M1_IMPLEMENTATION.md](docs/M1_IMPLEMENTATION.md) for the macOS permission step, test evidence and limitations.

![Rendered M1 transcript overlay](docs/assets/pill-m1-preview.png)
