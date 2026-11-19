# Companion client ownership diagnosis — 25 October 2026

Historical status on 25 October: diagnosis/reproductions complete, with production unchanged. Superseded by the [26 October single-client repair](COMPANION_OWNERSHIP_REPAIR_2026-10-26.md): the backend fixes are installed, and Companion source is updated/tested. The broader coordinated multi-client proposal below was not adopted.

## Actual owner and current condition

The registered connection is MCP server PID **10488**, whose parent is PID **8744**, ChatGPT's bundled Codex CLI, under ChatGPT PID **8664**. It started on 24 October at approximately 15:13 IST. This identifies the owning application/process, not a human actively controlling the computer. The connection registry contains PID, release and boot identity; it does not identify a specific chat, turn or client activity state. Attribution to a particular chat is unavailable from these records.

The live MCP status reports standalone mode, desktop `busy: false`, `ownedByConnection: false`, cleanup confirmed. Helper PID **9066** reports `absolute_expired`, **zero native sessions** and **zero unresolved cleanup**. The registered MCP process's activity journal has zero evaluator-event bytes. These observations establish no current desktop owner or native session; they do not imply that every open MCP connection has closed.

There is one live same-boot connection reservation, `10488.json`. This is a transport-lifetime reservation, created at startup and removed after confirmed server shutdown. It is not an active-cell lock. The current evidence supports an idle registered client, rather than an abandoned active native session. The process is alive; the reservation is not an orphaned file in this instance.

Installed release: `70d89a8261b4fe78b2e3`. Its complete inventory verifies, and the tested server/runtime/desktop-lease/readiness JavaScript matches the installed files. All observations are content-free: no tab contents, credentials, clipboard or captured screen data were collected.

## Exact causal path

1. Companion starts another installed MCP connection before evaluating the submitted JavaScript.
2. Bootstrap sees the owned helper, checks its identity and observes expired authorization.
3. Renewal requires `quiescent()`, in `/Users/aryaveer/Projects/companion-computer-use/scripts/installed-bootstrap.py:193`.
4. That function rejects **any foreign connection reservation before it queries native session inventory**. It has no distinction between an idle connection and active work.
5. The existing ChatGPT MCP reservation triggers `competing_client`, readiness, delivery `not_dispatched`, recovery `wait_for_owner`. The submitted JavaScript never reaches evaluation.

Invoking that exact predicate against the current state reproduced the specific refusal: “Retire all connected MCP clients before renewing the helper.” The original reported correlation record was not independently located; this reproduces the current causal blocker rather than recovering unavailable historical exception detail.

The previous explanation that another client was “using” computer control was too broad. Open connection, host turn authority, active JavaScript cell and native session are distinct lifetimes. Multiple open connections already coexist while helper authority is valid. The defect is especially visible at renewal because transport lifetime is used as a proxy for outstanding work.

Even browser enumeration is affected: bootstrap performs native readiness before MCP startup, and every `js` request performs native readiness before evaluation. `cua.listBrowsers()` only returns configured descriptors, yet this unrelated helper expiry can prevent it from running. It also does not prove extension connectivity or expose a browser's tabs automatically.

## Three lifecycle scenarios, reproduced

Two independent runs used a separate signed helper, a private temporary home/lock and an ordinary eight-second idle test policy. The production helper, records, grants and policy were preserved. Cells wrote sentinels or waited; none dispatched input to applications or connected to browser tabs.

| Case | Observed behavior | Interpretation |
| --- | --- | --- |
| Idle live clients | With valid authority, both connected clients execute sequential cells and release the desktop lock. After expiry, both refuse renewal even with zero native sessions, zero unresolved cleanup and a free desktop lock. | Confirmed overly broad renewal exclusion; this matches the current production blocker. |
| Active cell / pending work | Client B is refused while A holds a cell. Host Stop retires A, then B succeeds. A controlled native provider additionally proves Stop waits for a deliberately held native reply and an unrelated client's close cannot release A's ownership. | Cross-client input serialization and pending-reply cleanup are protected in these cases. A bounded waiting/queue policy is a design choice; simultaneous foreground input is not required for multiple-client support. |
| Disconnected or crashed client | Normal disconnection removes its reservation, lets the remaining client renew, returns `native_context_reset` without replay and accepts a fresh cell. An idle process killed in the isolated lab leaves a same-boot reservation. Another client works before expiry but renewal is blocked after expiry despite zero native sessions/cleanup. | Normal close works; same-boot crash recovery is deliberately conservative but lacks enough state to distinguish provably idle ownership from uncertain work. PID absence alone is insufficient. |

A further six existing Python regression tests passed for healthy reuse, foreign/unproven crash reservations, incomplete native retirement, same-boot PID uncertainty, previous-boot recovery and bootstrap refusal cleanup. These are focused regressions, not a new full-suite or general application acceptance claim.

## Additional confirmed ownership defect

`/Users/aryaveer/Projects/companion-computer-use/src/server.ts:55` enters a shared `finally` block even when the request's `desktopLease.acquire()` failed. At line 69, cleanup calls `release()` on the **connection's shared lease object**, without evidence that this particular request acquired it.

Reproduction, both with controlled MCP/native replies and actual signed-helper MCP:

1. First call on connection A acquires desktop admission and suspends in JavaScript.
2. A second call on the same connection fails admission with `competing_client`.
3. Its `finally` sees no pending native reply and releases A's shared desktop lease.
4. The first call is still evaluating, but a different connection B is now admitted.

This breaks exclusive ownership of executing cells. The probes did not send overlapping physical input; they prove that the admission barrier permits it. When a native reply is pending, `runtime.settle()` waits and changes the timing; that narrower case does not disprove the suspended-JavaScript case. The server's shared `preparation` variable is also overwritten by overlapping requests, so its admission/Stop ownership needs review as part of the same correction; that additional Stop race has not been independently reproduced.

Priority: correct request-level ownership before relaxing renewal restrictions. A rejected request must never retire or release a different request's resources.

## Why simply ignoring reservations is insufficient

Other connections can retain native SDK state, exact session labels and a daemon-PID binding while not currently executing a cell. Replacing the shared helper without coordinating those connections can leave stale handles or unretired native/browser resources. `DaemonSocketDriverClient` explicitly refuses a changed daemon PID; only the connection that performs renewal currently resets its native identity. These are source-derived constraints, not additional reproduced application failures.

Previous-boot recovery remains a separate, implemented contract: an actual boot transition supplies stronger proof than a dead same-boot PID. This investigation does not justify weakening that proof or removing current-boot cleanup fences.

## Proposed correction order

1. **Request ownership first.** Serialize admission within each connection or issue request-scoped ownership handles with exact release identity. Stop/reset/shutdown must join the owning admission and cleanup. Refused overlapping requests cannot clear a predecessor's ownership or replace its tracked preparation. Regression cases include waiting JavaScript, pending native replies, reset, cancellation and concurrent host Stop.
2. **Separate connection presence from work ownership.** Record a stable connection identity, display label, process/boot identity and explicit lifecycle state. Expose sanitized owner/wait-reason metadata, without capability tokens or captured content. Keep connection registration from acting as indefinite exclusive access.
3. **Coordinate renewal across live clients.** With new input fenced, drain or obtain exact retirement acknowledgement for affected native state, verify native quiescence, renew once, and invalidate every affected client's old native bindings/daemon identity. A fresh observation follows; no submitted cell or uncertain input is replayed. Saved scope, revocation, permission and policy checks stay authoritative. Idle transports may remain connected.
4. **Recover crashed owners from proof.** Distinguish an owner recorded as provably resource-free from one that may have dispatched work. Use native session/pending/cleanup proof and any required browser/host acknowledgements. A missing PID or zero unrelated counters cannot stand in for exact retirement. Retain unresolved ownership with a specific diagnostic.
5. **Choose admission behavior and subsystem scope.** Permit multiple idle clients; serialize overlapping shared desktop input with either a bounded wait or a truthful busy result. Evaluate native readiness at the native boundary so static browser inventory is not coupled to native lease expiry. Parallel independent browser tabs, if desired, require separate target/resource arbitration and acceptance.

Acceptance should cover the three scenarios above before/after expiry, stale helper identity, cancellation/Stop/reset, dead owners with and without admitted work, permission/revocation/scope changes and reconnect. Failure replies must identify active work, idle renewal coordination and unresolved cleanup separately. Final acceptance needs actual Companion plus the other client; private transport trials alone do not establish the installed GUI workflow.

## Evidence and limits

Evidence directory: `evaluations/evidence/computer-use-client-ownership-2026-10-25/`.

- `production-owner-snapshot.json`: process ancestry, installed identity, native inventory and exact refusal predicate.
- `signed-client-lifecycle-1.json` and `signed-client-lifecycle-2.json`: two completed signed-helper/real-MCP runs, both with confirmed retirement of their private helpers. The second also reproduces the overlapping-request ownership defect.
- `controlled-mcp-probe.json`: valid idle coexistence, active native-reply/Stop isolation and the request ownership defect with a controlled provider.
- Corresponding `.mjs` runners preserve the reproduction method. They are diagnostic, opt-in tools; they use explicit local paths and temporary homes.
- `focused-regressions.json`: six focused regression results.
- `invalid-probe-trial.json`: the first harness waited for an overlapping refusal while deliberately withholding the native reply it needed to settle. It timed out and is not counted as a product failure or acceptance pass. The corrected scheduling separates suspended-JavaScript and pending-native cases.

This is bounded coverage, not every OS timing or crash combination. The actual reported current client is idle; a real crash during physical input was not induced. Browser resource retirement and concurrent browser-tab effects were not exercised. The production ChatGPT connection and helper were neither killed nor disconnected, and no ownership files were removed. Only test-created processes/helpers were retired. Product code changes and installed rollout await the agreed implementation plan.
