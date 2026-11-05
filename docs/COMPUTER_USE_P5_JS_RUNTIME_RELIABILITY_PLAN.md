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

## P5.3 — worker lifecycle and asynchronous ownership (November 5, 2026)

P5.3 source changes remain inside the parent runtime and forked worker; **no native driver, signing identity, installed app, policy, or permissions are changed**. A controlled, fake native provider is used throughout; an observed receipt is not independent proof of a real desktop effect.

### Reproduced faults (red tests before fixes)

1. **Post-completion timer mutation:** a `setTimeout` created in cell A could execute after `done` and change global variables that cell B later observed. The worker now owns timers by execution ID, cancels each cell's pending timers at `done`, and forbids scheduling or clearing a timer outside its owning active cell. This deliberately excludes cross-cell background timers.
2. **Swallowed timer exception:** an awaited cell could stall until its deadline because the wrapper swallowed `throw` inside a scheduled callback. The worker reports a fixed, content-free `timer_exception` message and the parent retires the kernel as `js_exception / execute`, without inventing a deadline or exposing the exception string.
3. **Undispatched second timer race:** the first timer could throw and the second timer in the same event-loop turn could still emit a native RPC before the parent received the exception. The worker now synchronously fences `current`, cancels same-cell timers and revokes its facade before sending the failure IPC message. A direct worker-protocol test was red until that extra fence was added.
4. **Unhandled rejection hidden by unrelated suspended await:** the worker recorded the rejection but awaited a separate never-settling top-level promise, reporting a later deadline instead. If an actual `unhandledRejection` occurs before `ready_to_complete`, the worker now fences immediately and reports a content-free `unhandled_rejection`; the parent classifies `js_rejection / settle` and retires the kernel. Rejections with an already-ready completion continue through the existing check-phase barrier, preserving ordinary catch/persistence behavior.
5. **Lost authorization ignored until deadline:** a failed host `authorize` recheck on a worker message was silently dropped while the worker remained active. The parent now records a fixed `authorization_revoked` issue (or an existing typed `ControlFailure`), revokes that generation, kills its worker and completes with a bounded error. It never forwards arbitrary host exception strings. Earlier completed native receipts and uncertainty remain authoritative.

### Added safety and regression tests

`ComputerUse/tests/p5-worker-lifecycle.test.mjs` uses a real forked Node worker and an explicit synthetic native provider. It verifies: deferred timers never run in the next cell; active timer failures classify correctly; normal and cleared timers work; native in-flight failure stays `unknown` with no replay; a same-turn timer cannot emit a second native RPC after failure; unhandled rejection cannot hide behind a suspended await; stale IPC cannot stop a new cell; abnormal worker exit retires the kernel; authorization loss interrupts a cell instead of mislabeling it as a deadline; a completed input receipt remains `dispatched` after later authorization loss; and Stop erases pending timers and bindings. The earliest baseline tests were intentionally run red, including the same-turn worker IPC race, before production edits.

**Verification:** `scripts/test-p0-p4-source.sh` passes **201 Computer Use Node**, **25 Computer Use Python**, **11 Diagnostics Viewer**, and **63 scoped P0–P4 Python** tests with typecheck, lint, formatting, and build; no desktop interaction was requested. The 11-test P5.3 worker suite also passed **five consecutive independent processes (55/55)** to check time-sensitive race repeatability, not statistical production reliability. Parent/worker behavior preserves the existing `structuredContent.error` code, phase, delivery, cleanup and recovery contract. The installed Companion binary and signed `CuaDriverLocal` driver were not changed.

**Limits:** These failures were reproduced in isolated Node test fixtures and are **not a proven explanation** for the three November 4 historical tool failures. The parser still has the documented nested-`var` persistence limitation. Neither `node:vm` nor per-cell timer fencing is a secure OS sandbox for adversarial code; a malicious same-cell CPU loop still requires the existing supervisor timeout and child-process retirement. Standalone Swift XCTest execution previously stalled at host registration; signed controlled desktop acceptance, dependency triage and merge gates remain outstanding.

## P5.4 — release candidate acceptance attempt (November 5, 2026)

**Decision: HOLD — G0 and isolated staged-runtime verification pass, but the Swift and signed-GUI gates have not passed.** No merge, deployment, installed runtime switch, native driver replacement, TCC change, or new desktop action was performed. The installed P3 baseline is protected. Do not claim P5.4 acceptance from the P3 result or the source tests below.

| Gate | Verified result | Decision |
| --- | --- | --- |
| **G0 — source** | `bash scripts/test-p0-p4-source.sh` was rerun **after** adding the P5.4 preflight verifier and documentation: 201/201 Computer Use Node, 25/25 backend Python, 63/63 scoped Python, 11/11 Diagnostics Viewer; build, lint and formatting all passed. | **Pass** |
| **G1 — Swift test host** | Previous P0–P4 xcresult was independently read: 127/127 passed at the older candidate. One bounded P5.4 `xcodebuild test-without-building` retry using the P5 worktree's existing test build made no test progress, logged `NSCocoaErrorDomain 4097` service-registration errors, and was stopped at 120 seconds. Its incomplete xcresult lacks a readable `Info.plist`/summary; it is **not** a passing test run. The isolated orphan XCTest host was terminated by exact executable path, without touching `/Applications/Companion.app`. | **Blocked** |
| **G1 — frozen runtime / mock provider** | `ComputerUse/scripts/install-upstream-runtime.py` froze P5.3 `c727d08` into a private, standalone runtime at `~/.local-system/scratch/2026-11-05/p54-staged/installed/upstream`, selecting only `dev.macvoicecompanion.computeruse.fixture`. Release `cb30a12c8454767f2a21`; 5,887 packaged file hashes verified; frozen `dist/runtime/worker.js` SHA-256 `5ee0bf841979b5f1487df664f910c038d067ebbf79698468b2ca59fb7cfb476b` equals the verified source build; pinned driver SHA-256 `90fb4c50beec61c4b44e5711cbc8b456804eb2c18cc8efe529a53a0856954d23`. The staged smoke performed four real frozen-worker/synthetic-provider scenarios and exactly two synthetic native calls, with no replay after unknown delivery. A deliberate worker-manifest hash alteration failed before evaluation. Both installed app and driver signatures passed `codesign --verify --strict`. | Pass **only for isolated package and synthetic worker** |
| **G2 — signed GUI and independent desktop oracle** | macOS console preflight returned `locked_or_off_console`; no current disposable fixture was running (the archived P3 fixture PID had exited). The live installed Companion executable still had archived P3 SHA-256 `38cbeb0fed6483039ccf2be59cfb2535fbbe6940878f67a092c135ae4aa3ef8c`, and its active backend was **old** release `8db0b4059bf7617b2409`, not the staged P5 release `cb30a12c8454767f2a21`. Reusing the 24/24 historical P3 effects would silently test the wrong runtime; no native input or GUI test was attempted. | **Blocked** |

**How to resume G1/G2:** Require an unlocked on-console macOS session and a healthy XCTest test host for a new scoped Swift result. Create a **fresh, isolated fixture** with independent before/after state and exact target/sibling windows. Test the P5 staged worker through a separately controlled signed Companion candidate using its explicit release hash—**not** the active old P3 installed backend. Keep both previous signed binary hashes and the active profile available for rollback; do not replace a live profile or driver as a shortcut. Re-run Stop during preparation and after JS admission, uncertain native effects, exact cleanup, no-replay recovery, and full trace correlation. Certify only trials with verified independent effects and complete authenticated trace coverage; mark everything else incomplete or failed, not pass. Once these gates pass, compare the controlled P5 cohort against the historical fixed-fixture 24/24 baseline without treating either fraction as an estimate of production reliability.

**Private evidence paths:** the frozen release/profile and positive/negative smoke logs are in `~/.local-system/scratch/2026-11-05/p54-staged/`; the bounded XCTest attempt and incomplete result bundle are in `~/.local-system/scratch/2026-11-05/p54-swift-targeted/`. Do not commit raw fixture screenshots, prompts, runtime profiles, or diagnostic journals. The committed `scripts/p5-staged-smoke.mjs` is a reusable integrity plus synthetic-effect gate, not an alternative to the signed desktop oracle.

## Standards and external guidance reviewed (November 5, 2026)

- [Node.js v24 `node:vm`](https://nodejs.org/download/release/v24.14.0/docs/api/vm.html): `vm` is **not** a security mechanism; synchronous script timeouts do not replace a supervised wall deadline; `afterEvaluate` microtask mode changes cross-context promise scheduling.
- [Node.js v24 child processes](https://nodejs.org/download/release/v24.14.0/docs/api/child_process.html): track `fork` IPC, process exit/disconnect, and termination explicitly; a kill signal is not proof that a dispatched native effect never happened.
- [MCP tools specification (2026-07-28)](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/main/docs/specification/2026-07-28/server/tools.mdx): distinguish protocol errors from executable tool errors (`isError`); a model needs actionable execution failures to self-correct. Check actual installed SDK compatibility rather than applying spec changes blindly.
- [OpenTelemetry error recording](https://opentelemetry.io/docs/specs/semconv/general/recording-errors/): low-cardinality error type, explicit failed-operation semantics and consistent metric/span classification. We can adopt the semantics **without** adding an OTel runtime dependency.
- [Google SRE testing for reliability](https://sre.google/sre-book/testing-reliability/), [monitoring](https://sre.google/sre-book/monitoring-distributed-systems/) and [canary releases](https://sre.google/workbook/canarying-releases/): failure testing, latency/errors/saturation visibility, small reproducible rollouts, and independent verification.
- [ECMAScript 2026, directive prologues](https://tc39.es/ecma262/2026/): a leading `"use strict"` is a semantic directive only when it remains in the initial directive prologue; hoisting synthetic statements before it is not semantics-preserving.
- [MDN `var` semantics](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/var): `var` is function-scoped, not block-scoped; fidelity for nested declarations requires explicit hoisting/scope treatment.
- [Node.js `process` events (v24)](https://nodejs.org/download/release/v24.20.0/docs/api/process.html): `unhandledRejection` is reported after an event-loop turn without a handler; `rejectionHandled` may follow when a handler is attached later. The evaluator's explicit policy is to fail and fence a still-suspended cell on an observed unhandled rejection rather than misreporting its later deadline.
- [Node.js child process IPC](https://nodejs.org/download/release/v24.14.0/docs/api/child_process.html): an IPC send callback only confirms sending, not receipt or execution; crash/timeout/Stop must retain independent native delivery accounting and exact cleanup.

## Immediate handoff

**P5.4 release decision remains HOLD.** Unlocking the Mac permits a fresh signed-fixture attempt but does not by itself resolve the XCTest host failure or prove the staged P5 candidate is running inside a signed app. Do not alter the active P3 installation/desktop owner for a green metric. The three historical errors remain `unclassified` without matching sanitized evidence.

## Post-hardening acceptance attempt — November 5, 2026

**Updated decision: HOLD — G0 and G1 now pass; G2 is incomplete.** This newer evidence supersedes the earlier XCTest-host blocker above, but does **not** supersede the requirement for signed-app desktop effects with a verified P5 backend. The five reliability commits through `977a333` remain isolated on `p5/js-runtime-reliability`; no merge, deployment, installed profile switch, driver replacement, TCC change or production input replay occurred.

| Gate | Directly observed evidence | Decision |
| --- | --- | --- |
| G0 source | `ComputerUse/npm run check`: 281/281 Node tests, 25/25 Computer Use Python tests, typecheck, ESLint, Prettier and build passed. The separately completed P0–P4 scoped source gate at this commit also passed 63 additional Python tests and 11 Diagnostics Viewer tests. | **Pass** |
| G1 immutable runtime | Source was rebuilt and frozen privately at `~/.local-system/scratch/2026-11-05/p5-g2-candidate/installed/upstream`. Release `29d9faa39fb2961d47a5`; 5,889 packaged file hashes passed verification; 4/4 frozen-worker/synthetic-provider smoke scenarios passed with two synthetic native calls. The `dist/server.js` SHA-256 matched the frozen release. Fixture bundle ID was the sole selected app. | **Pass — package and synthetic runtime only** |
| G1 signed Swift app | Fresh `xcodebuild build-for-testing` succeeded from the P5 worktree using private derived data. The separately built `MacVoiceCompanion.app` passed strict code-signature verification (Team `ZR8V3P2QB6`, bundle `dev.macvoicecompanion.prototype`); executable SHA-256 `eaf986fb0e118cb0ed4d5d620d16423607a830735bef14152653a2ac37d14c58`. Three first targeted `ComputerUseBridgeTests` passed, followed by the full `ComputerUseBridgeTests` + `CodexClientTests`: **127/127 passed, zero failures**, from the new `.xctestrun`. The prior macOS test-host stall did not recur. | **Pass — Swift integration** |
| G2 direct native subset | Built a separate, signed, two-window fixture and started a temporary signed `CuaDriverLocal` daemon at a private socket. Against the source backend byte-matching the frozen P5 package, the fixture independently recorded **five exact target-window clicks** and **zero sibling clicks**. The existing native acceptance harness then requested sibling focus; its independent oracle reported both windows `key: false` and the fixture `active: false`, so the required `sibling key window` precondition timed out. Screenshot, background targeting, Stop/cleanup and recovery cases were **not** completed. This is a **failed/incomplete full trial**, not a signed-app success. The temporary fixture PID `18914` and driver PID `18965` were terminated by verified executable paths. | **Partial native evidence only; full trial incomplete** |
| G2 signed app to P5 profile | The installed active Companion (PID `9478`) remained the signed P3 binary SHA-256 `38cbeb0fed6483039ccf2be59cfb2535fbbe6940878f67a092c135ae4aa3ef8c`, configured for backend release `8db0b4059bf7617b2409`. `ComputerUseInstallation.root` resolves the current macOS user's fixed Application Support path; setting the process `HOME` variable does **not** change that Foundation home resolution. The newly signed test app uses the **same** bundle identifier, so launching it without an independently isolated configuration would still target P3 or risk sharing the active app's state. No such signed-P5 GUI claim was made. | **Blocked** |

**Release prerequisites still missing:** an isolated, correctly signed Companion *running the exact staged P5 release*; a fresh disposable fixture that reliably establishes independent target/sibling foreground preconditions; signed app-mediated tests for screenshot, Stop before/after dispatch, precise cleanup/no replay, recovery and complete trace correlation. Do not weaken the oracle to count an unfocused sibling as a pass or silently point the active P3 app at P5. Address isolation through a deliberately designed test-only candidate profile/bundle and independently validated app state (or a separate logged-in GUI test user) before another G2 attempt.

**Evidence retained privately:** `~/.local-system/scratch/2026-11-05/p5-g2-candidate/` contains the frozen release, signed derived app/test product, `swift-targeted.xcresult`, `swift-integration.xcresult`, exact build/test logs, native acceptance input/config, temporary driver log and fixture oracle. The full native acceptance log points to its private `ComputerUse/research/evidence/upstream-repl/2026-11-05T16-26-53.585Z-5a530841-3380-4b47-aef8-29f6e5d78c47/` evidence. Keep raw desktop captures, diagnostic journals and runtime configuration profiles out of Git.

### Foreground fixture retry and desktop handback — November 5, 2026

**G2 direct-native fixture: PASS, 11/11 independent checks; signed-App-to-P5 gate remains HOLD.** The earlier `sibling key window` blocker was a fixture-launch condition. Starting a freshly signed disposable `Companion Native Fixture.app` with macOS Launch Services (`open -n -a ... --args <private oracle>`) instead of spawning its executable directly established `active: true`, `foregroundOwned: true`, and target window `key: true`. The driver and fixture were each launched with independent temporary state; a separate signed `CuaDriverLocal` daemon used a private socket and `--no-overlay` without altering the installed helper or its permissions.

The existing `ComputerUse/scripts/upstream-native-acceptance.mjs --run` then **exited 0**, with no reported failure, and verified all 11 checks: persistent REPL bindings; five exact target clicks without sibling effects; pinned-background-window control; Unicode `setValue`; `select_text` including UTF-16 selection; shortcut/Unicode keyboard/arrow input; native accessibility and full-window screenshot; explicit unsupported-capability refusal; Stop after native admission with confirmed native retirement and no second click; fresh-run recovery; and reconnect without native-input replay or resurrected bindings. Independent fixture final state: target-window clicks **7**, sibling-window clicks **0**, `blocked: false`. This is **direct backend + signed driver + disposable window fixture acceptance**; it is not evidence that the signed Companion app executed the P5 backend.

The tested source backend `ComputerUse/dist/server.js` SHA-256 `9fa5ba05dc7cab0c69c6a2983d7de131b76ddf78935c8d03fcf04ba71e7082a5` matched the separately frozen P5 release `29d9faa39fb2961d47a5` byte-for-byte. Evidence is private in `ComputerUse/research/evidence/upstream-repl/2026-11-05T16-42-39.338Z-86063785-259d-4205-878d-40b828483b2d/` and `~/.local-system/scratch/2026-11-05/p5-foreground-gate/`; do not commit raw oracle/screenshot/trace data. Test-only fixture PID `20249` and isolated driver PID `20310` were both terminated and verified absent; `/Applications/Companion.app` was brought back to the foreground. The pre-existing installed Companion PID `9478` stayed alive and its active backend remained P3 release `8db0b4059bf7617b2409`.

**Remaining release gate:** construct a truly isolated, separately signed Companion test-app identity and an explicit test-only P5 profile boundary (without accessing the installed app's user state), then prove signed-app-mediated Stop/cleanup, screenshot and independent fixture effects and trace correlation. Do not promote P5 to the installed profile or call G2 fully accepted from the direct native subset alone. No further foreground interaction is required from the user for this recorded native test; the desktop was returned for normal use.
