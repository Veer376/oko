> Work resumed on 20 October 2026. Current source/result authority is [REMAINING.md](REMAINING.md), [the resumed native checkpoint](docs/NATIVE_CHECKPOINT_2026-10-20.md) and [the coverage inventory](docs/NATIVE_COVERAGE_MAP.md). V2 acceptance identities distinguish execution routes and recompute retained producer evidence. The newly signed exact-window value correction requires its own live evidence; earlier helper `965e0db1…` passes remain historical. CLI/installed Companion defaults are unchanged, and no full stage is accepted. Older build/count/next-work statements below are historical.

# Computer-use reconstruction: status and remaining work

Ownership decision superseded 19 October 2026: **Codex owns D01–D08 and C01–C06. External chat delegation is cancelled.** The earlier split remains in Git history only. Preserve ChatGPT’s baseline work and continue investigation, corrections, verification and architecture in this chat.

Evidence snapshot: 19 October 2026, after the scoped background focus correction. This is project state and a task backlog, not a claim of complete Codex equivalence. Read the current code/build fingerprints before starting work; later chats may change this snapshot.

Latest correction: broad synthetic priming is removed from semantic AX dispatch. The menu guard no longer owns application-activation reversal, retires stale ordering work and yields to actual foreground ownership. Final signed-fixture discovery: two delayed activations retain real target foreground/key state; two quiet clicks preserve sentinel active/key state; no sentinel input. All 39 signed native regressions pass, including eleven Stop/recovery variants. See `research/native-background-focus-correction.md`.

Verification: 721 Rust tests (six ignored), 104 JavaScript tests, 29 Python tests, six serialization checks and twelve signed oracle checks. Failed attempts remain retained: invalid native event coordinates broke fixture JSON publication; test-only typing pacing and explicit post-Stop fixture reveal make interruption/recovery preconditions measurable. The final helper SHA is `5e719a522b1400ec6577abccde3d47cf6368b16c3ad0449d559dd7b873349f1d`, patch `c073b708a4655e1924b22adeb65cce8d3ee60fec53f88f9e9b3efbe7f8615d8a`. All 1473 installed/frozen reference entries verified unchanged; owned apps/helper stopped.

Reference focus follow-up adds 13 dossiers for separate focus/new-front notification state paths; exported/closed evidence: `research/native-reference-focus-notification.json`. Next: menu/responder/Catalyst/representative-app checks, remaining capture/reporting semantics and the full frozen paired native corpus. No ten/thirty or whole-stage compatibility gate has passed. Explicit browser restoration, host authority/genuine host Stop, browser implementation and Companion integration remain open.

Current execution backlog: [REMAINING.md](REMAINING.md). Browser implementation overlaps remaining native investigation; staged acceptance requirements are unchanged. Historical pending paragraphs are evidence history.

Latest Companion integration milestone supersedes older statements that no main-app source was changed: the injected Swift bridge now owns real MCP/host subprocess transports and captured-run authority. Confirmed-turn dispatch, Stop/terminal/cancellation, policy injection, error/images/receipt conversion and worker-replacement fencing are implemented. All 283 app automated tests, fifteen bridge cases, one real Node-runtime JavaScript smoke, 154 JS and 36 Python tests pass. The first Stop test exposed premature host-channel closure; the correction and failed attempt are retained. Signed helper hash is unchanged. The installed/default app backend has not switched; signed actual Stop/combined workflows, helper supervision, lock/intervention and compatibility gates remain pending. See `research/companion-integration.json` and the app's `docs/COMPUTER_USE_MCP.md`.

Standalone host authority is now implemented as an opt-in inherited control pipe (`COMPANION_CUA_HOST_FD`) with expiring per-turn capabilities, immediate admission fencing, native per-step revalidation and acknowledged provider/dispatch retirement. It is separate from agent MCP tools; host mode excludes compatibility `turn_ended`. Expiry, disconnect, stale grants, duplicate control requests, cleanup failure/retry and MCP EOF have subprocess/runtime tests. See [docs/HOST_CONTROL.md](docs/HOST_CONTROL.md) and the current host-authority evidence report. This is not signed Companion integration. The app's dynamic tool bridge must carry and validate the accepted run before `tool.run`; its existing reply-time check is too late for that purpose.

Latest frozen host milestone: 150 JavaScript tests, 35 Python tests, 39 signed native regression checks, 14 host-controlled running-Chrome checks and ten isolated-browser checks pass. These supersede older suite counts below. Reports: `research/host-authority.json`, `research/extension-host-acceptance.json` and `research/native-regression.json`. The Chrome host trial invokes the trusted authority owner directly; real inherited-pipe transport is independently tested through spawned MCP processes. Actual signed native host Stop and Companion integration remain unverified.

New signed native host milestone supersedes that final qualification: eleven inherited-pipe Stop/recovery scenarios pass 34 assertions; latest suites pass 153 JS and 36 Python tests. Reports: `research/native-host-acceptance.json` and `research/native-host-regression.json`. A prior trial confirmed Stop but failed recovery when native desktop bounds were Stage Manager thumbnails; the user reported interacting during that trial. A separate coordinator variable-shadowing bug prevented its aggregate publication. Both failures remain retained; the reporting bug is fixed, and ordinary-window host tests now require independent native desktop geometry before input. Actual Companion Stop-button integration, signed expiry/disconnect breadth, per-turn policy and paired reference stages remain open.

Current browser/runtime milestone: ten candidate-only browser checks, 113 JavaScript and 32 Python tests pass. The shared runtime reran all sixteen native regression stages / 39 signed checks. Reports: `research/browser-runtime-milestone.json`, `research/browser-isolated-acceptance.json`, `research/native-regression.json`. Native helper unchanged. Fifty-two browser rows expose partial candidate surfaces and are unresolved; zero capabilities are matched. The regression runner's later config/setup hardening has isolated tests; shared native/runtime sources remain identical to the live native run. Browser-only selector fencing was added afterward and reran the browser corpus.

Running-Chrome requirement clarified: reuse the user's Microsoft Playwright extension/token and existing authenticated profile; isolated Chromium remains a test backend. `src/extension-provider.ts`, `src/extension-worker.ts` and `src/extension-credentials.ts` implement a supervised connection with private credential loading, extension-granted inventory, explicit borrowed-tab claims, borrowed-close refusal and detach-on-retirement. Product config uses `COMPANION_CUA_BROWSER_MODE=existing`. Thirteen candidate-only live checks now pass, including existing-tab input, active-pointer cancellation, hidden-state restoration, stale handles and profile-cookie recovery (`research/extension-acceptance.json`). `src/extension-focus.ts` owns temporary exact-tab focus-emulation leases for background pointer actionability, with a pinned internal-session dependency and no forced clicks/tab selection. Failed trials and mechanism evidence remain in `research/extension-focus.json`. Full compatibility and signed Companion integration remain pending.

## 1. What we are building, and where

**Objective:** a portable computer-use MCP with observable behavior, reliability and performance measured against Codex Computer Use, followed by Mac Voice Companion integration.

| Location | Role |
| --- | --- |
| `/Users/aryaveer/Projects/companion-computer-use` | Current reconstruction, MCP runtime, pinned native sources, fixtures, comparison tools and research. Current computer-use implementation work happens here. |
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

**An experimental public browser wrapper and isolated Chromium provider are now implemented; reference/browser compatibility is NOT accepted.**

- `src/browser-facade.ts`, `src/browser-contract.ts` and `src/browser-provider.ts` provide configured-provider discovery, selection, owned tab handles, document-fenced string locators, navigation, main-document ARIA snapshots and screenshots. `COMPANION_CUA_BROWSER_EXECUTABLE` explicitly enables a fresh headless Chromium process; personal profiles and the installed extension are not attached.
- `src/runtime.ts` shares admission/cancellation across native and browser work, reports browser calls separately, and fences replacement input until both providers retire. Existing native SDK configuration remains `preferTypedBrowser:false`; the independent browser adapter never falls back to native Chrome AX.
- Expanded frame DOM, dialogs, clipboard, coordinate actions and preview remain unavailable. The independent Playwright-extension provider implements scoped borrowed-tab access; live grant/claim and the standalone host-gate trial pass. Signed Companion/browser host integration is pending. OpenAI extension/native-messaging compatibility remains unimplemented and is not required for this transport. Candidate-only MCP/lab checks do not establish reference parity.
- The reference browser inventory has 148 declared members across 22 interfaces, including properties/helpers. These are not 148 implemented actions. Conditional exports, audio and preview need separate availability decisions.
- User-reported extension: `hehggadaopoacecdllhhajmbjkdcmajg`, version `1.26.1005.11759`. Working side chat did not establish computer-control connectivity.
- The matching public CRX and bundled native host were investigated. Standard Chrome registration for `com.openai.codexextension` was absent when checked. Installed profile reads returned EPERM, and the actual enabled/connected control backend remained unresolved. These are historical observations; recheck before diagnosing today's state. No registration or security settings were changed.

Still deferred: full browser DOM/frame contract and installed-extension transport; portable authenticated host/session authority; helper supervision/recovery owned by the host; live preview/streaming; lock/intervention behavior; conditional audio; signed Companion integration; representative cross-app/browser workflows. A screenshot returned to the agent is implemented observation, not a live-preview or background-control guarantee.

Permissions do not transfer merely because code is copied into Companion. Decide whether Companion retains this helper or executes inside its own signed process, then validate the actual responsible process/TCC/signing behavior. Other agents may use our MCP when given a compatible local connection and explicit authority; OpenAI's private host session is not inherited.

## 5. Evidence at this snapshot

Current signed native binary SHA-256:
`5e719a522b1400ec6577abccde3d47cf6368b16c3ad0449d559dd7b873349f1d`

Current native patch SHA-256:
`c073b708a4655e1924b22adeb65cce8d3ee60fec53f88f9e9b3efbe7f8615d8a`

| Evidence | What it proves |
| --- | --- |
| 721 Rust tests passed; six ignored | Current native isolated tests. Not universal OS/app behavior. |
| 113 JS tests; 32 Python tests passed after browser implementation | Evaluator/provider/diagnostic/reporting checks. Not signed native or reference parity. |
| 39 signed native checks rerun after browser/shared-runtime implementation | One host/disposable fixture: input, foreground policy, window/process lifecycle, multi-client, gesture and eleven Stop/recovery operation variants. |
| Earlier eight paired stale-target discovery cases | Same observed effects on that frozen candidate/reference cohort, one pair per case. Historical after the latest native build; not a repeated-trial gate. |
| Historical before/after click profiling | Nine valid samples per workload per build; 36 intended original-button effects, no sentinel or additional one-second late effect. Sequential candidate cohorts, not a new reference comparison. |
| Historical latency median / p95 | Normal: 602.8/620.3 → 483.4/508.6 ms. Reorder/move recovery: 739.5/768.3 → 673.1/703.6 ms. |
| Reference map | 216 rows, 33 experiment families, 168 variants; zero rows promoted to `matched`. All stage gates remain unpassed. |

The baseline profile planned ten samples per workload, completed nine per workload, then refused a setup before input. Earlier startup/telemetry failures are retained. Historical observation comparison also has an excluded trial and unresolved latency gaps. Report exclusions rather than replacing them silently.

Helper and disposable test apps were stopped after acceptance. The signed helper remains installed. Runtime build artifacts are local. The reconstruction now has initial commit `3427ac658ece03947007be28ca021e1749db5557`. Its 74 entries contain the selected source/docs and vendor gitlinks; ignored research/build/evidence files remain local. Content-hashed evidence revisions remain distinct from Git commits. Reference/evidence directories must be shared separately if another chat lacks local access.

Evidence entry points:

- `research/native-click-latency-validation.json` and `research/native-click-latency.md`: historical click profile and remaining cost.
- `research/native-refetch-recovery-validation.json`: historical eight paired recovery cases.
- `research/native-observation-comparison.json`: historical AX/image paired observations and exclusions.
- `research/compatibility-matrix.json`, `research/reference-experiments.json`, `research/reference-map-revision.json`: coverage and gates.
- `research/native-reference-witness-map.json`, `research/native-reference-invalidation.json`: recovered native matching/monitor evidence.
- `research/browser-reference-map.json`, `research/browser-extension-distribution.json`, `research/browser-connection-status.json`: browser evidence and access gaps.
- `research/host-reference-map.json`: static host boundaries and untraced native addons.

## 6. Problems and missing evidence, ordered

Scoped native correction verified: broad AX priming and automatic late-guard activation reversal are removed. Menu/responder/Catalyst and representative-app coverage remains open; full reference acceptance and latency are still unmet.

1. **Remaining latency:** the candidate waits roughly 300 ms for synchronous window-change reporting, with a one-second total observation/protection deadline. Recover the reference's return/protection contract before changing that policy. Classification waste was fixed; reference latency remains unmet. Measure recovery's extra refusal/refresh cost separately.
2. **Refusal/recovery semantics:** candidate and reference error contracts differ. Exact notification-triggered invalidation, transformed attributes, missing-versus-empty handling and operation-specific `ignoreValueChange` flags are not fully recovered. Current matching is deliberately narrower.
3. **Incomplete paired acceptance:** candidate-only regressions and single discovery pairs are not the ten/thirty paired gates. Most experiment families have specifications but no current paired execution.
4. **Observation/geometry preconditions:** ambiguous windows, Stage Manager thumbnails, AX/image consistency, stale capture/index behavior, minimized/off-Space targets, Retina/resizing/multiple displays and permission-loss behavior need controlled coverage. A setup refusal is not automatically an executor defect.
5. **Lifecycle/fault boundaries:** genuine host Stop, queued versus admitted work, helper crashes/reconnect, lost replies, uncertain outcomes, held-input release and concurrent client/foreground contention need broader evidence. Native session Stop has scoped passes; authenticated host ownership does not.
6. **Clipboard/input limits:** rich formats, multiple representations/items, a newer clipboard writer, write/restore failures, post-write cancellation, keyboard layouts and unsupported hold/chord behavior remain gaps. Do not call rich paste complete from text-paste acceptance.
7. **Browser implementation:** connection/authentication, provider selection, stable tab/frame/document identity, DOM observations, locators, navigation, background tabs, screenshots, dialogs, disconnect/Stop and permissions need implementation plus browser labs.
8. **Host/Companion integration:** supervision, authority, signing/TCC ownership, preview, lock/intervention and combined voice/native/browser workflows remain separate work.
9. **Operational delivery:** production MCP registration, packaging/bootstrap and trusted-client policy are not finished. No private OpenAI authorization should be replicated or reused.

## 7. Current ownership and execution order

External delegation is cancelled. Codex owns every D01–D08 investigation/testing task and C01–C06 implementation/coordination task end to end. No separate chat is authorized by this document to make concurrent changes or drive the desktop. The previous task split is historical, not a current workflow.

The user approved accelerating browser implementation alongside remaining native investigation. [REMAINING.md](REMAINING.md) owns the current order and bounded native safety gate. Preserve the reviewed initial commit, frozen evidence and failed attempts. Candidate batches validate implementation; the original frozen paired stage gates remain necessary before compatibility promotion or signed Companion replacement.

## 8. Source, build and live-test discipline

- Preserve baseline `3427ac6` and existing dirty vendor work. Local vendor modifications must match the recorded reviewed patches; root submodule dirtiness is expected when those patches are applied.
- One owner controls live UI, installed helper replacement, fixtures/mailboxes, pointer/clipboard and browser activity. Separate source or sockets do not isolate those resources.
- Freeze source/runtime/SDK/binary identity and launch/capability settings before a cohort. Do not rebuild/install mid-cohort. Rerun the relevant full stage after shared targeting/delivery/lifecycle changes.
- Keep proprietary reference files, credentials, generated evidence/config and build outputs local and ignored. Review actual content before staging selected source changes; no blanket `git add .`.
- Retain failed/invalid trials and exact original receipts. Classify defects, compatibility differences, setup failures and unresolved behavior separately. Do not automatically replay uncertain input.
- Record request acceptance, delivery, observed target effect and bounded settlement separately. Capture health and timing scope must accompany conclusions.
- No TCC bypass, credential reuse, global security change or user-app restart to force a result. Use the specifically authorized disposable helper/fixtures and verify owned PIDs before stopping them.
- The coordinator publishes the compatibility matrix and stage decisions after reviewing measured evidence. Unit tests and matching signatures alone do not establish parity.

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

Each investigation/fix report should include:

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

## 10. Baseline review status

ChatGPT created initial commit `3427ac6` and strengthened `.gitignore` to exclude the complete local research tree, build/dependency/tool output and common credential/log patterns. A follow-up inspection confirmed all 71 inventory hashes matched, both vendor diffs matched their recorded patches with no untracked vendor source, and no research/build/evidence or key/log paths were in the tracked tree. This path/hash check is not a comprehensive secret/provenance audit certificate.

`INITIAL_COMMIT_REVIEW.md` retains the original reviewed inventory. Later source corrections are separate working changes and do not retroactively change that baseline inventory. Independent development checkouts and an external-chat live-resource scheduling system are no longer prerequisites because delegation is cancelled.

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
