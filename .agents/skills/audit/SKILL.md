---
name: audit
description: Audit this Swift/macOS companion's engineering correctness, architectural boundaries, async lifecycles, native behavior, testing, performance evidence, and agent-friendly maintainability. Use when asked to audit/review reliability or design, including $audit or /audit. Do not invoke for ordinary implementation without an audit request.
---

# Engineering audit — Mac Voice Companion

Objective: find **actionable, evidence-backed** failure modes and expensive design mistakes before they spread. A clean bill of health is an acceptable outcome. **Read-only by default:** investigate and report; make no production changes or automatic refactors unless separately requested. Safe test/build runs may generate local artifacts as described below.

## Establish the scope

1. Read the current user request, `AGENTS.md`, `git status --short`, affected `Sources/` and `Tests/`, and relevant configuration. Respect a narrow scope; for a whole-app audit, map the main flows before deep dives. Don't alter unrelated dirty files or interfere with the active macOS session.
2. Treat code, configuration and observed behavior as ground truth. Use `docs/ARCHITECTURE.md`, `docs/INTEGRATION_TESTING.md`, and `MEMORY.md` as context; distinguish plans, previously observed facts, and implementation. Check whether a suspicious pattern is reachable, not merely present.
3. Map how user events travel through shortcut → recording → Groq/Gemini → Codex → pill, plus cancellation, sleep/wake, and UI expansion when in scope. Identify the owner and lifetime of each mutable resource.

## Investigate selectively

Use these nine lenses; **report findings only where evidence warrants them**:

| Lens | Look for |
| --- | --- |
| **S1 Architecture** | Coupling, duplicative logic/state, unused models, unjustified abstractions, wrong responsibility boundaries or dependency direction. |
| **S2 State / concurrency** | Swift 6 actor / `Sendable` violations, logical races across `await`, stale session callbacks, double completion, task cancellation, reentrancy. |
| **S3 Lifecycle / resources** | Leaked taps, processes, WebSockets, timers, observers; premature teardown; retry storms; unbounded memory, resource or task lifetimes. |
| **S4 macOS integration** | Audio route changes, permissions/signing, menu/hotkey behavior, nonactivating windows, click-through/scroll/focus, multi-display, sleep/wake. |
| **S5 Service / agent boundaries** | Provider contracts, JSON-RPC and streaming state, Codex sandbox/approval boundaries, timeouts, backpressure, partial failures, credential handling. |
| **S6 Errors / UX** | Correct terminal vs recoverable severity, silence handling, honest status/subtitles, viable retry and reset behavior. |
| **S7 Tests / evidence** | Important untested event orders and native flows, false confidence from mocks, skipped tests, nondeterminism, missing build/Release/CI validation. |
| **S8 Performance** | Measured main-thread work, text re-layout, cursor timer cost, energy or allocation growth; no performance claims from code style alone. |
| **S9 Agentic maintainability** | Discoverable entry points, clear module contracts, single sources of truth, deterministic test seams, implicit side effects, reproducible setup and documentation drift. |

Read [Swift/macOS review details](references/swift-macos.md) when evaluating platform, concurrency, or agent-runtime risks; avoid loading platform detail irrelevant to the scope.

## Dry-run real execution paths

For high-risk stateful findings, **walk the actual code**, not an idealized architecture. Follow [flow-trace method and scenarios](references/flow-traces.md).

1. Name the triggering event, owning session/generation, state, and live resources.
2. Follow calls and callbacks in order, recording state/resource changes and each `await` or dispatched task.
3. Reorder events at suspension points: key-up before startup, interruption during streaming, older completion after newer press, duplicate error, teardown while a timer is pending, etc.
4. Compare observed guards and cleanup with the intended invariant. Describe a plausible failing event sequence **only if the code permits it**. Mark assumed scheduling/device behavior as unverified.
5. Derive the smallest reproducible regression test or manual acceptance step. A thought-level dry-run is a hypothesis generator, **not** proof of runtime failure or a replacement for tests.

Do this for consequential paths or suspicious behavior, not for every trivial function.

## Verify proportionally

- Prefer existing focused XCTest coverage and `scripts/test-integration.sh automated` when safe. `scripts/test-integration.sh all` exercises the broader suite; it regenerates the Xcode project and writes local test artifacts, so inspect current state and check for unexpected diffs afterward. Never silently discard user changes.
- Opt-in `native-mic`, authenticated service calls, OS permission prompts/changes, TCC resets, pointer automation, signing changes, sleep/wake, and restarting the running app **are not default audit actions**. Ask before causing them; describe unverified hardware behavior accurately.
- Review Apple's current documentation when platform semantics are uncertain. Do not confuse green mocked tests with a signed, real-device acceptance test or confuse static inspection with a measured performance result.

## Rank and report

Use **P0** for critical safety/security/data-loss or severe resource-control failures; **P1** for significant user-visible or high-impact reliability defects; **P2** for material correctness/maintainability/test gaps; **P3** for minor evidenced improvements. Separate **confirmed**, **probable**, and **needs validation**. Do not promote an opinion or a non-reproduced hypothesis to a defect.

Return a concise prioritized table. Each actual finding needs: **file:line** (or specific call path), failure scenario / broken invariant, severity and confidence, smallest sensible correction, and a verification method. Include dry-run steps for timing-dependent findings. Summarize strengths and important unverified risks separately. If there are no actionable findings, say so. No quotas, mandatory refactors, unsolicited edits, or invented test results.
