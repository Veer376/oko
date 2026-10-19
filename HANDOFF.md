# Computer-use reconstruction: status and delegation handoff

Ownership decision updated 19 October 2026: **ChatGPT owns D01–D08 and C01 end to end; Codex owns C02–C06.** The native defect finder owns correction and verification. Shared-file/live-resource coordination does not transfer that responsibility.

Evidence snapshot: 19 October 2026, after the native click latency correction. This is project state and a task backlog, not a claim of complete Codex equivalence. Read the current code/build fingerprints before starting work; later chats may change this snapshot.

## 1. What we are building, and where

**Objective:** a portable computer-use MCP with observable behavior, reliability and performance measured against Codex Computer Use, followed by Mac Voice Companion integration.

| Location | Role |
| --- | --- |
| `/Users/aryaveer/Projects/companion-computer-use` | Current reconstruction, MCP runtime, pinned native sources, fixtures, comparison tools and research. Start delegated computer-use work here. |
| `/Users/aryaveer/Projects/mac-voice-companion` | The voice application and its existing computer-control/context implementation. The new MCP has not replaced that backend. Preserve its unrelated dirty changes. |
| `~/Applications/Companion Computer Use.app` | Our signed standalone native helper. This app currently owns the user-granted AX/capture permission identity for this reconstruction. |
| `~/Library/Application Support/CompanionComputerUse` | Shared helper socket/state and bounded diagnostic journals. Per-client SDK state is isolated underneath it. |
| Reconstruction `research/reference/` and `research/evidence/` | Local frozen reference bytes, raw REA results, original tool receipts, fixture oracles and immutable trial artifacts. These are ignored by Git and are not automatically available in another chat or checkout. |

Current architecture:

```text
Trusted local MCP client
  → stdio server → persistent, supervised JS worker → native CUA facade
  → validated parent RPC → per-connection OpenSky provider/cache/session
  → local helper socket → signed Companion Computer Use.app
  → Accessibility / native input / window capture → target application
```

This is an independent implementation using pinned MIT OpenSky/CUA sources plus local corrections. It does not contain a complete recovery of OpenAI's native executor, Sky implementation, private credentials or authorization. The OpenAI sample application is a supporting reference, not the production native runtime. Orbit is an earlier separate implementation, not a dependency of this new runtime.

## 2. How we got here

1. We separated the personal computer-use skill/Orbit work from Codex's built-in MCP/REPL/adapter/native stack. A skill describes usage; the runtime and executor actually perform the operations.
2. REA and shipped-artifact analysis established reference components and selected implementation paths. Native JavaScript facade, Sky/browser services, helper, auxiliary executables and host boundaries were investigated. Missing evidence stayed explicit.
3. Work moved into the separate `companion-computer-use` repository. We built the persistent JS MCP and signed native helper rather than replacing the main Companion backend immediately.
4. Signed disposable fixtures exposed native route, geometry, focus, Stop and stale-target problems. Target-side counters were added to distinguish returned requests from actual effects.
5. The reference-first plan introduced frozen builds, a capability matrix, explicit experiments, paired traces and acceptance gates. Existing candidate-only passes were retained as historical evidence.
6. Eleven typed native identity attributes were preserved separately from display labels. Narrow button recovery was corrected for combined movement/reordering without permitting hidden duplicate identifiers or replaying uncertain input.
7. Bounded persistent diagnostics, correlated incident grouping, capture-health reporting and late-receipt retention were implemented.
8. Native click profiling found redundant native/Electron classification. Lazy classification reduced AX preparation from about 250 ms to 106 ms. The separate 300 ms synchronous observation-reporting policy remains unchanged and unresolved against the reference.

Source/context reconciliation: the referenced context chat `01a13455-3189-7be2-9f1e-bc17f75aa4b7` was read. Its history describes richer context-bundle work. In the current main checkout, `docs/WINDOW_CONTEXT.md` is absent and `docs/ARCHITECTURE.md` still describes stage-1 screenshot context with AX/URL context proposed. Locate the relevant worktree/revision before claiming that richer work is present here. Existing main-app native control is documented in `docs/COMPUTER_CONTROL.md`; it is a different backend, not the new standalone MCP.

## 3. What is implemented

| Component | Current behavior and limit |
| --- | --- |
| MCP surface | `js`, `js_reset`, `js_add_node_module_dir`, `turn_ended`. Explicit helper configuration; no automatic production client registration. |
| Persistent execution | Redeclarable bindings, top-level await, explicit text/images, async task draining, monotonic `performance.now()`, supervised worker, deadlines/reset and registered ESM roots. Capability reduction is not an OS sandbox for hostile JS. |
| Native public facade | `getState`, `listApps`, `getApp`, documentation; bound AX/screenshot observations, click, drag, scroll, paste, key/text input, selection, value write and secondary AX actions. |
| Native executor | Pinned Rust/macOS helper with reviewed patches; AX and native event routes, exact target checks, bounded capability manifest, signing/source provenance and explicit installation. |
| Client state | Separate SDK target/token/screenshot state per connection; native session retirement fences replacement input until cleanup is confirmed. |
| Targeting and observations | PID/window binding, stale-process/window refusals, AX/image observations and selected geometry corrections. Stage Manager, minimized/off-Space and multi-display behavior are not generally accepted. |
| Recovery | Eleven typed matching fields; only eligible indexed buttons after the exact invalid-role refusal proving pre-input failure. Complete same-window collection and identifier uniqueness include hidden presentation rows. One fresh displayed token; uncertain replies are not replayed. Full reference monitor/transform behavior remains unknown. |
| Input | Scoped Unicode selection/typing, keys, text paste with supported clipboard restoration, AX value/secondary actions, pointer click/drag/scroll. Broader apps, layouts, rich clipboard and option coverage remain open. |
| Explicit unsupported options | Click chord/hold and held-key options reject before native input. Fractional indexed scroll rejects; fractional coordinate pages have scoped fixture evidence. Parsing an option is not implementation. |
| Foreground policy | Parent `COMPANION_CUA_FOREGROUND=deny`; tested refusal and preservation cases. This is not proof that every app/route can never self-activate. |
| Standalone lifecycle | Worker reset/deadline/disconnect handling, exact native session Stop/retirement, pending cleanup fencing, selected input-release and multi-client checks. Host-authenticated turn authority is still missing. |
| Diagnostics | Private bounded per-connection metadata journal, incident grouping, build fingerprints, recovery decisions, native receipts, cancellation/cleanup and late events. No evaluated code/raw arguments/AX text/clipboard/images in the ordinary journal. Not an exactly-once input journal or an agent-intent evaluator. |
| Comparison tooling | Immutable receipts/oracles, artifact hashing, normalized initial state, correctness checks, median/p95, exclusions, descriptive confidence intervals and paired discordance. Producers still need human review for valid experimental scope. |
| REA/reference map | Whole-stack inventory and selected native witness/invalidation recovery. Many behaviors remain unresolved; matching file names/signatures do not establish parity. |

Primary implementation owners: `src/server.ts`, `src/runtime.ts`, `src/worker.ts`, `src/facade.ts`, `src/provider.ts`, `src/dispatch-driver.ts`, `src/diagnostics.ts`; SDK adaptation in `vendor/opensky`; native adaptation in `vendor/cua`; exact upstream pins in `sources.lock.json`, reviewed diffs in `patches/`.

## 4. Browser wrapper and other deferred v1 work

**The working public browser wrapper is NOT implemented.**

- `src/facade.ts` returns `browsers: []`; it does not expose `getBrowser`, `getTab`, `createBrowserTab`, browser discovery or the tab DOM/locator APIs.
- `src/contract.ts` permits native methods only. `src/provider.ts` selects `preferTypedBrowser: false` and excludes SDK browser/navigation/raw-driver capabilities.
- Vendored browser/CDP facilities and recovered reference declarations exist. They are implementation material, not a connected or accepted public backend.
- Chrome can be treated as a native application through AX. That does not provide DOM snapshots, frame-aware locators, stable tab identity or background-tab semantics.
- The reference browser inventory has 148 declared members across 22 interfaces, including properties/helpers. These are not 148 implemented actions. Conditional exports, audio and preview need separate availability decisions.
- User-reported extension: `hehggadaopoacecdllhhajmbjkdcmajg`, version `1.26.1005.11759`. Working side chat did not establish computer-control connectivity.
- The matching public CRX and bundled native host were investigated. Standard Chrome registration for `com.openai.codexextension` was absent when checked. Installed profile reads returned EPERM, and the actual enabled/connected control backend remained unresolved. These are historical observations; recheck before diagnosing today's state. No registration or security settings were changed.

Still deferred: browser adapter and DOM/tab contract; portable authenticated host/session authority; helper supervision/recovery owned by the host; live preview/streaming; lock/intervention behavior; conditional audio; signed Companion integration; representative cross-app/browser workflows. A screenshot returned to the agent is implemented observation, not a live-preview or background-control guarantee.

Permissions do not transfer merely because code is copied into Companion. Decide whether Companion retains this helper or executes inside its own signed process, then validate the actual responsible process/TCC/signing behavior. Other agents may use our MCP when given a compatible local connection and explicit authority; OpenAI's private host session is not inherited.

## 5. Evidence at this snapshot

Current signed native binary SHA-256:
`f497a4f9cebd837cf2d0e3b3db006a629d1c1c8856ecb3fbb09ad516a12769e4`

Current native patch SHA-256:
`7957d19559c4fbd6320b1e08b8378d669da0af1536d5db754c0d9fad1c9366ce`

| Evidence | What it proves |
| --- | --- |
| 721 Rust tests passed; six ignored | Current native isolated tests. Not universal OS/app behavior. |
| 88 JS tests; 25 Python tests passed | Evaluator/provider/diagnostic/reporting checks. Not signed native or reference parity. |
| 39 signed native checks passed with profiling disabled | One host/disposable fixture: input, foreground policy, window/process lifecycle, multi-client, gesture and eleven Stop/recovery operation variants. |
| Earlier eight paired stale-target discovery cases | Same observed effects on that frozen candidate/reference cohort, one pair per case. Historical after the latest native build; not a repeated-trial gate. |
| Current before/after click profiling | Nine valid samples per workload per build; 36 intended original-button effects, no sentinel or additional one-second late effect. Sequential candidate cohorts, not a new reference comparison. |
| Current latency median / p95 | Normal: 602.8/620.3 → 483.4/508.6 ms. Reorder/move recovery: 739.5/768.3 → 673.1/703.6 ms. |
| Reference map | 216 rows, 33 experiment families, 168 variants; zero rows promoted to `matched`. All stage gates remain unpassed. |

The baseline profile planned ten samples per workload, completed nine per workload, then refused a setup before input. Earlier startup/telemetry failures are retained. Historical observation comparison also has an excluded trial and unresolved latency gaps. Report exclusions rather than replacing them silently.

Helper and disposable test apps were stopped after acceptance. The signed helper remains installed. Runtime build artifacts are local. The reconstruction Git repository currently has no initial commit; content-hashed evidence revisions are not Git commits. Establish a reviewed baseline/snapshot before simultaneous development. Reference/evidence directories must be shared separately if another chat lacks local access.

Evidence entry points:

- `research/native-click-latency-validation.json` and `research/native-click-latency.md`: latest build/checks and remaining cost.
- `research/native-refetch-recovery-validation.json`: historical eight paired recovery cases.
- `research/native-observation-comparison.json`: historical AX/image paired observations and exclusions.
- `research/compatibility-matrix.json`, `research/reference-experiments.json`, `research/reference-map-revision.json`: coverage and gates.
- `research/native-reference-witness-map.json`, `research/native-reference-invalidation.json`: recovered native matching/monitor evidence.
- `research/browser-reference-map.json`, `research/browser-extension-distribution.json`, `research/browser-connection-status.json`: browser evidence and access gaps.
- `research/host-reference-map.json`: static host boundaries and untraced native addons.

## 6. Problems and missing evidence, ordered

1. **Remaining latency:** the candidate waits roughly 300 ms for synchronous window-change reporting, with a one-second total observation/protection deadline. Recover the reference's return/protection contract before changing that policy. Classification waste was fixed; reference latency remains unmet. Measure recovery's extra refusal/refresh cost separately.
2. **Refusal/recovery semantics:** candidate and reference error contracts differ. Exact notification-triggered invalidation, transformed attributes, missing-versus-empty handling and operation-specific `ignoreValueChange` flags are not fully recovered. Current matching is deliberately narrower.
3. **Incomplete paired acceptance:** candidate-only regressions and single discovery pairs are not the ten/thirty paired gates. Most experiment families have specifications but no current paired execution.
4. **Observation/geometry preconditions:** ambiguous windows, Stage Manager thumbnails, AX/image consistency, stale capture/index behavior, minimized/off-Space targets, Retina/resizing/multiple displays and permission-loss behavior need controlled coverage. A setup refusal is not automatically an executor defect.
5. **Lifecycle/fault boundaries:** genuine host Stop, queued versus admitted work, helper crashes/reconnect, lost replies, uncertain outcomes, held-input release and concurrent client/foreground contention need broader evidence. Native session Stop has scoped passes; authenticated host ownership does not.
6. **Clipboard/input limits:** rich formats, multiple representations/items, a newer clipboard writer, write/restore failures, post-write cancellation, keyboard layouts and unsupported hold/chord behavior remain gaps. Do not call rich paste complete from text-paste acceptance.
7. **Browser implementation:** connection/authentication, provider selection, stable tab/frame/document identity, DOM observations, locators, navigation, background tabs, screenshots, dialogs, disconnect/Stop and permissions need implementation plus browser labs.
8. **Host/Companion integration:** supervision, authority, signing/TCC ownership, preview, lock/intervention and combined voice/native/browser workflows remain separate work.
9. **Operational delivery:** production MCP registration, packaging/bootstrap and trusted-client policy are not finished. No private OpenAI authorization should be replicated or reused.

## 7. Recommended division of work

ChatGPT owns D01–D08 and C01: native investigation, correction, optimization and verification. Native defects may require changes in the native helper, SDK, existing MCP/provider/runtime, diagnostics or harnesses; ownership follows the behavior, not a directory prefix. There is no routine requirement to hand a native fix back to Codex. Codex owns C02–C06: new browser/host implementations, Companion integration, new services and final architectural/compatibility coordination.

A native correction stays with ChatGPT through reproduction, implementation, required build/signing work, regression evidence and review response. A change that introduces a new cross-layer contract, new host authority, new unsupported capability or signing/security policy needs an agreed interface/scope with C06 before implementation. That is a boundary decision, not reassignment of every native defect. Independent review before integration complements the owner's verification.

| Task | Delegate to another chat | Deliverable / completion boundary | Depends on |
| --- | --- | --- | --- |
| D01 — evidence reconciliation | Read current code, retained reports and this file; distinguish current, historical and missing evidence. Reconcile main-app context worktree discrepancy. | Build/version-qualified status and failure inventory with source/receipt links. No new pass from an old build. | Local file access; no UI needed. |
| D02 — test coverage/harness preparation | Turn native experiment specifications into runnable deterministic scenarios. Identify producer/oracle gaps; test reporting and exclusion logic. Harness/reporting-only changes in separately owned files. | Executable scenarios for normal/stale/timeout/cancel/recovery; verified independent oracle and exact setup/operation/initial-state matching. | D01; ChatGPT reviews native scenario validity; C06 coordinates changes to shared acceptance contracts. |
| D03 — latency/observation research | Inspect phase traces and recover the reference post-action return/report/protection behavior with bounded REA/source questions. Propose changes and quantify costs. | Causal timeline, exact evidence and expected invariant; implement and verify existing-native corrections under C01. Changes to shared protection/reporting contracts require coordination. No timeout reduction based solely on desired speed. | D01; REA/reference artifact access for private native questions. |
| D04 — paired native execution | Run reviewed frozen native scenarios sequentially through reference and candidate, retain failures, analyze correctness/median/p95. Start observation and stale-target families, then routes/lifecycle. | Ten exploratory pairs per eligible deterministic scenario, corrections frozen, then thirty final pairs; counts, exclusions, uncertainty and regressions. | D02; frozen candidate; native UI slot; reference CUA tool or supported reference client. |
| D05 — fault/diagnostic reproduction | Reproduce lost/malformed replies, cancellation, EOF/signals/crashes, multi-client contention, clipboard races and journal retention/capture loss in disposable labs. | Minimal reproduction, boundary where invariant fails, preserved trace and proposed correction. ChatGPT owns the corresponding existing-native runtime/helper/SDK fix and verification under C01; new host/browser architecture stays with Codex. | D02; some tests offline, others require exclusive live slot. |
| D06 — browser reconnaissance/lab | Recheck permitted extension/native-host evidence; map message/authority/tab boundaries; design disposable DOM/frame/navigation lab and acceptance cases. | Connection diagnosis, protocol/identity requirements, source digests and runnable browser fixtures. Do not equate side chat with control connection. | D01; permitted artifacts/browser tooling. Browser backend implementation follows reviewed contract. |
| D07 — representative acceptance | Native disposable documents, Chromium apps, secure/unavailable fields, layouts and geometry/display cases; host lock/intervention cases only when explicitly scheduled. | Target-side effect, unrelated-app/foreground/pointer/clipboard observations, capture health, cancellation/recovery results and environment limits. | Relevant implementation ready; app-specific authorization/setup. |
| D08 — independent report review | Recompute hashes/verdicts; check timing scopes, zero-success cases, duplicates/exclusions, journal privacy/retention and declared capability availability. | Specific reporting defects or evidence gaps with minimal reproductions. No promotion from file counts or signatures. | Can start offline; reviews D02/D04/D05 outputs. |

**C01 — ChatGPT:** investigate, fix, optimize and verify existing native behavior across SDK/helper/runtime/provider boundaries; own reproduction, source patches, native builds, signing under the agreed live-resource slot, regression reruns and review response.

Codex retains these implementation/coordination tasks:

| Core task | Work retained here |
| --- | --- |
| C02 — browser backend and public wrapper | Implement provider/transport/session authority, tab/frame/document lifetime, browser facade and observations/actions. Existing vendor code may be reused after contract validation. Use D06 research/lab and delegated acceptance. |
| C03 — portable host authority | Trusted host session/turn admission, actual Stop, retirement, supervision/crash recovery and permission/signing ownership. Agent-supplied labels are not authenticated authority. |
| C04 — Companion integration | Resolve actual main checkout/worktree state; add reviewed backend boundary, signed native acceptance, Stop/voice/queue recovery and then combined workflows. No blanket main-app rewrite. |
| C05 — conditional services | Make explicit v1 decisions for preview/streaming, audio, IAB/CDP modes and auxiliary browser exports. Mark unsupported features unavailable rather than substituting weaker behavior. |
| C06 — compatibility coordination | Own the matrix, architectural decisions, accepted deviations, shared build identity, live-test scheduling and stage promotion. |

Suggested first work after the reviewed baseline: **D01 + D02 + D08**, then native diagnosis/corrections through **D03/D05 + C01**. Browser research/lab preparation under D06 can proceed offline. Codex develops C02–C05 in its separate checkout. Only one owner may use the shared live-testing/install slot at a time; C06 schedules it and owns final matrix/gate publication.

## 8. Rules for reliable handoff between chats

- One chat controls the live desktop at a time. Native/browser fixtures, foreground state, clipboard and shared helper are common resources even with separate source checkouts. Local fixture coordinator locks do not schedule every external agent.
- Freeze the candidate before a cohort. Do not rebuild/install/restart shared tested components halfway through it. Changes to shared targeting/delivery/lifecycle require the relevant full stage rerun; old passes remain historical.
- Use new evidence directories. Retain failed/invalid trials and exact original reference receipts; never transcribe an inferred reference result or silently replay uncertain input.
- Classify findings as implementation defect, compatibility difference, environment/precondition failure, invalid experiment or unresolved. A refusal or missing log alone does not identify the cause.
- Record accepted request, delivery, observed application effect and settlement separately. Stop needs client request, native acknowledgement, last input, cleanup and recovery boundaries.
- Match exact scenario code and normalized initial conditions. Test ten exploratory and thirty final pairs per declared deterministic scenario; report success counts/uncertainty, reference failures and median/p95. Investigate regressions above max(20%, 100 ms); unresolved trade-offs stay unaccepted until documented and reviewed.
- Do not bypass reference authorization, inaccessible browser-profile boundaries, TCC or signing. No global security/credential changes or user-app restarts. Disposable app launches/faults need the selected task's explicit scope; this document is not blanket production authority.
- ChatGPT returns native fixes with commits, reproducers, test receipts and build fingerprints; it also owns responding to review. Codex handles final integration/architecture and matrix/gate publication under C06. A shared file needs an agreed editing owner before either chat changes it; directory ownership alone is insufficient. Reports and raw evidence remain local/untracked unless separately reviewed for inclusion.
- A chat without local execution/reference tools can analyze shared artifacts and prepare scenarios, but cannot establish live acceptance. Give it a compatible local connector and the actual files if live execution is desired. This MCP is not automatically available in every ChatGPT chat. Tool access and usage accounting must be checked independently; this handoff does not guarantee a free execution tier.

## 9. Starting commands and evidence return format

Offline checks from the reconstruction root; these write build/test outputs, so coordinate against frozen live runs:

```sh
cd /Users/aryaveer/Projects/companion-computer-use
python3 scripts/prepare-sources.py
npm test
python3 -m unittest discover -s tests -p 'test_*.py'
RUSTUP_HOME="$PWD/tools/rustup" CARGO_HOME="$PWD/tools/cargo" \
RUSTUP_TOOLCHAIN=1.99.1 CARGO_TARGET_DIR="$PWD/build/native" \
MACOSX_DEPLOYMENT_TARGET=14.0 tools/cargo/bin/cargo test --locked \
  --manifest-path vendor/cua/libs/cua-driver/rust/Cargo.toml \
  -p platform-macos --lib
```

Relevant tools, to inspect before using:

| Purpose | Existing producer/reader |
| --- | --- |
| Ordinary diagnostic summary/inspection | `scripts/diagnostics.py --directory <home>/diagnostics summary` / `inspect --run UUID` |
| Paired correctness/latency recorder | `scripts/comparison.py record ...` / `summarize --corpus ...` |
| AX/image paired observation | `scripts/native-observation-comparison.mjs`; original reference receipt export in `scripts/observation_artifacts.py` |
| Stale-target discovery | `scripts/refetch-pilot.mjs`; paired summary in `scripts/summarize-refetch-pilot.py` |
| Click phase profiling | `scripts/profile-native-click.mjs`; before/after analysis in `scripts/summarize-click-profile.py` |
| Candidate native acceptance | `scripts/native-input-acceptance.mjs`, `native-gesture-acceptance.mjs`, `native-foreground-acceptance.mjs`, `native-target-lifecycle.mjs`, `native-multi-client-acceptance.mjs` |
| Native Stop variants | `scripts/native-stop-acceptance.mjs --run --operation OP`; OP: `set_value`, `click`, `type_text`, `paste`, `select_text`, `press_key`, `hotkey`, `secondary`, `drag`, `scroll`, `scroll_indexed` |
| Host-specific fixture configuration | `scripts/prepare-fixture-config.py`; generates build-local config only |
| MCP configuration proposal | `scripts/render-mcp-config.py`; prints configuration, does not register clients or start the helper |

Live scripts are opt-in and assume reviewed config, existing signed helper, valid fixture-only authority, grants and the expected disposable fixture/oracle directory. Some producers use different oracle directories. Do not run the retired `scripts/observation-cohort.mjs`, reuse a stale PID, blindly call all scripts, or treat the 39 candidate checks as 39 paired reference cases.

Every delegated finding should include:

```text
Task ID and scope:
Source/build/signature fingerprints:
Scenario and exact initial state:
Expected invariant:
Observed effects and capture health:
Raw receipt/oracle/log paths and hashes:
Valid/excluded/failed trial counts and classification:
Causal conclusion or competing explanations:
Proposed correction or next discriminating experiment:
Changed files; tests actually run; skips and limitations:
```

Copyable starting message, **only after the reviewed Git baseline and work locations are agreed**:

> Read `/Users/aryaveer/Projects/companion-computer-use/HANDOFF.md`. You own D01–D08 and C01, including investigation, correction, optimization and verification of existing native defects across the helper, SDK, runtime/provider, diagnostics and test harnesses. Start with current-build evidence reconciliation and reproduce the selected native issue; retain ownership through implementation and review response. Codex owns C02–C06: new browser/host implementations, Companion integration, new services and final architecture/compatibility coordination. Use your separate checkout/vendor trees/build outputs from the reviewed baseline. Agree shared-file ownership before editing overlapping code or patch files. Acquire the single shared install/live-testing slot before changing the signed installed helper or driving native/browser UI; freeze each tested build and retain failed trials. Coordinate new public contracts, authority or security/signing changes with C06. Return commit IDs, exact source/build/signature fingerprints, reproduction/effect evidence, tests/skips and remaining gaps. No evidence or authorization may be inferred from an unavailable tool, old build or inaccessible file.

## 10. Reviewed baseline and concurrent workflow

This workflow is agreed project policy to establish before concurrent mutations. Branches, independent checkouts and a global live-resource lock have **not** been created by this document. Existing producer-specific fixture locks do not implement this whole workflow.

1. **Review the initial commit first.** Use the explicit candidate inventory in `INITIAL_COMMIT_REVIEW.md`; inspect staged names, actual content and vendor patches. Keep proprietary/extracted reference artifacts, credentials, generated reports/evidence, host-specific config, caches and build outputs out. Some self-authored research specifications/docs may be selected individually after provenance/content review. Do not blanket-add `research/`.
2. **Commit a coherent reproducible source tree.** Include exact upstream submodule pins and reviewed local patches, dependency/source locks, source/tests/build scripts and reviewed documentation. Check current vendor diffs against recorded patches. Verify the selected tree can bootstrap from the pins without relying on ignored private artifacts. Known research/native-acceptance tooling that expects local evidence/config must document that prerequisite or be corrected by its owner; successful current-machine runs do not prove clean-checkout reproducibility. Stage exactly reviewed paths; inspect the complete cached diff and secrets/provenance before the local initial commit. Record its SHA and reviewed baseline identity. No push is implied.
3. **Separate source and build state.** Create two independent checkouts from that baseline (for example `codex/native-corrections` for ChatGPT and `codex/browser-host` for Codex). Verify vendor/submodule physical working directories are independent; a shared symlinked vendor tree is not isolation. Use separate `node_modules`, `dist`, `CARGO_TARGET_DIR`, build/manifests, trial output directories and client configuration. Do not edit the same checkout concurrently.
4. **Allocate overlapping files explicitly.** Native/browser code may both touch `vendor/opensky/src/opensky.ts`, `src/facade.ts`, `src/contract.ts`, `src/provider.ts`, dispatch/runtime code, tests, source locks and `patches/*`. Agree who is editing an overlap and which interface/commit the other side consumes. Keep unrelated native/browser changes in separate commits; regenerate patches only from the owning checkout's complete reviewed diff. Codex publishes the shared matrix/gate decisions; ChatGPT supplies evidence/change proposals for them.
5. **Serialize live resources.** One shared install/live slot covers the installed helper path/identity, build replacement/relaunch, capability configuration, fixtures/mailboxes, desktop foreground/pointer/clipboard and live browser activity. Record owner/chat, task, commit + dirty/patch hashes, binary hash, helper PID, config/socket, fixture paths and release status in a shared local coordination record outside the tracked source tree. Verify the owner is finished before takeover; an expired timestamp alone does not authorize takeover. Separate sockets or browser profiles do not isolate the same desktop, permissions or installed helper. Offline work can proceed in parallel.
6. **Install reviewed, identified builds.** The native owner builds/tests and records exact patch/manifests. In its reserved slot, confirm no other run is active, settle sessions, stop only the verified owned PID, verify source/binary/signature, then replace the helper using the existing signed identity. Preserve the prior identified build for rollback. Do not change TCC, credentials, bundle/team identity or global security policy as a routine fix. New authority/signing changes require the separately agreed scope.
7. **Freeze and verify each cohort.** Record commit, any dirty state, vendor pins/patch hashes, runtime/SDK hashes, signed binary and launch/capability settings. No mutation/rebuild/install during a frozen cohort. Retain immutable original receipts and independent effects, including exclusions. Rerun the relevant full stage after shared targeting, event delivery or lifecycle changes; peer review does not erase this requirement.
8. **Integrate deliberately.** ChatGPT owns the native fix, verification and review response. Codex/person provides independent review and C06 handles cross-layer integration and final capability claims; review is not a handback of implementation. Merge/cherry-pick reviewed commits rather than copying mutable directories. Resolve source/patch conflicts in the integration checkout, regenerate and verify the combined patches, then rebuild/retest the combined build. Retain source commits and local evidence before rollback. No stage promotion from unit tests alone.

Until step 2 establishes the reviewed baseline and steps 3–5 establish isolation/ownership, the other chat can inspect and review evidence but should not start concurrent source changes or live runs. Existing fixture-only authorization does not automatically authorize broader browser/app access or permission changes.

## 11. Full experiment backlog

This table is generated from `research/reference-experiments.json` at the snapshot date. **“Specified, not run” means no accepted current paired execution in this catalog; it does not erase candidate-only or historical tests.** These are scenario/variant specifications, not 168 implemented test runners. Conditional/unavailable capabilities require explicit classification before being counted as runnable acceptance scope.

| Family | Variants | Catalog status |
| --- | --- | --- |
| `repl.bindings` | `normal`, `ordinary_error`, `unreached_declaration` | specified not run |
| `repl.output` | `text`, `image`, `emit_false`, `async_drain` | specified not run |
| `repl.reset` | `idle`, `pending_rpc`, `deferred_callback` | specified not run |
| `repl.deadlines` | `sync_loop`, `async_wait`, `queued_native`, `admitted_native`, `lost_reply` | specified not run |
| `repl.modules` | `valid`, `invalid_path`, `builtin_import`, `after_reset` | specified not run |
| `native.inventory` | `normal`, `partial_provider_failure` | specified not run |
| `native.identity` | `sibling_switch`, `ambiguous_name`, `sheet`, `closed_window`, `restarted_pid`, `stage_manager` | specified not run |
| `native.refetch` | `reordered_retained`, `removed_replaced_at_position`, `same_attributes_new_identity`, `ambiguous_candidates`, `value_only_change`, `moved_retained`, `order_only_retained`, `reinsert_retained` | discovery pilots only |
| `native.observation` | `focused_A_full_capture`, `focused_B_full_capture`, `unchanged_diff`, `one_control_change`, `screenshot_between_indices`, `two_windows` | partial exploratory evidence |
| `native.geometry` | `retina`, `resized`, `nonzero_origin`, `negative_display_origin`, `secondary_display` | specified not run |
| `native.capture_states` | `covered`, `minimized`, `off_space`, `closed` | specified not run |
| `native.click` | `indexed`, `coordinate`, `left`, `right`, `middle`, `double`, `chord`, `hold` | specified not run |
| `native.drag` | `background`, `foreground_if_reference_uses_it`, `mid_stop`, `blocked_target` | specified not run |
| `native.scroll` | `coordinate_1`, `coordinate_half`, `indexed_1`, `indexed_half`, `horizontal`, `mid_stop` | specified not run |
| `native.keys` | `unicode`, `astral`, `combining`, `key`, `chord`, `hold`, `keyboard_layout`, `mid_stop` | specified not run |
| `native.selection` | `text`, `cursor_before`, `cursor_after`, `ambiguous_match`, `stale_index`, `mid_stop` | specified not run |
| `native.value` | `normal`, `stale_index`, `delayed_ax_stop`, `closed_window` | specified not run |
| `native.paste` | `text`, `markdown`, `html`, `multiple_items`, `newer_writer`, `write_failure`, `pre_write_stop`, `post_write_stop` | specified not run |
| `native.secondary` | `normal`, `unsupported_action`, `stale_index`, `delayed_stop` | specified not run |
| `native.background` | `semantic`, `pointer`, `key`, `temporary_foreground`, `foreground_denied`, `user_intervention` | specified not run |
| `lifecycle.stop` | `queued`, `blocked_ax`, `mid_sequence`, `cleanup_pending`, `fresh_turn` | specified not run |
| `lifecycle.disconnect` | `eof`, `sigterm`, `worker_crash`, `helper_crash`, `empty_reply`, `malformed_reply` | specified not run |
| `lifecycle.clients` | `sequential`, `concurrent_background`, `foreground_contention`, `one_client_stop` | specified not run |
| `browser.identity` | `same_url_tabs`, `background_tab`, `closed_tab`, `reconnect`, `two_windows` | specified not run |
| `browser.dom` | `dom`, `iframe`, `cross_origin_frame`, `shadow_dom`, `stale_snapshot`, `canvas_coordinates` | specified not run |
| `browser.actions` | `click`, `fill`, `type`, `key`, `drag`, `scroll`, `locator`, `dialog`, `clipboard` | specified not run |
| `browser.transport` | `extension`, `iab`, `cdp_when_advertised`, `disconnect`, `host_stop` | specified not run |
| `host.authorization` | `allowed`, `denied`, `expired`, `forged_agent_label`, `two_clients` | specified not run |
| `host.preview` | `start`, `update`, `stop`, `target_closed`, `host_shutdown` | specified not run |
| `host.lock` | `lock`, `unlock`, `user_intervention` | specified not run |
| `host.audio` | `feature_disabled`, `start_stop`, `deadline`, `turn_stop` | specified not run |
| `workflow.native_browser` | `normal`, `recoverable_error`, `cancelled`, `resumed_fresh_turn` | specified not run |
| `docs.bootstrap` | `first_use`, `repeat`, `disabled_surface` | specified not run |

Total: 33 families, 168 variants. Full coverage and experiment evidence remain owned by the matrix/catalog rather than this snapshot.
