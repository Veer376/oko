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
- [Inside Codex — interactive architecture guide](docs/codex/atlas.html)

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Expose a working demo publicly within a bounded seven-day probe; do not confuse a demo with validated product demand.
