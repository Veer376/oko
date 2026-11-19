# Understanding Codex — source-backed study guide

Open **[atlas.html](atlas.html)** in Chrome or Safari. It is a standalone interactive course with chapter navigation, diagrams, code samples, quizzes, and source references. The page works offline; external source links require an internet connection.

The guide was created on 2026-10-10 for the native Mac voice-companion project and begins from first principles.

## Reading order

1. **Chapters 1–3:** Agent loop, inference and tool permissions. Read [Unrolling the Codex agent loop](https://openai.com/index/unrolling-the-codex-agent-loop/) (January 23, 2026).
2. **Chapters 4–6:** Codex Core, harness and App Server. Read [Unlocking the Codex harness](https://openai.com/index/unlocking-the-codex-harness/) (February 4, 2026).
3. **Chapters 7–9:** Thread/item/turn state, rich UI streaming, safety and failure handling.
4. **Chapters 10–12:** Codex versus other runtimes, our Swift application design and a reading route through the Rust repository.

## Canonical sources

- [App Server protocol](https://learn.chatgpt.com/docs/app-server)
- [Codex source](https://github.com/openai/codex)
- [Codex as a platform](https://developers.openai.com/blog/codex-as-a-platform)
- [Run long horizon tasks](https://developers.openai.com/blog/run-long-horizon-tasks-with-codex)
- [Sign in with ChatGPT / app-server](https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server)

## Learning conventions

- Every chapter explains what a component does, why it exists, and how it relates to our voice companion.
- Wire messages and pseudocode are illustrative unless stated otherwise. Generate version-specific schemas with `codex app-server generate-json-schema --out ./schemas` before using them in code.
- Conversation state is assembled by the runtime and model interface; do not conflate a model call with a durable thread.
- Existing local protocol tests confirmed initialization, an ephemeral thread, streaming completion, and one synthetic-image input. They did not test real microphone capture, durable resume, or steering.

The full local path is `/Users/aryaveer/Projects/mac-voice-companion/docs/agent/codex/atlas.html`.
