# Mac Voice Companion — Engineering Contract

Scope: this repository. Keep decisions proportional to the current native macOS Swift prototype; do not introduce architectural layers or dependencies for appearances.

Prefer familiar icon-only controls for routine actions, with tooltips and accessibility labels. Retain text for meaningful context, status, and unfamiliar or destructive actions.

## Computer Use driver source (mandatory)

`Veer376/cua` is the **sole authoritative native-driver fork**. See [ComputerUse/AGENTS.md](ComputerUse/AGENTS.md) and [ComputerUse/README.md](ComputerUse/README.md). The installed signed local driver is `CuaDriverLocal.app`, NOT official `CuaDriver.app`. Preserve the fork's `select_text` and pinned commit; do not silently substitute official driver binaries, old vendor checkout or unreviewed patches. Keep the native signing/TCC identity and preserve active sessions. Review upstream PRs individually in the fork and update pin only after tests.

## Start with the real code

1. **Trace before editing.** Read the affected implementation, callers, state owners, and existing tests. For nontrivial features, establish the user-visible invariant, owning state, external effects, cancellation/failure behavior, and verification before implementation; extend an existing boundary when it fits. `Sources/` is the implemented behavior; `docs/ARCHITECTURE.md` includes future design. `project.yml` generates `MacVoiceCompanion.xcodeproj`—update the specification when build configuration changes.
2. **One owner for each mutable resource.** Make the owner of recordings, agent turns, window state, timers, observers, and child processes clear. Avoid parallel Booleans that duplicate authoritative session or phase state.
3. **Treat asynchronous ordering as part of correctness.** Respect Swift actor isolation and `Sendable` boundaries. After a suspending `await`, re-check the current session/generation and cancellation before publishing or acting. Release native resources at the right lifecycle boundary. For nontrivial stateful changes, dry-run normal, cancelled, and out-of-order flows through the *actual code* before testing; see `$audit` for the full method.
4. **Preserve macOS behavior, not just compilation.** Audio capture/format changes, global shortcuts, AppKit/SwiftUI panel focus, display geometry, system notifications, TCC permissions, and code signing need targeted regression evidence. A signed running app and an XCTest host are not interchangeable.
5. **Keep external boundaries replaceable.** Prefer small, explicit interfaces where providers, hardware, or subprocesses truly vary. Avoid speculative protocols, DI containers, whole-app rewrites, and abstractions that hide side effects. Make network/process failure and cleanup observable without exposing secrets.
6. **Make states and errors truthful.** Distinguish silence, recoverable warnings, cancelled work, and terminal failures; never suggest microphone permissions for an unrelated transcription/network failure. Ensure interruptions leave the app usable.

## Validate and work safely

7. **Match checks to risk.** Run focused tests for touched logic; cross-component work warrants `scripts/test-integration.sh automated` and appropriate broader tests. See `docs/INTEGRATION_TESTING.md` for manual acceptance. Mocked, native-panel, live-service, and signed-hardware tests prove different things. Report skips and unknowns rather than calling them passes. Profile before asserting performance regressions.
8. **Keep work agent-friendly and scoped.** Preserve others' unstaged changes, avoid unrelated cleanup, use discoverable names and deterministic fixtures, document non-obvious contracts at their owner, and report what changed and what was actually verified. Update affected current-behavior documentation when behavior changes; distinguish implemented contracts, proposals, and historical evidence. Don't alter TCC/signing/credentials, elevate Codex permissions, or run real-hardware tests without specific authorization.
9. **Diagnose from evidence.** For reported failures or missing diagnostic evidence, use the repo-local [diagnose skill](.agents/skills/diagnose/SKILL.md) (`$diagnose`). Establish the broken invariant and causal mechanism before choosing a correction. When evidence cannot distinguish plausible causes, identify the missing observation and propose a targeted capture/reproduction plan; do not present a workaround or a hypothesis as a verified fix.

For a requested engineering review, use the repo-local [audit skill](.agents/skills/audit/SKILL.md) (`$audit` in Codex). It is diagnostic by default, not permission to implement its findings. Put pending work in `notes.md` and verified durable project context in `MEMORY.md`; don't duplicate them here.
