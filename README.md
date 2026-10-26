# Companion Computer Use

Independent native macOS computer-use MCP implementation built on pinned MIT-licensed OpenSky sources. It exposes a persistent JavaScript evaluator and a native `cua` API. Optional browser adapters expose scoped browser/tab/locator operations in running Chrome through the authorized Playwright extension, or in isolated Chromium for tests. Full browser compatibility, host integration and live preview remain pending. This is development software; complete Codex parity and Companion integration are not established.

Current release blockers and execution order: [REMAINING.md](REMAINING.md). Architecture, detailed experiments and historical evidence: [HANDOFF.md](HANDOFF.md).

An opt-in [upstream native provider](docs/UPSTREAM_NATIVE_REPL.md) connects the same persistent evaluator to official CuaDriver over MCP. The old native provider remains the default. Browser and unsupported native capabilities retain their separate implementation status.

## Reference comparison

The [reference architecture](research/reference-architecture.md), [compatibility matrix](research/compatibility-matrix.json) and [experiment catalog](research/reference-experiments.json) govern reconstruction. Frozen shipped artifacts establish static identity; existing candidate-only passes do not establish reference parity. The [Chrome connection investigation](research/browser-connection-status.json) records a user-reported installed extension with working side chat but no Chrome backend advertised to this chat. Native and browser acceptance remain separate gates.

Latest native correction: [background focus verification](research/native-background-focus-correction.md) removes broad AX priming and duplicate late activation restoration. Four fresh focus probes and 39 signed native regressions pass. Menu/Catalyst coverage and the full paired compatibility gates remain open.

## Components

```
MCP client → stdio MCP server → supervised JS worker
                              ↓ validated native/browser RPC
                  per-client OpenSky SDK state
                              ↓ explicit local socket
               signed Companion Computer Use.app
                              ↓ AX / native input / capture
                         target application
```

An optional Playwright adapter drives either an authorized running-Chrome connection in a supervised process or a separate headless Chromium process for tests. This route has no native AX fallback. The parent process owns helper configuration. Evaluated JS has a JSON bridge, native facade, timers, a read-only monotonic `performance.now()` clock, and explicitly registered ESM package roots. Other Performance APIs are unavailable. A separate process is the termination boundary. Node VM capability reduction is not an OS sandbox for hostile JavaScript. MCP clients must be trusted local operators.

Native requests use the CLI by default. The opt-in `COMPANION_CUA_NATIVE_TRANSPORT=daemon` client talks to the same standalone helper over the explicit `COMPANION_CUA_SOCKET`. It verifies daemon metadata before each request, retains the explicit CLI session namespace and native authorization checks, and uses independent request sockets so Stop can overtake an admitted action. It never auto-revives sessions or replays uncertain input. A changed daemon PID requires a new provider/authority boundary. Transport responses are bounded to 64 MiB and a 30-second deadline; timeouts after dispatch report unknown delivery. This differs from the existing persistent MCP proxy, whose requests serialize and whose sessions belong to its transport. The installed Companion runtime uses this daemon transport; its ownership policy is described below.

## Installed ownership

The installed launcher permits one MCP connection. Another registered connection refuses at startup with bounded blocker kind/PID metadata; it must disconnect normally before ownership transfers. A missing-process reservation stays fenced until retirement or previous-boot evidence establishes cleanup. Each request owns its exact desktop acquisition, and Stop/reset/shutdown join that request before releasing it. Expiry renews only after native quiescence and never replays a cell. Development multi-client labs do not establish installed sharing support. See [the current repair and validation record](docs/REQUEST_OWNERSHIP_REPAIR_2026-10-26.md).


Each connection owns private SDK target/token caches and screenshots. The helper is shared and owns Accessibility and Screen Recording grants. Stop/reset retires the exact native session and blocks replacement input until a matching inactive cleanup receipt. Native value writes, paste, typing, selection and key actions check revocation after waits and before further mutations; already-sent OS input and other native routes can still have unknown outcomes. Do not retry uncertain input automatically. Missing/malformed CLI replies fence native input until reset confirms exact session cleanup.

## Build

Requires Apple Silicon macOS 14+, Xcode command-line tools, Node 24+, and an existing signing identity for signed acceptance. Build scripts do not modify the global Rust profile.

```sh
python3 scripts/prepare-sources.py
npm ci --ignore-scripts
npm --prefix vendor/opensky ci --ignore-scripts
scripts/bootstrap-build-tools.sh
scripts/build-native.sh
npm test
```

Source revisions, tooling, and the reproduced Rust compatibility issue are in `sources.lock.json`. Local modifications to upstream code are recorded in `patches/`; preparation refuses unexpected edits. Upstream authorship and MIT license files remain in each submodule.

Package with an existing certificate:

```sh
python3 scripts/install-helper.py --identity CERTIFICATE_SHA1 --team TEAM_ID
```

This installs `~/Applications/Companion Computer Use.app` and does not launch it. Replacement requires `--replace`, a matching bundle/team, and a stopped helper. The installer verifies that the binary matches its source/build manifest and records that manifest, the exact native source patch and upstream license inside the signed bundle. Native builds check source identity before and after compilation; edits during a build invalidate its installable manifest. Source identity includes staged and unstaged changes; untracked native sources must be recorded before building.

## Run

The server requires explicit helper configuration and never automatically starts the helper:

```sh
export COMPANION_CUA_APP="$HOME/Applications/Companion Computer Use.app"
export COMPANION_CUA_BINARY="$COMPANION_CUA_APP/Contents/MacOS/opensky-driver"
export COMPANION_CUA_HOME="$HOME/Library/Application Support/CompanionComputerUse"
export COMPANION_CUA_SOCKET="$COMPANION_CUA_HOME/driver.sock"
node dist/server.js
```

Launch the signed helper through LaunchServices with an explicit capability manifest before connecting a client. Generate host-specific test configuration with `python3 scripts/prepare-fixture-config.py`; launch using `build/native-fixture-manifest.json`. Its app/window grants authorize only the disposable fixture; app inventory metadata and private screenshot output are also admitted. It is not an all-app production policy. Grant the helper its macOS permissions through System Settings. No TCC reset or automatic grant is used.

`COMPANION_CUA_FOREGROUND=deny` refuses explicit foreground steps, selection (which can activate internally), and activation/launch/menu-assist calls before transport dispatch. It does not establish that an application can never activate itself; native preservation acceptance remains required. The default is `allow`, matching the current SDK foreground fallback behavior. The policy is parent configuration and cannot be changed through evaluated JavaScript.

MCP tools are `get_status`, `js`, `release_control`, `js_reset`, `js_add_node_module_dir`, and `turn_ended`. Compatible clients may remain connected; one controller owns input across cells. Standalone callers release control when finished. See [session ownership and transfer](docs/MULTI_CLIENT_CONTROL.md). Example JS:

```js
let app = await cua.getApp("dev.macvoicecompanion.computeruse.fixture");
await app.getAXStateAndScreenshot();
// Use current observation indices for actions.
```

## Running Chrome through the Playwright extension

Host-controlled launch and the separate turn/Stop protocol are documented in [HOST_CONTROL.md](docs/HOST_CONTROL.md). This opt-in boundary is implemented in the standalone runtime; Companion integration remains pending.

The production browser direction is the user's running, authorized Chrome profile, including signed-in sessions. Enable this backend explicitly:

```sh
export COMPANION_CUA_BROWSER_MODE=existing
export COMPANION_CUA_BROWSER_EXECUTABLE='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
export COMPANION_CUA_EXTENSION_TOKEN_FILE="$HOME/.config/playwright-extension/chrome.env"
# Optional: explicit Chrome profile directory name, such as Default or Profile 1.
# export COMPANION_CUA_CHROME_PROFILE='Default'
```

The provider uses the existing Microsoft Playwright extension and local token format from the installed `playwright` skill. It requires Chrome already running and never falls back to a separate profile. It reuses Playwright's exported extension factory from pinned `playwright-core` 1.64.1; this is an implementation-version dependency covered by acceptance, not a claim that the factory is a stable public API. No installed CLI or extension code is modified, and no new browser is downloaded.

A dedicated connection process reads the private owned token file and holds the credential/extension/CDP lifetime. The JavaScript evaluator receives only validated JSON capabilities and scoped handles. The extension's own authorization/tab-group boundary determines which existing tabs are visible; a token does not make every personal tab accessible. Connection/new-tab foreground behavior is not yet an accepted guarantee.

```js
let browser = await cua.getBrowser({id: "chrome"});
let granted = await browser.user.openTabs();
// Select an existing tab that the extension has granted to this connection.
let tab = await browser.user.claimTab(granted[0].id);
nodeRepl.write(await tab.playwright.domSnapshot());
await tab.playwright.getByLabel("Draft", {exact: true}).fill("Hello");
```

`claimTab` records an explicit client selection within the extension grant; it is not separate human approval or authenticated host-turn authority. Reads may inspect granted tabs without a claim; mutation requires a claim or a tab created by this connection. Borrowed tabs cannot be closed through this API. Retirement detaches CDP and invalidates handles while preserving physical Chrome tabs, including created tabs. Close disposable owned tabs explicitly when finished. Context viewport, permissions, media defaults and borrowed-page initialization scripts are not overridden. The existing Local System automation marker is installed only on pages this provider creates.

Pointer actions (`click`, `check`, `uncheck`) temporarily enable exact-tab focus emulation so Playwright's animation-frame stability checks work on hidden Chrome tabs. This changes the page's reported visibility/focus during input; it does not select the Chrome tab. One lease serializes pointer actions per tab, revalidates authority/document identity, and restores emulation afterward. Failed restoration fences the generation and retires its transport. This uses the pinned factory's internal existing-tab session because Chrome's extension rejects public `newCDPSession` attachment; a dependency upgrade requires revalidation. Fill and keyboard actions retain their normal Playwright behavior. Global foreground preservation remains unaccepted.

Stop acknowledgement means local workflows drained and the connection process disconnected/exited. Previously delivered input/page effects may remain unknown. A crash without acknowledgement remains fenced; it is not automatic reconnect/replay or full host Stop. Diagnostics return fixed error categories rather than raw extension errors/credential URLs. First pairing and token rotation remain user actions through the existing skill.

The localhost acceptance runner is `node scripts/extension-acceptance.mjs --run`. It opens disposable fixtures, verifies profile reuse with a synthetic HttpOnly cookie, and waits for a fixture-only tab-group grant. Read the live phase, PID and deadline in `build/extension-acceptance-current.json`; expired names are not actionable. Chrome labels the group `Playwright · Companion Lab …`. Thirteen candidate-only live checks pass, including borrowed-tab input/close refusal, cancellation during a moving target's active pointer lease, hidden-state restoration, stale handles and fresh connection recovery. Failed attempts remain retained. This is separate from real website credential inspection and paired reference acceptance.

## Experimental browser adapter

Set `COMPANION_CUA_BROWSER_EXECUTABLE` to an absolute Chromium executable before starting the MCP server. The provider `chromium-isolated` launches only when a tab is created. It owns a fresh headless process/context and never attaches a personal profile or the installed ChatGPT extension. `playwright-core` is pinned in the lockfile; no browser is downloaded by installation. A configured executable must be tested with that pinned version.

```js
let browser = await cua.getBrowser({id: "chromium-isolated"});
let tab = await cua.createBrowserTab("chromium-isolated", "http://127.0.0.1:PORT/lab/a");
nodeRepl.write(await tab.playwright.domSnapshot());
await tab.playwright.getByLabel("Draft", {exact: true}).fill("Hello");
await tab.playwright.getByRole("button", {name: "Add", exact: true}).click();
await nodeRepl.emitImage(await tab.screenshot({fullPage: false}));
```

Current `domSnapshot()` returns a labelled main-document ARIA snapshot, not the reference's expanded iframe DOM representation. Locators support string matchers, CSS without engine/frame chains, and selected options; unsupported options reject before browser dispatch. Navigation invalidates existing locator document tokens. Mutations pin a resolved element so a waiting locator cannot re-resolve into a replacement document. Fresh observation refreshes the tab's token; rebuild locators afterward.

MCP reset, cancellation and disconnect fence both providers and close this connection's owned browser. Replacement dispatch waits for cleanup confirmation; a failed close stays fenced for an explicit reset retry. Browser metadata lives in `structuredContent.browserCalls`/`browserPending`, separate from native receipts. These records describe calls, not independently verified application effects. Installed-browser attach, frames, dialogs, virtual clipboard, browser AX, coordinate input, live preview and authenticated host Stop remain unavailable.

Opt-in candidate-only browser lab:

```sh
node scripts/browser-acceptance.mjs --run --executable '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
```

This uses localhost fixtures and independent HTTP event observations through MCP. Reports preserve source snapshots and the original attempt; they do not establish reference parity. See [initial browser evidence](research/browser-isolated-acceptance.json). Browser contexts and temporary profiles belong to this provider; personal browser sessions remain outside its ownership.

Mutation receipts in MCP `structuredContent.nativeCalls` include only allowlisted route/effect/delivery fields, separately from requested delivery. Missing native evidence stays absent. Call completion is distinct from a confirmed application effect.

The complete extracted reference signatures and their evidence are in `research/native-contract.json`. `research/finding-ledger.json` separates observations from unresolved native questions. Proprietary reference artifacts and raw extracted code are excluded from Git and are not product dependencies.

## Acceptance

`npm test` runs isolated evaluator and mocked MCP/provider checks, including browser lifecycle/targeting fault tests. These are not native input, signing, TCC, or parity tests. `tests/NativeFixture.swift` provides a disposable two-window app with its own state oracle. `scripts/native-probe.mjs` reads `build/fixture-runtime.json` (or `--config PATH`) and is an explicit native observation probe and is not run by `npm test`.

`scripts/native-stop-acceptance.mjs --run` tests admitted `set_value` interruption and fresh-session recovery; `--operation paste`, `type_text`, `select_text`, `press_key` and `hotkey` select the corresponding Stop trial. `scripts/native-multi-client-acceptance.mjs --run` tests independent connections sharing the helper. Both operate only the disposable fixture and retain exact tested binary/source snapshots. EOF and termination signals await cleanup; unconfirmed cleanup produces a nonzero exit and a redacted stderr message.

The full existing candidate-only signed native batch is `python3 scripts/native-regression.py --run`. It requires stopped owned helper/fixture builds, acquires the comparison lock, runs sixteen stages sequentially, stops on the first failed stage and retains command/report/source identities. It launches and stops only the configured helper/disposable fixture. This is a regression batch, not a paired reference cohort.

The delayed-effect comparison tools are `scripts/delayed-discovery.mjs`, `scripts/delayed-reference-watch.mjs`, `scripts/delayed-trial-validation.mjs` and `scripts/delayed-capture-check.py`. They use signed disposable fixtures, cooperative run/command ownership, frozen producers, original reference receipts, bounded strict observation and independent visual-marker capture checks. Timing/schema/clock failures invalidate evidence; target counters distinguish returned calls from application effects. `scripts/summarize-delayed-discovery.py` freezes a completed foreground value-effect discovery pair. These tools remain research tooling; a successful pair does not promote a compatibility stage. Reference tool calls still come from the live reference agent, and helper launch/Stop remains explicitly owned by the coordinator operator.

See `notes.md` for pending work and `research/acceptance.json` for measured results and gaps. No main Mac Voice Companion source is modified by this repository.

## Recovery and diagnostics

The signed native helper now publishes eleven typed identity fields independently of display labels. Recovery remains limited to eligible indexed buttons after the exact invalid-role refusal that proves no input was sent. It requires a complete same-window collection, matching typed fields, and identifier uniqueness across all collected rows, including rows hidden by presentation filtering. It dispatches once with the displayed current token. Missing metadata, ambiguity and uncertain replies refuse recovery. This conservative policy does not reproduce the reference's full notification and transformed-value rules.

Each stdio connection writes a private bounded journal under `<COMPANION_CUA_HOME>/diagnostics`. It records correlation, build fingerprints, native request steps, delivery/effect receipts, recovery decisions, revocation, cleanup and capture health. It excludes evaluated code, arguments, raw errors, AX text, clipboard content and images. Request admission and driver receipts do not independently prove application effects. Inspect without replay:

```sh
python3 scripts/diagnostics.py --directory "$COMPANION_CUA_HOME/diagnostics" summary
python3 scripts/diagnostics.py --directory "$COMPANION_CUA_HOME/diagnostics" inspect --run RUN_UUID
```

Summary counts correlated incidents, retaining underlying failure-event counts. Default retention is two 256 KiB files per run, a 256-event queue and four closed/dead runs. Live or unknown owners are preserved, so total storage can exceed that closed-run limit. Closed markers retain capture-health snapshots; writes remain best effort. Export a relevant run before retention removes it. Reset does not erase diagnostic history or replay actions.

[Recovery validation](research/native-refetch-recovery-validation.md) records eight paired discovery cases with equal observed effects, different error contracts and unresolved latency gaps. These results do not satisfy the repeated-trial compatibility gates.

## Native click profiling

[Click latency investigation](research/native-click-latency.md) records a measured redundant app-classification cost and its correction. Foreground indexed clicks now skip classification that cannot affect key-window priming; background protections remain. The candidate's synchronous window-observation policy remains a measured performance gap.

For an explicitly launched disposable-fixture helper, `COMPANION_CUA_PROFILE_CLICK=1` and `CUA_LOG=companion_click_profile=info` enable fixed-name duration events on daemon stderr. They are host launch settings. Profiling does not alter the closed public result contract and covers only successful indexed AX clicks. `scripts/profile-native-click.mjs --run --trials 9 --phase-log /absolute/owned/daemon.log` retains actual MCP receipts, phase samples and independent fixture counters; it never launches a helper or replays input. `scripts/summarize-click-profile.py` verifies frozen artifacts and comparable workloads before reporting distributions. Incomplete baseline setup exclusions require an explicit flag and remain visible in the report. These tools measure native execution, not agent reasoning or general compatibility.
