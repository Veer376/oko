# Multiple connections, one controller

Compatible MCP clients can remain connected to the same installed helper. Connection registration alone confers no desktop control. The first `js` cell acquires an exclusive controller lease; successful completion of a cell retains it so app/tab bindings and subsequent actions cannot interleave with another client's workflow. `get_status` remains available without acquiring control and reports request activity separately from controller ownership.

## Retirement and transfer

- Companion's trusted host channel ends the controller session on turn completion, Stop, expiry or disconnect. Host authority remains private to that host; another connected client cannot stop or inherit its turn.
- Standalone MCP callers use `release_control` when finished. It waits for native and browser retirement, clears bindings and module roots, then releases desktop ownership while leaving the transport connected.
- `js_reset` also releases controller ownership after cleanup and clears bindings, while preserving registered module roots. The standalone compatibility `turn_ended` notification now retires idle as well as active control; its labels convey no host authority.
- A standalone controller with no pending cell expires after 60 seconds of inactivity. Retirement clears its bindings and permits transfer only after cleanup. Status polling does not renew this deadline. Pending calls are governed by their existing execution deadlines; the idle timer does not interrupt them.
- Contention returns a bounded `desktop_owner`/PID busy refusal. Requests are neither queued nor replayed. A new session uses fresh observations; bindings from a released session are gone.

## Bootstrap and renewal

Connection markers advertise `controlProtocol: 2`. Healthy helper startup is observational and can occur while another controller holds the desktop lease. An expired helper can accept idle connections; execution still requires readiness and renewal under exclusive control. Renewal requires zero native sessions and unresolved cleanup and preserves existing authorization and permission checks. Native identities are forgotten after confirmed session retirement so an idle peer can safely use a helper renewed by another controller.

Legacy, malformed or dead connection records remain fenced. A rollout must disconnect all old transports normally before changing the installed release; old processes cannot be adopted by attaching to their PIDs or stdio. Same-boot crash fences are retained; PID disappearance alone does not establish cleanup. Installation continues to refuse any connected/unresolved reservation.

## Validation

Run `npm test` and `python3 -B -m unittest discover -s tests -p 'test_*.py'`. Multi-controller tests cover between-cell contention, isolated Stop/reset/disconnect, browser cleanup barriers and retry, idle expiry, pending-call protection, module/binding reset and native identity reuse. Bootstrap tests cover compatible peers, connecting during active control, renewal, scope mismatch, legacy clients and uncertain crashes.

`scripts/multi-client-control-acceptance.mjs /private/tmp/<disposable-install>/installed/connection.json` runs separate host-controlled and standalone clients against the existing signed helper in disposable homes. It performs ten exploratory and thirty frozen-build handoff/Stop/native-session trials, renewal with an idle peer, the production idle deadline and isolated crash fences. It sends no application input and does not attach browser tabs. These checks do not establish browser-effect correctness or actual Companion GUI Force Stop acceptance.

## Rollout — 26 October 2026

Installed release `5b19125a40e8111d47db` matches the frozen signed candidate. All 28,127 release inventory hashes were verified. The identified legacy ChatGPT MCP server (PID 35477 at migration) was normally terminated under shared maintenance admission after zero native sessions/unresolved cleanup were observed. It removed its own connection marker; no record was manually deleted. Previous profile/bootstrap and skill are retained in a private checkpoint. Helper binary/signature, TCC, saved native scope and browser configuration references were preserved. Companion and ChatGPT applications were not restarted for this backend rollout.

Final verification: **246 Node tests**, **110 Python tests**, **418 Companion integration tests**, and **27 final focused bridge tests** passed. Signed acceptance passed **10 exploratory + 30 final** two-client handoff/Stop/native-session trials, connecting while another controller owns the desktop, helper renewal with an idle peer, the production 60-second idle expiry, and isolated idle/active crash fencing. Final disposable helpers retired with native cleanup proof. Two additional rounds through the actual installed runtime passed the reported browser-list snippet, between-cell contention, trusted-host Stop transfer and fresh bindings; native sessions/unresolved cleanup were zero afterward.

For the 40 signed trials, host Stop acknowledgement measured median **2.22 ms**, p95 **3.73 ms**. The complete scripted handoff scenario measured median **1,256.69 ms**, p95 **1,605.31 ms**, including native inventory and fresh-session calls. These are local lab timings, not reference comparisons or end-to-end agent performance.

The initial idle test expected ordinary output after the helper's deliberately short policy also expired. Its retained failure correctly returned `native_context_reset` without evaluating code. The harness now expects renewal before fresh observation. An interrupted rerun is retained as incomplete; its orphan disposable helper was explicitly retired after zero-session proof. A later frozen-build run completed every declared scenario. Evidence and logs are retained locally under `research/evidence/multi-client-control-2026-10-26/` and excluded from source commits.

Actual Companion GUI Force Stop, browser-tab effects and concurrent targeting of separate applications are not established by these checks. Only one controller acts at a time. Same-boot crashed/uncertain owners continue to require investigation; this change adds no takeover or PID-based cleanup. The accompanying Companion source improves legacy-client and foreign-controller guidance; that wording awaits a future app build, while this runtime behavior is already installed.
