# Companion JS startup incident — 23 October 2026

Boot-state repair was fixed and deployed on 23 October in runtime `70d89a8261b4fe78b2e3`. It is retained in current runtime `b7b5fbe5643501c15454`; see the [26 October ownership repair](COMPANION_OWNERSHIP_REPAIR_2026-10-26.md). The signed helper identity was preserved.

## Observed failure

The latest `companion_js` call returned `bootstrap_failure`, phase `bootstrap`, delivery `not_dispatched`, cleanup `not_required`, recovery `repair_configuration`. Correlation: `d03d85b7-5424-435f-afae-d63a321e12e0`. The call began at 15:58:16 UTC (21:28:16 IST) and returned after approximately 3.0 seconds. The requested JavaScript was not evaluated; no native/browser action from that call was dispatched.

The exact response is retained at line 74 of the Companion rollout for thread `01a1692f-db77-7380-91d4-63731642177a`, under the app's Codex sessions directory. Only the relevant tool record was used for diagnosis.

## Evidence at diagnosis

- Installed release: `dc80b091c3ff306308dd`. All 28,127 profile-listed runtime files match their recorded hashes; helper binary matches its expected digest. The existing helper's signature verifies successfully outside the diagnostic sandbox.
- Saved helper receipt refers to PID 69537; retained MCP connection reservation refers to PID 80539. Neither process is running.
- `personal/driver.sock` remains on disk with modification time 21 October, 02:27 IST. A read-only `metadata` connection to it fails with `ConnectionRefusedError`, errno 61.
- The current Mac boot began on 22 October, 13:40:45 IST (08:10:45 UTC), after those helper/connection records were created. These records survived a reboot; the processes did not.
- The retained connection marker lacks a boot-session identity. Existing cleanup diagnostics include an older unconfirmed retirement; this is separate historical evidence, not proof that any input from the failed current call was delivered.

## Causal mechanism

In the installed bootstrap, `launch()` tests whether `driver.sock` exists. Because the stale socket exists, it takes the existing-helper path and calls `exchange(..., metadata)` before considering a new helper launch. `exchange()` does not classify connection-refused OS errors. `report()` maps every exception other than `BootstrapFailure` to generic `bootstrap_failure`; a bounded offline invocation confirmed that exact mapping for `ConnectionRefusedError`.

This explains a present reproducible startup blocker and strongly supports stale post-reboot state as the cause of the recorded error. The original underlying exception was deliberately omitted from the historical startup report, so its exact class at that moment cannot be independently recovered from that response alone.

The diagnostic sandbox initially caused `codesign` to report `CSSMERR_TP_NOT_TRUSTED`. Outside the sandbox, signature verification passed. That sandbox artifact is not evidence of an installed signing defect.

## Implemented correction

The backend bootstrap classifies refused/unavailable endpoints, malformed acknowledgements and early EOF as `transport_failure`, delivery `not_dispatched`, cleanup `unconfirmed`, recovery `inspect_native_retirement`. It sends the bounded error envelope over Companion's inherited host channel and stderr without exception strings, payloads or credentials. Missing/malformed private configuration and helper verification failures also have explicit categories.

New helper receipts, MCP connection reservations and desktop ownership records carry the kernel boot-session UUID. Bootstrap obtains the UUID and boot time from macOS. Recovery requires unchanged owned record types, both filesystem modification/change timestamps before the boot boundary, and a different boot UUID where one exists. Legacy records use the conservative timestamp migration rule. A listening endpoint or uncertain probe blocks recovery. Dead PIDs alone never clear current-boot ownership; mixed/current records and malformed evidence remain fenced. Changed records are rejected before archival. Recovery never replays JavaScript or input.

A kernel-owned file lock serializes installation/bootstrap recovery; desktop admission also fences runtime cells. It releases on process death without treating an abandoned desktop owner as cleanup proof. Old records are moved into a private evidence archive, not deleted. Renewal verifies the exact parent admission token, PID and current boot. The installer uses these same ownership/recovery boundaries and preserves existing Chrome configuration.

The actual stale `driver.sock`, `driver.pid`, `launch.json` and `connections` directory were archived under the private `boot-recovery-3ab82a97-6827-4566-a89e-b04d692ed1c9` checkpoint. The old profile/bootstrap and immutable release were retained. The helper executable/hash, app scope, Chrome paths/token reference and macOS grants were preserved. A new approved helper was started; no user/reference application was restarted and no TCC settings were altered.

The fix belongs to `/Users/aryaveer/Projects/companion-computer-use`: `scripts/installed-bootstrap.py`, `scripts/install-runtime.py`, `src/desktop-lease.ts` and its `src/server.ts` wiring. Companion already uses the stable installed bootstrap, so this repair requires no Swift/app rebuild.

## Verification

- Full backend Node suite: **221 passed**, no failures/skips. Full Python suite: **98 passed**.
- Disposable real Unix-socket checks cover connection refusal, a listening endpoint with old records and early EOF. Recovery coverage includes legacy and UUID-stamped previous boots, same/mixed boot refusal, preserved mtime with current ctime, malformed/foreign records, cancellation, interrupted archival, exact delegated renewal, process-death lock release and installer refusal/failure cleanup. Synthetic boot boundaries test a reboot transition; no additional Mac reboot was performed.
- Installed readiness: ready, Accessibility and Screen Recording granted. All **28,127** release files match the profile inventory; stable and immutable bootstraps match; current helper receipt matches the actual kernel boot UUID.
- Real installed MCP plus inherited host channel: **two rounds** passed the exact reported `cua.listBrowsers()` snippet, host Stop during a pending wait without late output, fresh-turn binding reset, reconnect, helper reuse and graceful shutdown. The snippet returned one configured browser. Final native sessions, unresolved cleanup and connection markers were zero; desktop admission released.
- One initial smoke trial was invalid because its parser concatenated two separately valid text outputs. `listBrowsers()` emits by default and the submitted explicit `nodeRepl.write` emits it again. The trial is retained separately; the corrected parser validates both outputs. It is not counted as a product regression or an acceptance pass.

Evidence is retained in `/Users/aryaveer/Projects/companion-computer-use/research/evidence/startup-repair-2026-10-23/`, including deployment metadata, successful MCP trace summary, invalid trial and complete test logs.

This proves startup/recovery through the installed transport. It does not establish browser-extension connectivity, existing-tab control, GUI Reconnect/Force Stop acceptance or broader native/reference parity. Existing deferred work remains separate. A fresh Companion request uses the repaired installed launcher; the failed cell was not automatically replayed.
