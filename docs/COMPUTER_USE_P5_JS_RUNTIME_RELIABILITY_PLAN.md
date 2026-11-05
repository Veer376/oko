# P5 — JavaScript Runtime Reliability: design and verification contract

**Status:** Proposed architecture + first source-test foundation, **not** a production-runtime change.

**Base:** `main` at `8591244` (verified P0–P4 closure).

**Branch:** `p5/js-runtime-reliability`.
**Scope:** MVC's existing `ComputerUse` JavaScript evaluator and its Swift/MCP error path; preserve the `Veer376/cua` native driver, permissions, installed apps, and previously collected evidence.

## Objective and non-goals

Build an evaluator that is **correct for its documented JavaScript subset**, **fails closed with respect to native side effects**, and **explains each failure without revealing user data**. A failed task must be attributable to a known phase, or explicitly marked `unclassified`; a successful tool invocation must never be confused with an independently verified desktop effect.

The three November 4 evaluator failures are real observed symptoms, not proven defects in `wrapAsync` or in model-generated code. One had an earlier completed native observation; detailed exception provenance is unavailable from the retained diagnostic envelope. The five-minute pre-tool gap is also a **separate provider/model/transport latency investigation**, not evidence of a slow evaluator. Do not fabricate a root cause. See `docs/COMPUTER_USE_P0_P4_HANDOFF_2026-11-05.md`.

**Out of scope in this phase:** a new JS engine, broad agent prompt tuning, automatic retries of desktop input, changing native-driver identity/signing/TCC, new browser permissions, rewriting P0–P4 evidence, or treating controlled fixtures as general real-world task success.

## Actual system boundaries (audit)

```text
Swift/Codex tool request
  -> MCP call and host authorization
  -> Runtime.execute (one active cell per connection)
  -> forked Node evaluator worker
  -> repl.wrapAsync (Acorn parse + persistent-binding rewrite)
  -> vm.Script / vm.runInContext (JS execution)
  -> facade validation -> worker IPC -> Runtime native dispatcher
  -> native driver receipt / cleanup -> MCP structured result
  -> Swift correlated diagnostics / P4 inspector
```

Existing safeguards are valuable and remain: one supervised evaluator process/connection, one native dispatch lane, per-cell time budget, worker reset on fatal timeouts, native pending-work accounting, no automatic replay on uncertain side effects, native authority fencing, and sanitized/allowlisted journals. The fork is the **sole** native authority. Current tests already cover many timeouts, native refusals, disconnects and cleanup states. Do not duplicate them without new assertions.

**Risk:** `worker.ts` currently sends a text `error` on completion; `runtime.ts` maps most failed completions to `reason: evaluation_error` and fallback `execution_failed`. Distinct parser, generated-JS, realm, promise and facade failures collapse into this envelope. This is an **observability gap**; classification is not necessarily a repair for any of the three failures.

## Reliability invariants (must hold after every P5 change)

1. **Authorized delivery only.** A native call starts only under its current owner/lease; Stop/reset/disconnect fences new native input. Never broaden allowed apps or action types.
2. **Delivery certainty survives every error.** `not_dispatched`, `dispatched/completed`, and `unknown` are separate from `failed`/`succeeded`; no error re-labels an earlier native *input* receipt as absent. Read-only observations may have run without any mutating input receipt. Never automatically replay an unknown effect.
3. **One completion per cell.** No orphan promises, multiple MCP completions, stale-worker output in a new cell, or success while native work is unsettled.
4. **Predictable reset.** Fatal worker timeout/crash clears JS bindings and requires exact cleanup/authority retirement before another action. Ordinary user-code exceptions do not unnecessarily reset the kernel.
5. **No private data in diagnostics.** Never journal evaluated JS source, prompt text, window contents, clipboard, screenshots, arbitrary exception messages/stacks, credentials, or raw filesystem paths. Failure taxonomy must be fixed-enum/low-cardinality.
6. **Truthful claims.** `isError` means tool failure; a native completion receipt is not an independent fixture postcondition. 'Inconclusive' is not counted as pass.

## Design decision: typed origin × delivery × recovery

Do **not** replace the existing `ControlIssue` contract or overload its `delivery` field. Extend the worker→runtime completion contract **additively** with a bounded origin classification. Existing MCP consumers continue to receive `isError` and `structuredContent.error` as before. Proposed diagnostic fields are optional and can be feature-gated until proven compatible.

| Failure source | Candidate stable classification | Required proof | Safe recovery |
| --- | --- | --- | --- |
| Invalid incoming MCP envelope/arguments | `protocol_validation` | Tool schema rejected before execution | Correct request, no native dispatch |
| Original JavaScript parse failure | `source_syntax` | Parser rejects original cell | Correct source, no native dispatch |
| Valid source but persistent-binding transform/compiled wrapper fails | `repl_transform` | Pre-transform source accepted, transformed script rejected | Fix wrapper in a tested change; no native dispatch |
| Ordinary evaluated-code throw / rejected promise | `js_exception` / `js_rejection` | Error at execution/settlement phase | Correct code; preserve kernel if safe |
| Facade API input validation | `facade_validation` | Valid cell, invalid arguments, no provider admission | Correct arguments; no native dispatch |
| Native policy refusal | `native_refusal` | Typed pre-dispatch refusal | New authorized request; no replay assumption |
| Provider/IPC failure after admission | `native_uncertain` | Admission exists, receipt/cleanup uncertain | Fence and independently observe first |
| VM or parent deadline | `deadline` | Supervisor deadline/VM timeout event | Retire kernel and await cleanup |
| Worker abnormal exit or lost IPC | `worker_failure` | Process lifecycle event | Retire, confirm native cleanup, reconnect |
| Evidence insufficient | `unclassified` | Missing or ambiguous phase information | Never guess root cause |

These are **proposed project classifications**, not names prescribed by MCP or OpenTelemetry. Alongside `failureKind`, record `failureStage` (`request`, `transform`, `compile`, `execute`, `settle`, `facade`, `native`, `worker`) and a bounded standard exception type when safely knowable. The actual delivery/outcome/cleanup fields remain authoritative and orthogonal. Classify only when stage-specific evidence exists; `unclassified` is preferable to a false attribution.

For the actual incident, do not infer `repl_transform` from a generic `evaluation_error`: one of three failures followed a successful native read, and that distinction must remain visible.

## Work plan (small, reversible commits)

| Stage | Change | Verification / completion criterion |
| --- | --- | --- |
| **P5.0 — Foundation** | Preserve clean P0–P4 base; add a standalone deterministic JS-cell contract corpus, this plan and explicit runner instructions. No runtime semantics changed. | Existing checks still green; new tests have actual assertions and are discovered by `npm run check`; no signed GUI launched |
| **P5.1 — Precise failure telemetry** | Add a backward-compatible, allowlisted worker→parent classification. Instrument phase boundaries without raw exception contents in the journal. Update P4 explorer to display origin vs delivery. | Red test first for each missing classification; synthetic error injection proves no data leakage; old MCP response contract preserved |
| **P5.2 — Parser/REPL correctness** | Use corpus and minimized seeded cases to reproduce any `wrapAsync` defect; fix **only** proven mismatches. Preserve persist/redeclare semantics; diagnose expression vs statements, destructuring, semicolons, functions/classes and top-level `await`. | Each fix has pre-fix red and post-fix green regression; zero unexpected behavioral diffs in golden corpus |
| **P5.3 — Async/worker lifecycle** | Prove boundary cases for unawaited/late promises, nested native RPC, worker crash, VM timeout, parent timeout, Stop, stale generation, IPC disconnect, and exact cleanup. | Deterministic injected failures; no unintended dispatch/replay; one completion; recovery works only after confirmed retirement |
| **P5.4 — Full acceptance** | Run source gates; targeted Swift integration; separately opt-in controlled signed fixture at fixed build/driver hashes; inspect independent oracles and trace completeness. | No regression vs 24/24 P3 baseline; all new fault cases classified or explicitly inconclusive; unknown delivery never presented as certainty; no private journal leaks |

## Test design — ensure the tests themselves are trustworthy

- **Source contracts:** table-driven golden code snippets with expected normalized outputs, initialized bindings, failure state, and native dispatch count. Each case runs in an isolated evaluator fixture; repeat cases to catch state leakage. A mock provider must emit an explicit `recordNativeCall` receipt when simulating delivered input; merely returning a value from `provider.call` does **not** prove native input delivery.
- **Deterministic chaos:** inject exceptions at **specific stage boundaries** rather than random sleeps; use seeded mutation cases with seed recorded on failure and a single minimized reproducer. Do not equate seeded fuzzing with exhaustive proof.
- **Independent native oracle:** a disposable fixture verifies which window was actually changed. A returned native receipt alone cannot pass a desktop task.
- **Negative assertions:** ensure no native dispatch for parser/API validation failures, no second completion, no leaked data in journals, no new authorization after Stop, no implicit replay after uncertain input.
- **Runner discovery:** `ComputerUse/package.json` selects `tests/*.test.mjs`. Keep new test files at this path unless the selector is explicitly changed and discovery count checked.
- **Guard against weak tests:** before fixing a bug, demonstrate a failing test on the old revision. At least once per new suite, prove a deliberately inverted expectation fails in an isolated scratch copy, then restore it. Do not add snapshot-only tests that can pass while the targeted invariant is broken.
- **No misleading metrics:** track `classified failures / all failed JS cells`, `native-unknown / native-dispatched attempts`, `unintended effects / independently inspected attempts`, `trace-complete / attempts`, and successful vs failed latency distributions with explicit denominators. Do not announce a production SLO from small local cohorts.

## CI and release gates

| Gate | Where | Blocks progression |
| --- | --- | --- |
| G0 source | Developer loop and every commit | TypeScript typecheck, ESLint, Prettier check, build, Node tests, Python tests; no desktop side effects |
| G1 integration | Before runtime merge | Real worker subprocess + mock provider, injection tests, Swift `CodexClientTests` and `ComputerUseBridgeTests`, deterministic parser corpus |
| G2 signed controlled | Before replacing installed candidate | Signed Companion + pinned driver + disposable fixture, immutable build/driver hashes, independent effects + no-replay tests |
| G3 operational | After safe, explicit promotion | Bounded sanitized diagnostics, categorized failures, preserved rollback build; inspect failed and inconclusive cohorts separately |

**Rollback:** a P5 change is never installed merely because it passed source tests. Keep P0–P4 signed candidate unchanged until G2; revert a single offending P5 commit or restore the previous built artifact by verified hash, without changing driver identity or TCC.

## P5.0 foundation execution record (November 5, 2026)

- Repo base: `8591244`; local Node.js `v24.14.0`; pinned fork `dc65afd44fc35b7ae70c390aaedac2df04de5791`, verified clean in the isolated P5 worktree.
- `ComputerUse/npm run check`: **167/167 Node tests** and **24/24 Python tests** passed, including the new 16-case P5 contract corpus; TypeScript, ESLint, Prettier, and build passed. The source contract corpus exercises a real VM compile and a forked runtime using a synthetic provider. It does not operate the desktop.
- **Negative harness control:** a scratch-only copy of the corpus with the expected value of `4 + 5` deliberately changed from `9` to `999` failed as expected. The original suite remains unchanged and green; this establishes that the selected assertion is capable of catching that regression, **not** that all bugs are detectable.
- First red run revealed an **incorrect test-double assumption**: a returning mock provider is not a native-input receipt. The corpus now separately checks read-only native observations and a mock that explicitly records a delivered input receipt. This was a test-design correction, not a production-runtime fix.
- Setup caveat: a fresh worktree needs the ignored pinned `vendor/veer376-cua` checkout for source-provenance Python tests. The first full check failed solely because it was absent; after verifying the pinned clean checkout, the full gate passed. No driver was installed or launched.
- **Dependency audit follow-up:** `npm ci` warned of 13 advisories overall; `npm audit --omit=dev` reports **three production dependency advisories** (two high, one moderate): `zod` 3.x (high; major-version fix suggested), transitive `body-parser` (high) and `fast-uri` (moderate). Applicability to the actual local MCP transport is **not yet established**. Do not blindly apply a major upgrade or assert this code is exploitable. Track dependency triage and a tested remediation before any new installed-runtime release.

## P5.1 — source implementation and verification (November 5, 2026)

The supervised worker now attaches a **trusted, bounded** `failureOrigin` (`kind`, `stage`) to a failed cell. Source parse/transform errors are classified at the compiler boundary, rejected evaluated promises are classified at settlement, and branded facade/native failures preserve their original origin through realm promises. The parent runtime verifies the origin before exposing it in the **additive** MCP `structuredContent.failureOrigin` field and the `execution_end` journal event; legacy `structuredContent.error` (code, phase, delivery, cleanup, recovery and correlation ID) remains untouched. Fatal deadlines and worker exits are derived from the parent's own lifecycle, not string matching. Unproven cases report `unclassified / unknown`.

The origin set is defined centrally for the runtime under `ComputerUse/src/shared/failure-origin.ts`. The Python diagnostics reader, timeline projection, and standalone P4 viewer independently allowlist the same closed pairs, rejecting forged or content-bearing values at each reading boundary. Tests cover journal → bounded reader → timeline projection and viewer normalization. The viewer shows only origins on traces with correlated backend metadata; app-only live observations do **not** suddenly acquire backend evidence.

Verification on the isolated P5 worktree: `ComputerUse/npm run check` **176 Node + 25 Python passing**, `DeveloperTools/DiagnosticsViewer/npm run check` **11 tests passing** including HTTP authentication/host/origin protections, and root reliability/timeline/P3 **29 + 11 + 23 Python passing**. TypeScript build, ESLint and Prettier checks pass. The P5.1 tests cover syntax errors, rejected JS, facade validation, native input validation/refusal, unknown post-admission outcomes, a caught native refusal followed by an unrelated JS failure, worker timeouts/reset, malformed metadata, and absence of evaluated source/error text in journals. The first root `npm run check` found a **test-data mistake** (index 0 is valid); changing the intentionally invalid fixture index to -1 restored the true pre-dispatch test. The first viewer run on a fresh checkout also exposed a build-order defect (`tests` ran before `dist/` existed); its gate now runs `build` before `test` and passes.

**Not proven by these tests:** whether any of the three historic errors was a source syntax, transformer, runtime, or model-code failure; a new signed desktop task result; broad Swift app-suite status; production error-rate improvement. The original incident retains its documented uncertainty. Driver identity/TCC and the installed Companion are unchanged.

**Swift integration verification limit:** an isolated `xcodebuild build-for-testing` on the P5.1 worktree succeeded. The following targeted `CodexClientTests` / `ComputerUseBridgeTests` `test-without-building` run stalled before reporting any test cases, with macOS Xcode service/Intents registration errors (`NSCocoaErrorDomain 4097`). That test task was stopped without touching the installed signed app or native driver. It is **not a passing integration run**; re-run this gate in a healthy test-host environment before merging P5.1 into `main` or promoting an installed candidate.

## P5.2 — declaration semantics and fail-closed parsing (November 5, 2026)

Five independently reproduced defects were converted to red tests **before their fixes**, using the existing worker and a disposable VM context:

1. **Strict-mode demotion:** hoisted function assignments were prepended *before* the original `"use strict"` directive, so strict code could run in sloppy mode. Hoists now follow the full directive prologue, preserving comments and automatic semicolon insertion. A subsequent non-leading `"use strict"` stays non-directive.
2. **Lost standalone declarations:** expression-first parsing treated standalone `function name(){}`, `async function`, generators and `class Name{}` as expressions. They appeared to succeed but had no persistent binding in the next cell. The parser now prefers the original script's declaration interpretation for a single direct top-level declaration.
3. **`let` destructuring misread as indexing:** `let [a, b] = [1, 2]` could be interpreted as an assignment to `let[a,b]` instead of a declaration. Script declaration precedence fixes this while preserving explicit parenthesized member expressions.
4. **Persistent binding hazards:** top-level declarations could mutate the evaluator's global prototype via `__proto__`, overwrite native helper entrypoints (`cua`, `nodeRepl`, `console`), or silently fail to assign non-writable global names (`undefined`, `NaN`, `Infinity`). These bindings (plus previously reserved `globalThis` and `__cuaInternalLogs`) now fail during transformation, before execution. Nested function locals retain normal language scoping. This is a correctness guard, **not** a VM sandbox or a defense against intentionally written arbitrary global assignments.
5. **Implicit syntax repair with native side effects:** the old outer-parenthesis stripping fallback transformed invalid source such as `(await nativeCall();)` into valid executable code. Malformed code is now rejected without native dispatch, while valid parenthesized expressions continue working.

**Test evidence:** initial new corpus had **5 failures / 8** against the unchanged P5.1 transformer. Later minimized probes reproduced and failed on the named-declaration, `let`-destructuring, and malformed-parentheses cases before each correction. The full `p5-repl-correctness.test.mjs` corpus is now green, including 48 deterministic combinations of leading comments, directives, ASI, function hoisting, destructuring, and class persistence. Existing P5.0/P5.1 tests remain separate. A parser-only local microbenchmark on Node 24 found typical short-cell transformation costs of about **1.4–6.6 ms/1,000 cells** before and **2.4–7.8 ms/1,000 cells** after, depending on source shape. This is not worker, model, or desktop-action latency.

**Known explicit subset:** `var` declared *only* inside a loop header or nested block is scoped to the asynchronous wrapper and does not persist into another cell, even though ECMAScript `var` is normally function-scoped. Preserving arbitrary nested `var` correctly would require a separate scope/hoisting design, not a blind textual rewrite; no such rewrite is included in P5.2. This limitation must not be represented as a successful persistence check. The three historic incident errors remain unattributed without matching sanitized evidence. The Swift XCTest host stall and missing new signed-GUI acceptance noted above remain open release gates.

## Standards and external guidance reviewed (November 5, 2026)

- [Node.js v24 `node:vm`](https://nodejs.org/download/release/v24.14.0/docs/api/vm.html): `vm` is **not** a security mechanism; synchronous script timeouts do not replace a supervised wall deadline; `afterEvaluate` microtask mode changes cross-context promise scheduling.
- [Node.js v24 child processes](https://nodejs.org/download/release/v24.14.0/docs/api/child_process.html): track `fork` IPC, process exit/disconnect, and termination explicitly; a kill signal is not proof that a dispatched native effect never happened.
- [MCP tools specification (2026-07-28)](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/main/docs/specification/2026-07-28/server/tools.mdx): distinguish protocol errors from executable tool errors (`isError`); a model needs actionable execution failures to self-correct. Check actual installed SDK compatibility rather than applying spec changes blindly.
- [OpenTelemetry error recording](https://opentelemetry.io/docs/specs/semconv/general/recording-errors/): low-cardinality error type, explicit failed-operation semantics and consistent metric/span classification. We can adopt the semantics **without** adding an OTel runtime dependency.
- [Google SRE testing for reliability](https://sre.google/sre-book/testing-reliability/), [monitoring](https://sre.google/sre-book/monitoring-distributed-systems/) and [canary releases](https://sre.google/workbook/canarying-releases/): failure testing, latency/errors/saturation visibility, small reproducible rollouts, and independent verification.
- [ECMAScript 2026, directive prologues](https://tc39.es/ecma262/2026/): a leading `"use strict"` is a semantic directive only when it remains in the initial directive prologue; hoisting synthetic statements before it is not semantics-preserving.
- [MDN `var` semantics](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/var): `var` is function-scoped, not block-scoped; fidelity for nested declarations requires explicit hoisting/scope treatment.

## Immediate handoff

**Next phase after P5.2:** P5.3 should test and harden asynchronous worker lifecycle (stale promises, Stop, crash, reset, deadline, native admission), with independently observed side effects and zero automatic replay of uncertain input. Correctness improvements in P5.2 are **source-only** until a separately controlled signed fixture and healthy Swift integration host approve them. The three older failures remain `unclassified` until corresponding sanitized evidence is acquired from an actual matching candidate.
