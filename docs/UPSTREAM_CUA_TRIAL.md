# Upstream Cua MCP trial

Initial trial: 26 October 2026. Native adapter installed: 27 October 2026. Companion now uses its persistent REPL over CuaDriver native operations; its separate raw upstream MCP entry is disabled. Browser attachment is still pending.

## Checkpoint and source ownership

- Baseline app commit: `cc0cc5b0918e5794151c6380160e71cc9b2437c3`.
- Baseline tag: `companion-v1-before-cua-2026-10-26`.
- Active app checkout: `/Users/aryaveer/Projects/mac-voice-companion`, branch `codex/cua-v2-exploration`.
- The extra V2 worktree was archived through Codex; other existing worktrees were left alone.
- Upstream fork checkout: `/Users/aryaveer/Projects/cua`, `origin=https://github.com/Veer376/cua.git`, `upstream=https://github.com/trycua/cua.git`.
- App source and the separately installed old helper are preserved. No `git clean`, destructive reset or stash was needed.

## Installed trial

The official Driver component release `cua-driver-rs-v0.38.0` is installed at `/Applications/CuaDriver.app`, bundle ID `com.trycua.driver`. The downloaded archive matched its published SHA256SUMS and both extracted and installed app bundles passed strict deep codesign verification. No local signing identity was substituted.

Companion's existing private Codex configuration, `~/Library/Application Support/MacVoiceCompanion/Codex/config.toml`, now contains the table in [the configuration example](../config/cua-upstream-trial.toml). Existing model, account, approval and sandbox configuration was preserved; the desktop Codex global config was not edited. New stdio MCP clients proxy through the CuaDriver-owned daemon so the cursor overlay and macOS permissions have the supported app owner. This is not `mcp --direct`.

Initial config bytes and an integrity manifest are retained outside Git at `/Users/aryaveer/Projects/cua/.companion-exploration/companion-mcp-checkpoint-2026-10-26/`. Credentials and generated evidence are not in this commit.

Product telemetry and update checks are disabled in the MCP environment; Driver's persisted telemetry setting was also disabled. The initial permissions CLI invocation used the vendor default before that setting was applied; this trial does not claim zero first-launch telemetry. An update is a separate reviewed candidate rather than an automatic replacement of this pinned version.

## Initial discovery evidence — 26 October

- Published executable MCP discovery returned server `cua-driver`, version `0.38.0`, with 62 tools.
- A separate Codex app-server 0.157.0 using Companion's actual Codex home discovered `cua_upstream`, its matching server version and all 62 tools. Discovery exited cleanly without a model request or action tool call.
- After the user granted permissions, `check_permissions` through that Codex app-server returned Accessibility and Screen Recording as granted, attributed to the installed `com.trycua.driver` daemon. Direct ScreenCaptureKit readiness was explicitly `not_checked`; screenshot capture remains unverified.
- Companion was gracefully restarted and is Ready. Its process tree now owns a Codex app-server and an upstream MCP proxy. The old bridge's `ComputerUse.enabled` preference is disabled; its previous value is retained with the checkpoint.
- No native/browser mutation, cursor feedback or agent-generated task has passed acceptance for this trial yet. Catalog discovery and the read-only permission call do not establish those behaviors.

The full local schemas and catalog are at `/Users/aryaveer/Projects/cua/.companion-exploration/runtime/0.38.0/mcp-tools.json` and `.companion-exploration/MCP_CATALOG.md`.

## Initial raw-MCP user trial — historical

Start a new Companion conversation and explicitly ask it to use `cua_upstream` for a disposable native app task. For example: “Use cua_upstream to open Calculator, calculate 6 × 7 and verify the displayed result.” The first observation should establish the target before input. Web-profile control has its own upstream authorization/setup boundary and is not established by the native grants.

The existing computer-use switch governs the old `companion_js` bridge only. It does **not** disable a separately configured MCP. For this trial the old bridge should be disabled to avoid selecting the wrong execution path. To disconnect upstream, disable/remove its MCP table and restart the app's Codex runtime. This limitation needs a unified setting if the trial becomes permanent.

Cua owns its driver sessions, cancellation/deadlines and cleanup. Companion currently uses Codex's ordinary MCP path for these tools. This does not establish our old bridge's private host leases, terminal-turn retirement, Force Stop or recovery guarantees for the new provider. Do not claim those contracts have migrated. Keep the trial to observable, reversible tasks until those paths are exercised.

`run_script` batches native JavaScript operations with a fresh QuickJS environment per call; it is not persistent `companion_js`. The later adapter can retain our evaluator and call the upstream tools, but it must deliberately map sessions, handles, images, cancellation and cleanup. Spaces/Teleport, VMs and notch UI are separate components and are not installed by this Driver trial.

## Agreed integration direction

Retain the persistent `cua_repl_js` evaluator as one agent-facing JavaScript interface over supported services. Native application objects use CuaDriver operations. The initial proposal to use Driver browser operations is superseded by the user-approved paired extension/Playwright path after the existing-profile attachment refusals; see the [browser implementation checkpoint](PAIRED_BROWSER_IMPLEMENTATION_2026-10-27.md). Future Space discovery/lifecycle and Teleport remain planned integrations with the upstream Cua SDK and required Spaces runtime. This is an integration of supported surfaces, not a reconstruction of the platform or a persistence wrapper around fresh `run_script` calls. The services retain separate owners underneath the interface.

An automation session tracks task control, cursor and cleanup; it is distinct from a Space, which identifies a computer environment. A future session object may expose application/browser binding within an explicitly selected local or Space target. Exact JavaScript names are undecided. Ending a session does not imply deleting its Space. Bindings belong to their computer, connection generation and session; reconnects and Teleport destinations require fresh bindings. Application-following and explicitly pinned-window behavior remain distinct.

The old backend implements rich native paste and text selection through operations not advertised by the installed upstream Driver. Those capabilities require an explicit port or upstream addition before the new interface can claim them. Direct Driver discovery and permission checks do not establish browser, Space, Teleport or unified-REPL acceptance.

## Persistent native adapter — tested source candidate, 27 October

### Files and repository ownership

The adapter is implemented in `/Users/aryaveer/Projects/companion-computer-use`; `/Users/aryaveer/Projects/cua` remains the unchanged upstream engine for this stage. These are regular project checkouts, not a hidden worktree.

- [upstream-provider.ts](/Users/aryaveer/Projects/companion-computer-use/src/upstream-provider.ts): maps the persistent native facade to Driver actions and observations.
- [upstream-client.ts](/Users/aryaveer/Projects/companion-computer-use/src/upstream-client.ts): owns the Driver MCP proxy, session and cleanup.
- [ComputerUseBridge.swift](../Sources/ComputerControl/ComputerUseBridge.swift): registers Companion's agent-facing tools and retains host authority.
- [ComputerUseUpstreamRuntimeSmokeTests.swift](../Tests/ComputerUseUpstreamRuntimeSmokeTests.swift) and [test-upstream-native.sh](../scripts/test-upstream-native.sh): exercise the production Swift bridge against a signed Driver and disposable fixture.

"Opt-in source" described the initial implementation before the installed rollout recorded below. Browser integration belongs in this adapter first. Capabilities absent from Driver, such as the previous rich-paste/text-selection operations, may require additions in the Cua fork rather than facade-only wrappers; that implementation choice remains pending investigation.

Companion exposes the worker as `cua_repl_js` and reset as `cua_repl_js_reset` on newly created threads. Older conversations retain their stored names; dispatch-only legacy aliases preserve those conversations. The underlying MCP wire methods remain `js` and `js_reset`.

The existing supervised JavaScript worker now supports an opt-in `UpstreamNativeProvider`. It maps application operations directly to public CuaDriver MCP calls through a parent-owned proxy/session; it does not put another evaluator inside `run_script`. Variables and application objects persist across cells within the owning control session. Reset, Stop, timeout and process replacement invalidate them. Normal Companion turn completion still closes its transport; conversation-long persistence is not implemented.

`cua.listWindows()` supplies exact process/window identities. `cua.getApp({pid, windowId})` pins one window; named selectors refuse ambiguous multi-window applications. Current snapshot tokens ground indexed actions, sibling wrappers invalidate old row maps, and coordinate clicks require a captured frame. Full observations are currently used to preserve complete element maps. Supported operations include AX/images, click, setValue, typeText, keys/shortcuts, integer page scroll and selected AX actions. Unsupported paste, text selection, held input, modified click, drag and fractional scroll return explicit errors. Browser methods retain their separate existing provider.

Host Stop immediately fences subsequent dispatch and obsolete output. **An upstream action already admitted can still finish:** ordinary Driver MCP requests are serial, so retirement waits for the action response and exact `end_session` acknowledgement. This is verified drain/cleanup, not immediate native preemption. The visible Companion Stop button remains separate acceptance work; installed rollout is recorded below.

Initial source verification on official signed CuaDriver 0.38.0 used only a disposable two-window AppKit fixture:

- Backend: **297 tests passed**, including real stdio transport, cleanup failures/retries, crashes, stale targets, ambiguous windows and complete snapshot-map coverage.
- Companion automated regression: **461 Swift tests and 11 Python tests passed**. No production Swift implementation changed.
- Actual production Swift Bridge/Transport → persistent MCP worker → Driver: **one opt-in native smoke test passed**, including persistence, AX/images, host Stop, fresh-run recovery and obsolete-owner refusal. The reproducible [runner](../scripts/test-upstream-native.sh) also passed against the final backend.
- Live native acceptance: **ten grouped scenario checks passed**: persistent variables/app object, five exact-window clicks, sibling isolation, background action while a sibling stays key, Unicode editing/typing, shortcuts/arrow input, full-window screenshot, unsupported-capability refusal, native Stop/drain and fresh-run/process recovery without replay. These are scenario checks, not ten repeated trials or a parity benchmark.

Final native evidence, source hashes and target-side trace: `/Users/aryaveer/Projects/companion-computer-use/research/evidence/upstream-repl/2026-10-26T19-36-02.942Z-bcb2552a-e854-4ffb-923b-a591a9bc44b0/`. The UTC directory date is 26 October; the local trial ran on 27 October. `cleanup.json` confirms final source hashes, fixture/private-daemon exit, socket/PID-file removal and continued Chrome/shared-Driver operation. Two failed harness trials are retained: incorrect host request fields and an incorrect UTF-16 arrow-key expectation over a grapheme. Neither is counted as a Driver defect or pass. Review found a partial-diff map defect; full observations and a regression test corrected it before the final run.

Implementation/configuration and limits: [backend native REPL contract](/Users/aryaveer/Projects/companion-computer-use/docs/UPSTREAM_NATIVE_REPL.md). At that initial source-verification stage, installed Companion settings, helper, signing, TCC and browser settings were unchanged. The old source provider remains the default. Browser replacement, Spaces/Teleport, rich-paste/selection ports, representative-app coverage, multi-display and performance/parity qualification remain pending.

## Rollback

Disable `mcp_servers.cua_upstream.enabled` in Companion's private config (or remove only that server's tables), then restart Companion's Codex runtime. Re-enable the old computer-use switch if needed. Keep unrelated config changes; restore the exact backup only when its before/after hashes and lack of intervening edits have been checked. Driver can remain installed but disconnected. Do not reset TCC or change either app's signing identity for rollback.

References: [Driver component release](https://github.com/trycua/cua/releases/tag/cua-driver-rs-v0.38.0), [upstream embedding](https://github.com/trycua/cua/blob/main/libs/cua-driver/rust/Skills/cua-driver/EMBEDDING.md).

## Installed native REPL trial — 27 October

At the user's request, installed a frozen adapter release `4f089e718d00b32c59aa` under `~/Library/Application Support/CompanionComputerUse/installed/upstream/` and rebuilt/relaunched Companion at its existing app path. `ComputerUse.nativeProvider=upstream` selects its separate launcher/profile; `ComputerUse.enabled=true` enables accepted-turn authority. The old bootstrap/profile/helper remain intact. Companion's `mcp_servers.cua_upstream.enabled=false` avoids a competing raw-tool execution path; Codex's own MCP configuration is unchanged.

The candidate and installed app pass strict deep signature verification, retain the previous designated signing requirement and have matching binary hashes. Running image UUID `34FAA2B4-8283-3674-A84C-B43CF061E5DD` matches the installed binary; launch heartbeats are fresh with zero diagnostic health failures. The original official CuaDriver is reused unchanged; no Driver rebuild, TCC or Chrome setting changes were needed for native control.

Verification: 463 automated Swift tests, 11 app Python tests and eight upstream-installer Python tests pass. An actual installed launcher → MCP → signed Driver read-only smoke proves app inventory, persistent value42 and confirmed host retirement. Native action acceptance remains the earlier disposable-fixture evidence; this rollout does not claim a real model-driven GUI Stop test. Native coordinate input remains disabled in Companion's accepted policy. The upstream profile initially allows all apps; Settings can restrict it to selected bundle IDs. Browser configuration is initially absent.

Rollback/evidence: `/private/tmp/companion-upstream-rollout-checkpoint/` holds configuration/preferences, runtime smoke, installed hashes and launch health. The previous signed app is retained beside the installed bundle in `.companion-upstream-repl-checkpoint-20261027/`. To restore the previous path, retire active work first, restore the previous app, restore the saved native-provider/enabled preferences and the exact raw-MCP setting if unchanged elsewhere. The initial raw-MCP rollback instructions above describe that older trial, not this installed adapter.

### Native name-resolution correction

The user's first trial exposed two running `ChatGPT` inventory entries: the desktop bundle `com.openai.codex` and its embedded `com.openai.codex.cli` helper. Both expose the same display name. The adapter rejected them before window ownership was considered. Name resolution now accepts only a unique matching running window owner; multiple actual owners or titled windows still require exact selection. Two deterministic tests cover helper duplication and genuine ambiguity. The built-in Computer tool's comparison resolved `com.openai.codex` and refused it under that tool's own app policy; no attempt was made to bypass the restriction. That result does not prove its general ambiguity semantics.

Frozen backend update `1b2cac84e2df9e518e2d` contains the resolver correction and is selected on subsequent Companion runtime launches. The app need not be rebuilt for this backend-only update; an active process retains its original immutable release until retirement. Browser configuration remains absent. The exported native-only commit candidate passes 267 Node tests and eight installer Python tests; broader working-tree counts include separately uncommitted work.

A separate source browser adapter shares the native session and exposes exact-window/tab binding, semantic DOM refs and typed actions through the REPL. Mock/worker tests cover its facade, stale targets, shared retirement and refusal behavior. The real source MCP path enumerated three Chrome windows, then returned `browser_consent_required` with `delivery:not_dispatched` and confirmed cleanup. No live page action passed. Earlier granted-runtime qualification still has the separate App Data discovery blocker. [Browser contract and evidence](/Users/aryaveer/Projects/companion-computer-use/docs/UPSTREAM_BROWSER_REPL.md). Current-tab selection, full browser workflows and the supported connection correction remain pending; the installed native trial does not silently switch to an alternate browser route.

Native-only backend checkpoint: `fdaa6f1b8f5a721e0266a29635e9c47651c984db` in `/Users/aryaveer/Projects/companion-computer-use`. Browser changes remain uncommitted.

Later installed browser trial: the native executor remains official CuaDriver; the paired Companion Browser extension supplies existing/current-tab Playwright access. Runtime `a444f26409b3709fc2a1` is now selected. [Current browser implementation and qualification](PAIRED_BROWSER_IMPLEMENTATION_2026-10-27.md) supersedes the earlier browser-absent installation status above and records the remaining workflow/release gaps.
