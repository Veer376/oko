# Companion Computer Use

Independent native macOS computer-use MCP implementation built on pinned MIT-licensed OpenSky sources. It exposes a persistent JavaScript evaluator and a native `cua` API. Browser DOM/tab APIs and live preview are deferred. This is development software; complete Codex parity and Companion integration are not established.

Project history, implemented/deferred capabilities and copyable delegation tasks: [HANDOFF.md](HANDOFF.md).

## Reference comparison

The [reference architecture](research/reference-architecture.md), [compatibility matrix](research/compatibility-matrix.json) and [experiment catalog](research/reference-experiments.json) govern reconstruction. Frozen shipped artifacts establish static identity; existing candidate-only passes do not establish reference parity. The [Chrome connection investigation](research/browser-connection-status.json) records a user-reported installed extension with working side chat but no Chrome backend advertised to this chat. Native and browser acceptance remain separate gates.

## Components

```
MCP client → stdio MCP server → supervised JS worker
                              ↓ validated native RPC
                  per-client OpenSky SDK state
                              ↓ explicit local socket
               signed Companion Computer Use.app
                              ↓ AX / native input / capture
                         target application
```

The parent process owns helper configuration. Evaluated JS has a JSON bridge, native facade, timers, a read-only monotonic `performance.now()` clock, and explicitly registered ESM package roots. Other Performance APIs are unavailable. A separate process is the termination boundary. Node VM capability reduction is not an OS sandbox for hostile JavaScript. MCP clients must be trusted local operators.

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

MCP tools are `js`, `js_reset`, `js_add_node_module_dir`, and `turn_ended`. Example JS:

```js
let app = await cua.getApp("dev.macvoicecompanion.computeruse.fixture");
await app.getAXStateAndScreenshot();
// Use current observation indices for actions.
```

Mutation receipts in MCP `structuredContent.nativeCalls` include only allowlisted route/effect/delivery fields, separately from requested delivery. Missing native evidence stays absent. Call completion is distinct from a confirmed application effect.

The complete extracted reference signatures and their evidence are in `research/native-contract.json`. `research/finding-ledger.json` separates observations from unresolved native questions. Proprietary reference artifacts and raw extracted code are excluded from Git and are not product dependencies.

## Acceptance

`npm test` runs isolated evaluator and mocked MCP/provider checks. These are not native input, signing, TCC, or parity tests. `tests/NativeFixture.swift` provides a disposable two-window app with its own state oracle. `scripts/native-probe.mjs` reads `build/fixture-runtime.json` (or `--config PATH`) and is an explicit native observation probe and is not run by `npm test`.

`scripts/native-stop-acceptance.mjs --run` tests admitted `set_value` interruption and fresh-session recovery; `--operation paste`, `type_text`, `select_text`, `press_key` and `hotkey` select the corresponding Stop trial. `scripts/native-multi-client-acceptance.mjs --run` tests independent connections sharing the helper. Both operate only the disposable fixture and retain exact tested binary/source snapshots. EOF and termination signals await cleanup; unconfirmed cleanup produces a nonzero exit and a redacted stderr message.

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
