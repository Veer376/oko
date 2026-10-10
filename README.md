# Mac Voice Companion

Status: documentation-only baseline, October 10, 2026. No app code yet. Working name is not a brand decision.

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
- [M1 voice input research — no implementation yet](docs/M1_VOICE_RESEARCH.md)
- [M1 same-audio provider benchmarks — Groq/Gemini/Codex](docs/M1_AUDIO_BENCHMARK_2026-10-10.md)
- [Inside Codex — interactive architecture guide](docs/codex/atlas.html)

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Expose a working demo publicly within a bounded seven-day probe; do not confuse a demo with validated product demand.

## Native M0 foundation (implemented)

The `MacVoiceCompanion.xcodeproj` is generated from `project.yml` with XcodeGen. It uses a small SwiftUI menu bar shell, Sindre Sorhus' KeyboardShortcuts 3.1.0, a non-activating and fully mouse-transparent AppKit panel, generation-guarded press/release state transitions, and unit tests. Default PTT demonstration shortcut: **Control + Shift + Space**, customizable from the menu. It does **not** record sound yet.

Build/run and perform the real Mac manual checklist in [M0_RUN.md](docs/M0_RUN.md). Do not assume the first green unit test run means OS-level shortcut reliability has been verified.

![Rendered M0 pill preview](docs/assets/pill-m0-preview.png)
