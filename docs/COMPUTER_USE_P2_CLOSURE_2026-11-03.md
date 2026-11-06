# P2 closure — Computer Use end-to-end diagnostics

**Date:** 2026-11-03 (IST)
**Status:** **P2 diagnostic acceptance complete** for the controlled, signed
Companion **text/composer → Codex → Computer Use → native driver** path. P3
reliability acceptance is **not** complete. P2 source is intentionally
**uncommitted and not deployed as the permanent installed runtime**, pending
human review. Do not treat this as release/merge approval or as microphone-path
acceptance.

## Acceptance evidence

- Signed Companion binary: `/Applications/Companion.app`, arm64 image UUID
  `2D7AE803-F590-3A4F-A193-41DB0CFC74D8`.
- Independent native fixture postconditions were recorded separately from the
  Codex/Computer Use native receipts; a completed tool is **not** scored as a
  successful desktop effect.
- **16/16 distinct signed-app interactions have complete, authenticated
  source-joined diagnostic snapshots**; **0 incomplete, 0 missing, 0 capture
  gaps**. App capture health reports zero dropped records/bytes, omissions,
  writer errors, encoding errors, rotation failures and export failures.
  The selected backend journal UUID is read from `get_status` and used for
  exact-run selection, not inferred from wall-clock timestamps.
- The same 16 signed-app scenarios were scored by an independent fixture
  oracle: **13 passed, 3 failed, 0 inconclusive** (81.25% verified pass rate).
  These are **P3 baseline outcomes**, *not* a P2 telemetry pass percentage.
- P2 reports process-local interval distributions only. **Do not sum the
  app and backend intervals or claim a full end-to-end latency**: separate
  processes lack a guaranteed common monotonic timebase. Native `tool_end`
  within the 16-case cohort: **n=16, p50≈298.44 ms, p95≈893.96 ms**; small
  sample. Companion `computerUseToolCompleted`: **n=12, p50=754 ms,
  p95=1701 ms**; small sample.
- After signed acceptance, the opt-in checkpoint backend was retired and the
  **original installed `connection.json` and `bootstrap.py` restored
  byte-for-byte**, relaunching the signed Companion. The normal installed
  release is `9ec89336e43cadc71558` and has no checkpoint opt-in. The
  long-lived signed native fork driver was **not restarted or replaced**.

### Immutable evidence and reproduction

The source rows, snapshots and scorer output live outside the repository in
`~/.local-system/scratch/2026-11-03/p2-matrix-2/`:

| File | Purpose |
| --- | --- |
| `signed-p2-final.jsonl` | 16 independently captured fixture outcomes plus exact tool, interaction and backend-run IDs |
| `timelines/<interactionUUID>.json` | 16 independently saved, healthy, complete joined diagnostic snapshots |
| `closure-scorecard.json` | Read-only integrated verdicts, capture coverage, source-local latency populations |

SHA-256 source rows:
`8aa93f38779858aeac02e911d0e6c2f40a5bfd6fece521fad5229ed422a492e5`.
SHA-256 scorecard:
`42b59400ee424e044b06375b92cee65b6e894c496ab466d2988960a0bde02c93`.

```bash
python3 scripts/evaluate-reliability.py \
  --input ~/.local-system/scratch/2026-11-03/p2-matrix-2/signed-p2-final.jsonl \
  --timeline-directory ~/.local-system/scratch/2026-11-03/p2-matrix-2/timelines
```

Historical signed trials from before the checkpoint-enabled runtime remain
**incomplete**; they were not retroactively marked complete or mixed into this
new 16-case denominator. The source capture is narrowly scoped to authorized
native fixture interactions, not arbitrary end-user desktop operations.

## One REAL end-to-end diagnosis — window focus transition failed

- **Scenario:** `signed.p2f.s04_focus_transition`
- **Interaction:** `e185e73c-ccd2-4a77-a611-7ea2db16f687`
- **Tool call:** `073a9171-d21d-48ce-a53b-e38d73640302`
- **Exact backend run:** `7946cbf3-f379-44e9-811b-5fb2d93c57ac`.

The requested effect was to click the fixture's sibling **window B** and make
B the key window, starting from independently confirmed **window A key**.

| Layer / check | Real observation | Meaning |
| --- | --- | --- |
| Signed app / Codex | Interaction started, admitted, input dispatched, tool activity observed | The request entered the intended pipeline |
| Companion bridge | `computerUseResponseReceived` **833 ms**; `computerUseToolCompleted` **853 ms** | The application received a completed tool response |
| Computer Use backend | Three completed native spans (**95.57 ms**, **52.73 ms**, **610.15 ms**), with native receipt on the last span | Native calls were dispatched and a completion receipt returned |
| Backend overall | `execution_end` **820.97 ms**; `tool_end` **823.36 ms** | The tool path completed without a reported execution error |
| Independent fixture state | Target A clicks **0/0**; B clicks **1/1** | Correct sibling received the click |
| Independent focus postcondition | `B becomes key`: expected **true**, observed **false** | **User-visible outcome failed** |
| Capture integrity | Both app/backend streams present; **0 gaps**, **0 omitted records**, current app launch; zero capture-health losses | This is a complete diagnosis, not a missing-telemetry guess |

**Verdict:** **FAILED — postcondition mismatch despite native receipt**.
The diagnostic-tool-specific verdict `operation_completed_unverified` correctly
does not claim desktop success merely because the native operation completed.
The independent fixture adds authoritative postcondition evidence and marks
the scenario **failed**. The logs locate the discrepancy **after native
dispatch/receipt, at actual window focus state**. They do **not** yet
establish whether focus policy, targeting, or window activation behavior is
the root cause; that investigation belongs in P3.

This illustrates why the P2 join matters: Codex and the native bridge may
report completion while the real macOS UI does not satisfy the task. P2 can
expose that distinction with IDs, provenance, timings, and independently
verified before/after state.

## Verification performed for closure

- `ComputerUse/npm run check`: passed typecheck, ESLint, formatting,
  production compilation, **151/151 Node tests**, **24/24 backend Python
  tests**.
- `python3 -m unittest discover -s Tests -p 'test_reliability*.py'`:
  **29/29 passed**.
- `python3 -m unittest discover -s Tests -p 'test_computer_use_timeline.py'`:
  **9/9 passed**.
- Fixture compiled successfully as the actual Swift 6 executable with
  `xcrun swiftc -swift-version 6 -framework AppKit ... -o <scratch binary>`.
  Its executable serialization self-test passed **6 checks**. A bare
  `swiftc -typecheck` invocation, which differs from the fixture build
  invocation, emitted an actor-isolation error at its top-level initializer;
  the **real executable compile succeeded**. No signed fixture or driver was
  replaced during this verification.
- `git diff --check`: passed. Main source HEAD remains `8fcba32`; P2 edits
  remain uncommitted in `.worktrees/p2-diagnostics` for review.
- Original installed profile restored with verified SHA-256 matches after
  graceful Companion quit; Companion relaunched. Driver `CuaDriverLocal`
  long-lived process PID `38379` stayed present.

## Explicit P3 carry-over — not claimed as P2 failures

1. Initial `s05_scroll_matrix2`: target-selection mismatch; a corrected
   actionable child scroll target passed in `s05_scroll_child_matrix2`.
2. `s04_focus_transition`: correct sibling click but B failed to become key.
3. `s04_ax_raise_b`: `AXRaise` path refused; no verified focus transition.

P3 still requires repeatability, classified failures, Stop/cancel delivery
uncertainty, recovery and reconnect coverage across controlled trials; the
above 16 scenarios are a baseline, **not** final reliability acceptance.
Voice-origin testing and any persistent developer diagnostics viewer are
outside this narrowly verified P2 exit and must not be silently implied.
