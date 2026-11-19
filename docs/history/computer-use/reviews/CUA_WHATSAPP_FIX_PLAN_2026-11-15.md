# WhatsApp CUA: confirmed problems and concrete fix plan

Reviewed 15 November 2026. Investigation and offline probes only. Production code, installed applications, permissions, signing and live sessions were unchanged.

**Scope update after user review:** [Current concise decisions](CUA_FIX_DECISIONS_2026-11-15.md) and the [complete API audit](CUA_API_COMPATIBILITY_AUDIT_2026-11-15.md) supersede the fix designs and implementation order below. This document retains the original incident analysis. Native-fork changes are deferred; historical evaluation work is excluded. No new target-reference system is proposed. The latest direction is neutral AX/image control, not screenshot-first. The subsequent sweep verified the native JavaScript API (including `app.doubleClick`, targeted `typeText` and `verify`) and found additional wrapper information loss. Approved lifetime wording is now applied in source; no runtime behavior or deployment changed.

## Assessment

These incidents are a combination of unsafe field targeting, incomplete translation of the driver's action contract, misleading click semantics, damaged AX presentation, and ineffective recovery. They do **not** establish a general JavaScript evaluator/IPC failure. The exact reason WhatsApp ignored its first correctly targeted AX press remains unresolved.

Fix the demonstrated boundaries first. Do not promise that more aliases, a delay, a new evaluator, or automatic foreground activation will make WhatsApp work.

## What happened

| Interaction | User intent and observed result | Measurements |
|---|---|---|
| `d2779a63-69b6-492c-a6ee-6ff4f391e52b` | Share the discussed model with the named WhatsApp contact. Clicking the Search AX row returned completed, but subsequent typing put the recipient name in the preexisting conversation's composer. The agent cleared that text, reached Search with Command-F, found multiple plausible contacts and asked which one. | 13:57:45–13:58:46 IST; agent turn 50.138 s; 9 CUA cells, no tool failures; 8 native observation calls. |
| `199db9ec-9323-47c2-9afc-49f207f417bc` | Continue with the first offered contact. The first call failed because `wa` no longer existed. After rebinding, click, numeric double-click and explicit AXPress did not establish the requested conversation. Keyboard attempts changed search state; pressing AXWindow index 0 produced an unknown-effect error. The agent observed again, tried more navigation and reported that it could not send. | 13:58:57–14:00:13 IST; agent turn 74.028 s; 13 CUA cells, one JS failure and one native unknown-effect failure; 12 native observation calls. |

There is no call typing the proposed message in either run and no observed outgoing-message oracle. Return keys were used during navigation, so this is not a blanket claim about every possible external effect. The saved AX evidence supports wrong-field draft insertion and unsuccessful recipient navigation. The first clarification was justified by multiple candidates; the second turn correctly interpreted the user's “first one” response despite noisy transcription. Transcription is not established as the cause of the CUA failure.

Both agent turns have lifecycle status `completed`. That means the turn ended normally, not that the requested message was sent. The final response was candid about the failure.

## Why screenshots did not become a different control strategy

The agent did request and emit a screenshot in each turn: capture lines 581–582 and 723–724. In the first turn this followed the wrong-field insertion and its cleanup. In the second it followed repeated unsuccessful AX attempts and an unsupported window action. The subsequent actions remained numeric AX clicks and keyboard commands; no screenshot-coordinate click appears in either run. The saved text omits image pixels, so it cannot establish what the image showed or how well the agent interpreted it. That logging omission is not evidence that the original model received no image.

The installed reference explicitly says “Read AX first.” Binding automatically emits AX text, and the workflow example uses a numeric click. Those are concrete interface choices favoring AX; their contribution to this model decision is an inference. `click(21)` means activating an accessibility element, while `click([x,y])` sends a coordinate-grounded click. Looking at an image does not automatically change the subsequent action mechanism. Similarly, using pixels does not automatically change background delivery into foreground delivery.

Coordinate input is gated separately from screenshot capture. The generic policy defaults to false, but the normal Oko coordinator explicitly sets `visualGroundingEnabled` to `computerUseEnabled` (`Sources/AppCoordinator.swift:135`), and the bridge maps that to `COMPANION_CUA_COORDINATES=allow`. Historical per-turn policy was not independently logged here. There is no coordinate attempt or denial supporting a claim that policy prevented this recovery. Foreground input is a separate limitation: despite the coordinator allowing it, this provider constructs background-only action requests.

**Recommendation:** For this class of recipient-navigation interaction, use a fresh bound screenshot plus compact AX identity/value information. After an AX activation leaves the requested state unchanged, visually reassess before selecting a truly different route, rather than trying different spellings of AXPress. Verify the resulting conversation and input field before typing. Make the currently allowed observation/action/delivery capabilities explicit in runtime output. A general screenshot-only replacement, its reliability advantage and its token/latency cost remain unmeasured.

## Evidence and version boundary

- App metadata: fully paged through the existing diagnostics reader, 204 and 354 interaction records, no reader warnings. The bounded combined timeline helper reads only its first app page; its initial “unpaired” indications were resolved by paging the underlying reader. No historical app-health checkpoint was established from the current launch's health status.
- Opt-in capture: completed session `5969E801-F2DA-4A38-A271-94F73DF2332B`, text artifact, 901,820 committed bytes. Only the two requested interactions were inspected. References below are JSONL line numbers. Unrelated chat bodies and raw AX trees are not copied here.
- Native metadata: run `f0a9f29d-0661-4314-afcc-61e86c714671`, 110 and 166 matched records; no omitted records, corrupt lines or read errors; close health reports zero dropped/write/retention errors and no open spans. Both turns have `host_turn_end` followed by `cleanup_confirmed`.
- Incident runtime hash: `18050fdad850d90f47a69fca90803676a7beb921b0418b1cf9d649c82997c4ad`. It matches the installed release `6f25772d17f730517975`; its JavaScript inventory hashes match the profile. Installed provider, facade, contract and documentation equal the corresponding local generated files. The offline probe imports that installed runtime.
- Configured driver hash: `2689dc914f91aad046bfd9478b52a2ad6695bf8d952c070423282caa01cb70f2`, matching the current allowed local binary. This does not establish the already-running daemon's build identity. Current authoritative fork/pin is `15f6e4a68cf2e18359d2070d40ee6acd32e39536`. The local native build manifest records a different binary hash; no signed-build-to-running-daemon provenance is asserted.
- Per-case reports: [first interaction](../../../../evaluations/interaction-reviews/d2779a63-69b6-492c-a6ee-6ff4f391e52b/report.md), [continuation](../../../../evaluations/interaction-reviews/199db9ec-9323-47c2-9afc-49f207f417bc/report.md). Machine-readable findings accompany each.

## Distinct findings

### F1 — Text insertion is bound to a window, not the intended field

**Evidence/confidence:** High. Capture lines 573–578 show Search at index 30 in the latest observation, `click(30)`, then `typeText(...)`; the next AX state places that text in `ChatBar_ComposerTextView`, while Search remains empty. This is not evidence that index 30 was already stale when clicked: the latest pre-click state identified it as Search.

**Mechanism:** `typeText(text)` in `native/provider.ts:562` sends only PID, window ID and text. A click acknowledgment does not establish field focus. The native driver already supports `type_text` with an `element_token`; the wrapper does not expose that target. Existing docs correctly warn about current focus, so model compliance is also a contributor. Adding that warning again is insufficient.

**Fix, refined by API sweep:** Expose a deliberate field target through the existing snapshot-bound resolver, aligned with the native JS `typeText(text, target, options)` contract. Preserve the explicit meaning of focus-based typing; reject unsupported arguments rather than ignoring them. Forward the exact native target, never downgrade an invalid explicit target to current focus. Keep `setValue` as replacement and `typeText` as insertion. Native fallback limitations below remain; this is not a promise that a wrapper-only target argument makes insertion field-safe.

**Native prerequisite:** Passing an element token alone does not guarantee field-safe fallback. In `type_text.rs:1236`, `cgevent_type_verified` ignores the result of `focus_element` and then posts keys; its background call passes `settle_ms: 0`. Before synthesizing keys for an explicitly addressed element, require proof that the same element in the exact window has focus, or stop the keyboard fallback. Preserve any earlier AX attempt's uncertainty rather than labeling the whole operation not dispatched. This is a source-confirmed limitation of the proposed remedy, not the route demonstrated in these incidents, which used untargeted typing. Implement this prerequisite in the authoritative native fork.

**Acceptance:** Search and Composer fixture, with Composer initially focused; failed Search focus must never modify Composer. Explicitly cover AX insertion rejected followed by a failed focus attempt: zero synthesized keys may be posted. Cover existing draft preservation, stale target, identical labels in another window, partial insertion, cancellation and no resend. The native targeted path's behavior on WhatsApp's AXStaticText search control still requires controlled validation; this plan does not claim it will necessarily accept AX text writes.

### F2 — The adapter erases useful driver outcome information

**Context in plain terms:** `delivery_mode` describes how input reaches the macOS app. Background requests avoid bringing the app to the front; foreground requests can activate its window before input. This is independent of whether the agent locates the target through AX text or through a screenshot, and independent of whether the intended UI change actually occurred.

In these runs the wrapper asks the driver for `delivery_mode: "background"`. That request field is valid. The bug is in reading the response: the current response uses `delivery: { mode: "background" }`, but the wrapper looks for a top-level response `delivery_mode`, finds nothing, and reports the actual mode as unknown. It also throws away the driver's route/effect information. Thus fixing this decoder improves feedback and recovery; it does not itself change where the original click or keystroke landed.

The offline probe illustrates the loss without claiming to recover the missing historical responses:

| Stage | Meaning |
|---|---|
| Synthetic driver response: `route: accessibility`, `delivery.mode: background`, `effect: suspected_noop` | “I used accessibility in the background, and suspect the intended change did not happen.” |
| Wrapper output: `outcome: completed`, `actualDelivery: unknown`, `effect: not_independently_verified` | “The call returned; delivery mode and useful effect classification are unavailable.” |

**Evidence/confidence:** High; reproduced offline against the incident runtime. All 18 native action receipts across these runs expose `actualDelivery: unknown` (six in the first, twelve in the continuation). The adapter reads the legacy top-level `delivery_mode`, overwrites effect with `not_independently_verified`, and drops route, escalation and useful typed error information. The current driver contract exposes `delivery.mode`, `route`, `effect`, `error.code`, evidence and escalation. A synthetic `suspected_noop / accessibility / background` response becomes `completed / unknown / not_independently_verified`. The journal accepts the current driver's effect enum, so the invented replacement effect is also omitted from ordinary journal records.

**Fix:** Add one typed driver-result decoder in `native/provider.ts`. Preserve validated `route`, `delivery.mode`, delivered count, effect and bounded escalation/error codes through `NativeCallRecord`, runtime output, Swift projection and diagnostic journal. Keep driver-confirmed effect distinct from independent task verification. Parse `error.code`; a validated `refused` result with no delivery can be classified as not dispatched. Generic exceptions, disconnects and partially delivered operations remain unknown. The actual window-index-0 error cannot retrospectively be reclassified because its full driver response was discarded.

**Acceptance:** Golden current driver-contract fixtures for confirmed, partial, unverifiable, suspected_noop, refused and malformed responses. Verify model-facing output and journal, not just provider return values. No inference of actual route from requested background mode. No raw summary/chat values in ordinary telemetry.

**Ownership:** Wrapper first. `NativeCallRecord` and journal already have route/effect fields; use them rather than creating another diagnostic system.

### F3 — Numeric “double-click” silently repeats AX-press semantics

**Evidence/confidence:** High. Capture lines 709–714: `click(21)`, `click(21,{clickCount:2})`, then `performSecondaryAction(21,'AXPress')`. The first and third map to the same native press action. The middle forwards `count:2` with `element_token`. Driver `click.rs:348` explicitly defines count as pixel-path-only; its AX action path does not use count. The installed-wrapper probe confirms acceptance and forwarding.

**Corrected remedy after native API comparison:** The pinned native driver already has `double_click`: AX targets use `AXOpen` when advertised, otherwise a real pixel double-click at the element center. Our facade exposes neither `doubleClick` nor a mapping to that tool. Route supported double-click requests to the existing native behavior after checking current target and coordinate permissions; coordinate count 2 already maps to `click` correctly. If the route cannot satisfy wrapper policy, refuse before dispatch. Adding a convenience `doubleClick` alias is optional. No native implementation is needed merely to obtain double-click capability. Keep counts other than supported values explicit; do not silently turn them into AXPress.

**Acceptance:** Numeric count 2 reaches the dedicated `double_click` operation only under its documented target/policy preconditions; it never reaches ordinary AX `click` with an ignored count. Fresh coordinate count 2 remains count 2. Denied pixel fallback, stale targets/captures and unauthorized foreground requests refuse. Verify result compatibility and no automatic replay. A double-tap accessibility help string is not proof that physical double-click is required.

### F4 — AX action names do not round-trip, and unsupported actions reach the driver

**Evidence/confidence:** High for the boundary defects; only the unsupported-action half occurred in these interactions. AX renders actions such as `press,cancel`; `performSecondaryAction` accepts `AXPress,AXCancel`. The probe confirms displayed `press` is rejected. In the second run, index 0 is an AXWindow exposing `raise`, but `AXPress` is admitted and reaches native code before failing. The docs already say index 0 has no special focus meaning.

**Fix:** Use one closed mapping for supported action names across rendering, validation and dispatch. Accept their displayed canonical names, preserving existing AX-prefixed spellings as exact compatibility aliases. Distinguish supported actions from descriptive native-only/custom actions. Validate explicit secondary actions against the fresh element's advertised actions; do not treat missing metadata as permission to guess. Keep native policy/eligibility checks authoritative. Do not translate `raise` into press or silently add foreground capability. Custom Catalyst action strings stay descriptive until explicitly supported.

**Acceptance:** `press` and `AXPress` map to one operation; an AXWindow advertising only raise rejects press before dispatch; unknown/custom names reject clearly; stale observation and cross-window references fail. Preserve any deliberate native fallback for ordinary `click`; explicit secondary-action validation must not accidentally remove that separate behavior.

### F5 — Multiline AX values corrupt filtered rows and ancestry

**Evidence/confidence:** High. Captured filtered output contains orphan `selector:(null)]]` fragments and a contact label without its own indexed row prefix. `ax/tree.rs:743` embeds raw newlines from values/help/custom actions; `filter_tree` at line 887 then splits the rendering into physical lines and infers ancestry from indentation. A probe compiled those unchanged functions from the pinned source and proved that a match in a multiline value loses both its element index and window ancestry.

**Fix:** In the authoritative `/Users/aryaveer/Projects/cua` fork, filter structured AX nodes with their parent relationships, then render complete selected nodes. Escape line breaks/quotes/control characters in compact row presentation. Keep the full value in the structured representation. Generate filtered text and returned elements from the same selected node set. Do not repair this by regex-cleaning text in Oko after tokens have been assigned.

**Acceptance:** Multiline title/value/help/action names, embedded quotes, newlines resembling `[99]` rows, Unicode direction marks, duplicate labels and ancestor matches. Every displayed actionable row retains its own correct token; text and structured elements select the same rows; partial traversal remains explicit. Native change requires fork tests, reviewed pin and separately authorized signed acceptance.

### F6 — The model's “verification” discarded the identity it needed to verify

**Evidence/confidence:** High. Several cells use regexes beginning at `NavigationBar_HeaderViewButton` and `ChatBar_ComposerTextView`. The name/value occurs earlier on the row, so those expressions return the identifier/action suffix and discard the conversation name and composer contents. Other cells slice arbitrary prefixes/suffixes; one loses the header entirely. This is a model observation mistake, made easier by an unstructured text-centric surface. It is not proof of a native stale-index defect.

**Narrowed fix:** Use the already-existing `app.query({id, name, within, ...})` or a fresh screenshot, retaining the full identity/value needed for the requested postcondition. This is a general observation/verification usage correction. The previous opaque-reference-system proposal is removed from this task: these traces do not establish an index-reassignment cause, and this regex mistake does not justify that extra mechanism. No WhatsApp-specific verifier is proposed.

**Acceptance:** Two synthetic conversations with the same header identifier and different names must remain distinguishable in the evidence used for verification; analogous checks apply to a document title and a settings value. Ambiguous/partial evidence stays inconclusive. Screenshots and AX require the same exact window identity.

### F7 — Clarification resumes the conversation but starts a fresh JS lifetime

**Evidence/confidence:** High. Backend sequence 109 records `host_turn_end` with generation 1 after the first turn. The next turn fails with `wa is not defined` before native dispatch. Swift intentionally retires the evaluator at accepted-turn end (`ComputerUseBridge.swift:288`). The tool description already says “for this accepted turn”; the longer API reference says “same live session,” which is less explicit.

**Fix:** Preserve retirement and authority fencing. Make the bundled reference's lifetime language identical to the actual accepted-turn boundary. On a new turn, rebind and observe; retain the user's resolved contact choice as task context, not a native handle. If adding machine-readable session identity, emit it when the session is admitted; do not try to infer every ReferenceError is a reset.

**Acceptance:** Same-turn cells retain bindings; a new user turn, Stop, timeout and reset invalidate them; clarification resumes the semantic task after a fresh bind; compaction within a still-live turn does not unnecessarily reset it. This is a contract/usage fix, not justification for conversation-long native authority.

### F8 — Recovery did not distinguish a new route from another spelling of the same route

**Evidence/confidence:** High for ineffective repeated attempts; exact initial WhatsApp no-op mechanism unresolved. The agent tried three equivalent AX presses, then keyboard navigation, then an unadvertised window action. It later did take a fresh observation after the unknown-effect error, which is correct. There is no observed blind resend.

**Fix:** Tie recovery to explicit requested postconditions and the actual route/effect from F2. After a well-targeted AX action leaves the postcondition unchanged, do not treat explicit AXPress or numeric count 2 as independent recovery strategies. Inspect a fresh bound screenshot and use an already-authorized alternate route only when grounded. Stop with a concrete unresolved condition if the available routes cannot establish the target. Foreground is currently hardcoded off by this adapter; adding it is a separate scoped capability decision, not a silent fallback in this fix.

**Acceptance:** Synthetic messaging fixture with an AXPress that acknowledges but no-ops, a genuinely working alternate route, ambiguous contacts and a send counter. Verify bounded recovery, correct contact before composing, exactly one authorized send, no cross-window effect, no replay after uncertain delivery, and a truthful blocked outcome when every allowed route fails.

### F9 — Historical evaluation records cannot establish many claimed CUA outcomes

**Evidence/confidence:** High for evidence defects; low for native causes in those old runs. Local inventory contains 69 execution reports and 45 verification reports. Fourteen verifier reports mention snapshot-identity errors, often transcribed by the executor without authenticated native responses. TASK-001's frozen task hash matches its execution record; its verifier correctly remains inconclusive because contact search was never reached. Today's successful AX observations do not reproduce that historical rejection.

TASK-031's verifier independently found unchanged baseline PDFs and a weak oracle that could pass without a new copy. TASK-047's saved settings fixture and narrative do not prove its claimed Off→On→Off UI transitions. Several reports claim success while `desktop_control` is `not_acquired` and `oracle_result` is `unknown`.

**Fix:** Derive controller/dispatch/build metadata from existing tool-origin events. Save the permitted task-only baseline and postcondition evidence, and make each oracle fail on a no-op. Keep executor assertions separate from verifier verdicts. Investigate old snapshot-identity refusals only against their exact driver/runtime responses; preserve the current fail-closed identity check. Separate task outcome from runtime turn completion in scorecards.

**Acceptance:** A fabricated success narrative, unchanged baseline and missing receipts must not receive a verified UI pass. Stored task hash, target, action IDs and verifier evidence must agree. Reuse the existing diagnostics readers and run artifacts.

## History: what is already addressed, what remains

| Earlier finding | Current evidence | Disposition |
|---|---|---|
| Visible WhatsApp name differs by U+200E | Provider has exact-match-first, unique bidi-normalized display-name fallback and tests. These two runs bind by bundle ID successfully. | Already implemented; do not relist as today's cause. |
| Undocumented signatures, AX string mistaken for array, unsupported `max_elements` | Installed reference now contains full signatures, return shapes, max_elements and query. New runs use supported forms. | Old gap substantially addressed. Keep contract tests; fix the narrower mismatches above. |
| Captured `inputText` treated as nontext | Current captures preserve text tool results; images remain intentionally omitted. | Implemented; stale unchecked note in `notes.md` should be reconciled with code/test references. |
| Duplicate automatic + explicit observations | Both new runs use `emit:false` for explicit output. No byte-identical text items duplicated inside a cell. Binding plus another full read still repeats work. | Do not claim the previous exact-duplication bug recurred. |
| P3 installed versus P5 tested runtime | Today's runtime is a different, verified hash. | Old mismatch is historical, not a current diagnosis. Current qualification still needs its own acceptance evidence. |
| Action may happen before final verification/provider failure | Nov 7 review observed an outgoing bubble before verifier exception/429. | Preserve partial action evidence; never infer “safe to resend” from failed turn status. Not observed as a send in today's cases. |
| Snapshot identity unverified in task runs | Repeated historical executor reports, insufficient raw provenance; today's reads succeed. | Capture/reproduce with exact versions; no weakening of identity checks. |

The inspected project chat “Plan agent observability and evals” (`01a1acf3-6801-7fc1-a901-a81d5569794b`) also identified the legacy `delivery_mode` adapter mismatch. F2 independently confirms it against the installed runtime; it is still open. Historical worker/parser fixes and transport hardening do not explain today's focused failures without matching evidence.

Historical sources: [November 7 run review](CUA_RECENT_RUN_2026-11-07.md), [wrapper audit](../WRAPPER_RELIABILITY_AUDIT_2026-11-07.md), [WhatsApp TASK-001 verification](../../../../evaluations/agent-lab/runs/RUN-20261107T192935-B-1469b461/verification.md), [Finder TASK-031 verification](../../../../evaluations/agent-lab/runs/RUN-20261108T093130-B-561a243d/verification.md), [settings TASK-047 verification](../../../../evaluations/agent-lab/runs/RUN-20261108T122112-B-7556d9c3/verification.md), and [metadata-only run inventory](../../../../evaluations/cua-reliability-2026-11-15/historical-run-inventory.csv). Old findings are treated as leads until their version and evidence are checked.

## Implementation order and verification

1. **Receipt fidelity and explicit action contracts — F2, F3, F4.** Owner: Oko ComputerUse adapter/facade plus diagnostic projection. Small, separately reviewable changes. Golden current-contract responses and no-dispatch tests first. No native source or permission change required for these corrections.
2. **AX filtering integrity — F5.** Owner: authoritative CUA fork, then reviewed pin in Oko. Pure Rust regression before the change. Keep native packaging/signing work separate from wrapper edits.
3. **Field targeting and useful observations — F1, F6.** Owners: existing facade/provider and authoritative native fork. Add one observation-bound target representation and targeted insertion, with old forms retained. Use the existing native token input and close its unchecked-focus keyboard fallback before promising field-safe insertion. No WhatsApp-specific recipient resolver or global app-name fuzzy matching.
4. **Turn continuation and route-aware recovery — F7, F8.** Owner: bundled runtime reference/skill and the existing host boundary. Instructions state real capabilities and lifecycle; route, target and effect are runtime data. Use a general Search/Composer/recipient fixture, not hardcoded contact names or WhatsApp shortcuts.
5. **Evidence gate and release qualification — F9.** Owner: evaluation harness and existing diagnostic readers. Run focused Node/Rust tests; cross-component changes require `scripts/test-integration.sh automated`. Then separately authorize signed surrogate testing and narrowly scoped WhatsApp acceptance on the exact candidate. Preserve active sessions and rollback; verify native binary/daemon identity.

No fix is marked implemented by this investigation. Stage 1 is ready to implement with high confidence. Stage 2 fixes an independently reproduced representation defect. Stage 3 is a justified API addition whose WhatsApp effectiveness must be tested. Stage 4 depends on truthful outcomes from Stage 1. A signed surrogate proves ordering/targeting/recovery; it does not by itself prove WhatsApp compatibility.

Focused cleanup: consolidate supported action aliases and driver-result decoding inside the existing native adapter. Preserve snapshot/action metadata in its existing binding object. This removes the current duplicated and inconsistent representations without introducing another runtime or app-specific automation layer.

## Implementation entry points

| Findings | Current source owners |
|---|---|
| F1 | [Facade](../../../../ComputerUse/src/runtime/facade.ts), [provider](../../../../ComputerUse/src/native/provider.ts) (`type_text` at 562), authoritative fork `platform-macos/src/tools/type_text.rs` (unchecked focus at 1236). |
| F2 | [Provider](../../../../ComputerUse/src/native/provider.ts) (error decoding at 103, receipt at 668), [NativeCallRecord](../../../../ComputerUse/src/native/contract.ts) (141), [journal enums](../../../../ComputerUse/src/diagnostics/journal.ts) (120), [Swift result projection](../../../../Sources/ComputerControl/ComputerUseBridge.swift) (355). |
| F3–F4 | [Provider action mapping](../../../../ComputerUse/src/native/provider.ts) (530 and 617), [facade](../../../../ComputerUse/src/runtime/facade.ts) (54 and 62), native `tools/click.rs`. |
| F5 | Authoritative fork `platform-macos/src/ax/tree.rs` (743, 887) and `tools/get_window_state.rs`; Oko's [source pin](../../../../ComputerUse/sources.lock.json) only after fork validation. |
| F6 | [Provider target resolver and query](../../../../ComputerUse/src/native/provider.ts) (287 and 325); existing binding metadata, not a separate target registry. |
| F7–F8 | [Bundled reference](../../../../ComputerUse/src/native/documentation.ts), [bundled skill](../../../../ComputerUse/skills/computer-use/SKILL.md), [host retirement](../../../../Sources/ComputerControl/ComputerUseBridge.swift) (288). Reconcile the old transport-lifetime description in [UPSTREAM_NATIVE_REPL.md](../../../../ComputerUse/docs/UPSTREAM_NATIVE_REPL.md) with current idle-transport reuse. |
| F9 | Existing [agent-lab reports](../../../../evaluations/agent-lab/reports), [app diagnostics reader](../../../../scripts/diagnostics.py), [native diagnostics reader](../../../../ComputerUse/scripts/diagnostics.py); machine-derived receipts and no-op-sensitive oracles. |

Native paths in this table are under `/Users/aryaveer/Projects/cua/libs/cua-driver/rust/crates/`. [ComputerUse ownership rules](../../../../ComputerUse/AGENTS.md) govern pinning, signing and session preservation.

## Semantic normalization decisions

| Phrase or operation | Exact meaning and boundary |
|---|---|
| “Press this control” / displayed `press` / legacy `AXPress` | One supported AX action on one fresh, exact-window target. Closed aliases only; no fuzzy action guessing. |
| “Double-click” | Two pixel clicks on a fresh authorized capture, or explicit unsupported for an AX token. Two AXPress calls are not equivalent. |
| “Type into Search” | Insert into an explicitly identified field. A window name or a completed click does not supply the field identity. |
| “Set this field” | Replace the field's AX value and verify its app-level reaction. Do not normalize to insertion or Enter. |
| “First one” after a choice | Resolve the user's prior explicit option in conversation context, then reacquire native identity. Never choose the first arbitrary current query match. |
| “Open this chat” / “Send” | Goal-level operations requiring observed recipient state and a postcondition. No blind alias to click or Return; no retry when the effect is unknown. |

Each proposal has a concrete failure reason and a distinct owner. App identities, actual focus, capabilities and session generation belong in runtime observations. Generic instructions should not accumulate a WhatsApp-specific macro or mandatory keyboard sequence.

## Measurements and limits

The turns used 22 CUA cells and 20 native observation calls. App-recorded CUA cell durations total 16.689 s; agent-turn durations total 124.166 s. Remaining elapsed time is not proven to be pure model inference. Captured tool text totals 147,103 UTF-8 bytes, including documentation/receipts. Two screenshot outputs are indicated but their pixels were excluded from the diagnostic capture. They were not re-captured or inspected live.

Reported cumulative sampling input is 4,877,953 tokens, of which 4,820,992 are cached; output is 2,621 tokens. Largest individual request inputs are 190,703 and 217,098. These cumulative totals are not one context size or a billing estimate. Neither run records compaction, provider retry or a terminal provider error. No measured performance saving is claimed. Compare selective AX, bound screenshot and hybrid only on the same fixture/model/oracle with metering.

Offline artifacts: [installed-wrapper probe](../../../../evaluations/cua-reliability-2026-11-15/contract-probe.mjs), [result](../../../../evaluations/cua-reliability-2026-11-15/contract-probe-result.json), [unchanged Rust filter probe](../../../../evaluations/cua-reliability-2026-11-15/filter-probe.rs), [result](../../../../evaluations/cua-reliability-2026-11-15/filter-probe-result.txt), [metrics](../../../../evaluations/cua-reliability-2026-11-15/metrics.json). The probes characterize present defects; passing their assertions is not a fix verification. No real-hardware, signed deployment, private chat replay or message send was performed.

Existing focused contract tests: `node --test --test-reporter=spec tests/upstream-provider.test.mjs tests/p5-repl-contract.test.mjs` from `ComputerUse/`: **45 passed, zero failed/skipped** ([log](../../../../evaluations/cua-reliability-2026-11-15/existing-contract-tests.txt)). Their green baseline does not cover or resolve the demonstrated defects. Full integration was not run for this documentation-only investigation.
