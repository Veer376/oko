# Computer Use P0/P1 verification checkpoint — 2 November 2026

## Scope and status

**Follow-up status:** P0 source-built/signed candidate now passes the complete 11-check suite on multiple controlled trials, plus independent native scrolling. Previously observed focus failures remain preserved as intermittent evidence; their trigger is not conclusively explained. **Do not promote the candidate over a live driver:** installed cutover and actual signed Companion GUI end-to-end acceptance (P1) remain blocked by another conversation's desktop CUA ownership. The earlier observations below are retained for auditability.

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

## Follow-up: controlled old/new comparison and cold-start verification

After the initial failed candidate trials, the native test was rerun with isolated driver processes and the **same fixture**:

- An exact signed-bundle copy of the previous installed driver passed all **11/11** checks. Evidence: `ComputerUse/research/evidence/upstream-repl/2026-11-02T11-38-38.466Z-22d29d37-c602-45c0-a6e7-cea008ab821e/report.json`.
- The source-built **signed candidate** subsequently passed **11/11** against that same fixture after the old driver's isolated daemon had exited. Evidence: `.../2026-11-02T11-40-57.735Z-ad05f567-0be7-43be-b635-803aec8d0292/report.json`.
- With a **newly launched fixture**, the same candidate passed **11/11**. Evidence: `.../2026-11-02T11-41-59.391Z-fe86950b-aabf-40e7-8f4c-0178352526e4/report.json`.
- After restarting **only the candidate's private daemon** and launching yet another fresh fixture, the candidate again passed **11/11**. Evidence: `.../2026-11-02T11-43-12.426Z-888fdbd6-5ef1-49bf-9636-b473db4062ed/report.json`.
- Independently grounded candidate scrolling succeeded against an AppKit NSScrollView: the fixture's own `scrollOffset` changed **0 → 100**. Log: `~/.local-system/scratch/2026-11-02/p0p1-signed-candidate/scroll-acceptance.log`.
- Candidate permissions reported Accessibility and Screen Recording granted; direct-capture status was a **historical** observation, not a new permission grant.

**Interpretation:** The candidate's native feature set and full fixture acceptance were demonstrated repeatedly, including clean launches and daemon restart. The initial sibling-focus timeouts are not a deterministic binary-specific regression; the exact triggering UI/ownership condition is still an open reliability question for subsequent diagnostics. Retain both failed and passing reports—do not silently retry or suppress failures in the acceptance runner.

**Next external gate:** a different conversation still owns Local System's CUA REPL. Wait for that owner to **voluntarily release** before modifying `/Applications/CuaDriverLocal.app`, changing the installed runtime profile, restarting `/Applications/Companion.app`, or driving its GUI. No installed signed app acceptance has been claimed.

## Subsequent implementation checkpoint — signed GUI verified before driver cutover

The blocker above proved to be the Local System HTTP **conversation-owner lease**, not an active backend action. The lease implementation had no idle expiry. The fix is committed separately in `/Users/aryaveer/Projects/chatgpt-local-system` as `ae8b9f2`: after ten minutes of inactivity, a new conversation can retire the old CUA session with an acknowledged close; pending work and failed cleanup still prevent takeover. Seven targeted tests passed. The existing Local System server has **not** been restarted to pick up that change.

A new independent, managed Computer Use connection succeeded and released its session cleanly. The actual installed signed `/Applications/Companion.app` UI was then exercised through its accessible menu and conversation composer against a disposable two-window AppKit fixture:

- Signed GUI → Codex → Computer Use → native button: window A count **0 → 1**, window B **0**.
- Signed GUI **Stop** was clicked during a subsequent active read-only request. The visible control returned to idle Send state, without changing either fixture counter.
- A fresh request **after Stop** successfully clicked A **1 → 2**, with B still **0**. This verifies signed-GUI post-Stop recovery, but does not establish instant preemption of a delivered native operation.

**Driver installation:** after the default daemon reported `{"count":0,"sessions":[]}`, its old PID 95495 exited via the driver's own `stop --expected-pid` command. The old signed bundle was preserved at `/Applications/.CuaDriverLocal-p1-previous.app` and separately at `~/.local-system/scratch/2026-11-02/p1-driver-preinstall-backup.app`. The previously built and signed pinned fork candidate was installed to `/Applications/CuaDriverLocal.app`; strict codesign verification passed, and executable SHA-256 now equals `90fb4c50beec61c4b44e5711cbc8b456804eb2c18cc8efe529a53a0856954d23`. `ComputerUse/scripts/install-upstream-runtime.py` updated the existing installed profile with the new executable digest; runtime release remained `9ec89336e43cadc71558`. The replacement default driver daemon started successfully at PID 38379; its **live JSON permissions readout** confirmed `accessibility:true`, `screen_recording:true` and correct `com.trycua.driver.local` attribution. Direct capture was marked `not_checked` in that readout; its prior verification remains historical.

**Historical gate, subsequently completed below:** repeat GUI → Codex → native fixture action, GUI Stop, and recovery **with the newly installed signed driver**, then verify the backend/driver identity and independent fixture readback. The signed Companion UI process was not forcibly restarted during this checkpoint.

## Final post-install signed-GUI acceptance

The real installed signed `/Applications/Companion.app` was exercised **again after the fork driver installation** using its visible composer and Send control. The request instructed Codex's Computer Use integration to click exactly once in disposable native fixture window A. The independent fixture oracle recorded **A: 2 → 3 clicks**, with sibling **B: 0** throughout. The GUI transitioned from Stop during execution back to idle Send afterward. The new Companion-owned backend process PID **40563** launched a native MCP driver child PID **40574** from `/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local`. The installed executable and installed runtime profile matched SHA-256 `90fb4c50beec61c4b44e5711cbc8b456804eb2c18cc8efe529a53a0856954d23`; the actual driver permission status reported Accessibility and Screen Recording both granted. The daemon subsequently reported `{"count":0,"sessions":[]}`.

**Additional post-cutover Stop/recovery verification:** On the new installed driver, a separate signed GUI request was started, the primary action visibly read **Stop**, and clicking it returned the control to **Send message** (disabled when the composer was empty). A fresh post-Stop GUI request then clicked window A once more: independent fixture oracle counts were **A: 3 → 4**, **B: 0**. After the recovered request finished, the real GUI primary action returned to **Send message**, and `cua-driver-local sessions --json` showed `{"count":0,"sessions":[]}`. This verifies actual post-install GUI Stop and fresh-request recovery as well as native action isolation.

**P0/P1 required integration acceptance complete:** pinned signed native suite/scroll, signed GUI end-to-end before and after driver cutover, signed GUI Stop and fresh-request recovery both before and after cutover, backend/driver process identity, TCC permissions, and independent fixture readback. Historical intermittent focus failures and direct-capture live re-verification remain separate diagnostic follow-ups, not silently marked resolved. The Local System idle-lease fix is committed but will not be loaded by its existing server process until its next safe restart.
