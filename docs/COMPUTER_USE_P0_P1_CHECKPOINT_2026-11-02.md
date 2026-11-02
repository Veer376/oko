# Computer Use P0/P1 verification checkpoint — 2 November 2026

## Scope and status

P0 **partially verified; do not promote the candidate**. P1 **Swift host bridge verified; signed Companion GUI not accepted**. This record is an evidence handoff to the diagnostics/evaluation workstream, not a claim that all desktop acceptance gates passed.

## Provenance and deployment

- Canonical driver fork: `https://github.com/Veer376/cua` at immutable commit `dc65afd44fc35b7ae70c390aaedac2df04de5791`, published on `companion/driver-baseline`.
- Pinned, clean checkout: `ComputerUse/vendor/veer376-cua`. Built with Rust/Cargo `1.99.1` using `--locked --release -p cua-driver`.
- Raw compiled binary SHA-256: `bdf65220de281e715b6c31d7a132e4176bf76fbc20a9b67708907107a7f262aa`, recorded in ignored `ComputerUse/build/native/manifest.json`. Manifest generation was fixed for the Mac's Python 3.9.
- Isolated signed candidate: `~/.local-system/scratch/2026-11-02/p0p1-signed-candidate/CuaDriverLocal.app`; signed executable SHA-256: `90fb4c50beec61c4b44e5711cbc8b456804eb2c18cc8efe529a53a0856954d23`. The signature passes strict verification and has the **same designated signing requirement** as `/Applications/CuaDriverLocal.app` (bundle `com.trycua.driver.local`, team `ZR8V3P2QB6`). Signing changes the executable hash, so compare raw and signed hashes separately.
- The **installed signed driver was not overwritten**; its current executable SHA-256 remains `07999e1610cd64ca922a10bd492392db906e96c42aa89a99bfb49e489db5b205`. The installed runtime profile remains `9ec89336e43cadc71558`, pointing to the installed local driver and preserving the previous checkpoints.
- The Rust release build succeeded but emitted a nonfatal stripping warning: `rust-objcopy` could not load its `libLLVM.dylib`. The compiled executable itself advertises the required native tools and was signed/tested in an isolated candidate bundle.

## Independent acceptance evidence

| Verification | Result | Scope / limitations |
| --- | --- | --- |
| Pinned source checkout and native build | PASS | Exact fork commit; build manifest includes full source and executable hash |
| Installed signed local driver | PASS: 11 scenarios | Persistent cells, exact-window clicks, sibling isolation, background window targeting, Unicode `setValue`, **`select_text` with exact UTF-16 oracle range**, keyboard shortcut/typing/caret, native AX/screenshots, unsupported-action refusal, Stop/drain, fresh-run and MCP reconnect without replay. Report: `ComputerUse/research/evidence/upstream-repl/2026-11-02T11-05-31.274Z-208a98e6-bd98-4bf2-9d04-a652457ef6be/report.json`. |
| Installed signed driver scroll | PASS | Independent disposable AppKit scroll oracle: `scrollOffset` changed **0 to 100** after one grounded native `scroll` request. `~/.local-system/scratch/2026-11-02/p0p1-scroll-eval2.log`. |
| New source-built and signed candidate | PARTIAL | Ten scenarios passed in a scoped trial **excluding the sibling-key focus transition**, including `select_text`, Unicode typing, Stop/recovery, screenshot and no replay. Report: `ComputerUse/research/evidence/upstream-repl/2026-11-02T11-15-29.393Z-4e1c86b3-1d67-45c6-9686-9e85c6777a4c/report.json`. |
| New signed candidate complete acceptance | FAIL | Repeatedly timed out after five verified clicks when the fixture attempted to make sibling window B key. This happened even with a freshly launched fixture whose pre-action self-test successfully focused B. Preserve original failure reports: `.../2026-11-02T11-14-24.215Z-6f7bdae5-abd5-4df8-8df7-7fc07c321737/report.json` and prior trials. **Do not claim a proven driver defect solely from this result**; duplicate signed bundle identity/Focus/TCC/LaunchServices and cross-daemon behavior remain to be isolated. |
| Production Swift `ComputerUseBridge` against installed signed local driver | PASS, limited | `scripts/test-upstream-native.sh`: three tests executed, **one executable smoke passed, two intentionally skipped**. The smoke verifies actual bridge Stop, obsolete-run fencing and recovery. |
| Production Swift `ComputerUseBridge` against signed candidate and private socket | PASS, limited | Same runner: three tests executed, **one smoke passed, two skipped**, zero failures. Host tests do not establish live signed GUI behavior. Log: `~/.local-system/scratch/2026-11-02/p0p1-signed-candidate/candidate-swift-bridge.log`. |
| Computer Use backend quality gate | PASS | `npm run check`: 142 Node tests, 15 Python tests, zero failures; log `~/.local-system/scratch/2026-11-02/p0p1-backend-final-check.log`. |

## P1 signed-application acceptance blocker

The installed `/Applications/Companion.app` remains signed (`dev.macvoicecompanion.prototype`, team `ZR8V3P2QB6`) and its active process was **not restarted**. Its user-facing Codex → CUA workflow and actual GUI Stop button have **not** been tested against the newly compiled candidate.

The connected Local System `cua_repl` refused desktop access: **“Another conversation owns this CUA REPL session.”** The pre-existing Node runtime client (PID `10419` during the inspection) was preserved. No desktop ownership was stolen, no other client was killed, and no macOS permission grant was reset. Do not force the app restart or native driver replacement while that owner or another in-flight operation remains active.

## Follow-up before declaring P0 and P1 done

1. Isolate the new candidate's background/sibling key-window transition with the same fixture and one daemon at a time, compare Driver receipts and AppKit foreground/focus state, and correct it in **`Veer376/cua`** if reproducibly a fork defect. Update and rebuild the source pin after a reviewed fix.
2. When all current desktop owners explicitly release, safely replace the **installed** driver with the certified signed build, preserving the same macOS signing requirement and recording old/new binary hashes. Recheck TCC without silently granting permissions. Keep rollback available.
3. Restart/relaunch the actual signed Companion in a controlled window and run a disposable real Codex → Computer Use → native fixture request, plus GUI Stop mid-operation, stale-run rejection, reconnection, wrong-window isolation and crash/restart recovery. Independently observe fixture state. Record every skipped, failed and inconclusive case.
4. Once all signed-app acceptance gates pass, resume diagnostics: end-to-end correlation, independently verified 10–15 workflow baselines, failure taxonomy, p50/p95 and evidence coverage. Do not promote partial native or XCTest successes to whole-app task success.

The `ComputerUse/scripts/upstream-native-acceptance.mjs` runner now includes the fork `select_text` oracle assertion. Tests and executable defaults now point to `CuaDriverLocal.app`, never the upstream official binary. Other agents' screenshot and observability work was not staged in this checkpoint.
