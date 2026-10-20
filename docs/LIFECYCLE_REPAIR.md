# Expiry, cleanup and recovery repair — 2026-10-20

Status: implemented and tested in a staged signed helper/runtime pair. Personal installation has **not** been replaced because its legacy cleanup evidence is incomplete.

## Ownership and behavior

The saved selected-app list is durable approval. The helper's ordinary manifest still expires after four hours or thirty minutes idle. Companion turn authority remains ten minutes. Chrome is added to the saved native scope without removing the fixture; browser extension/profile repair remains deferred.

`authorization_status` now advertises `companion_lifecycle_version: 2`, evaluates lifetime without refreshing idle authority, identifies its serving PID/policy, reports revocation and exposes non-prompting helper TCC preflight. Bootstrap checks native domain-separated manifest identity separately from the raw policy-file hash. An expired `check_permissions` action is not evidence of missing TCC.

Renewal holds desktop admission, validates the owned helper, checks reservations and unfinished native cleanup, atomically closes native admission with `retire_if_quiescent`, receives retirement proof, then stops the exact helper PID and starts a replacement with the same saved scope. No renewal occurs for denial, revocation, malformed policy, missing TCC or a competing/unresolved owner. A persistent connection drains its exact native session, clears the evaluator and refuses the submitted cell as `native_context_reset`; that cell is not evaluated or replayed. New connections renew before evaluation. Native PID binding resets only after confirmed retirement.

Exact explicit `end_session` retains public schema validation, runtime namespacing and owner checks while bypassing expired action authority. It cannot create sessions or dispatch ordinary input. Completed cleanup retains lightweight completion evidence while releasing callback captures; missing initialization, pending hooks and failed hooks remain distinct. Native retirement refuses while ordinary SDK calls or sessions remain live.

Stop during admission joins the pending begin receipt and retires that exact lease. A lost begin acknowledgement stays fenced even after a zero process exit.

Companion keeps the control lane and exact lease after a cleanup refusal, joins concurrent attempts, and permits a new serialized attempt after a completed failure. It closes the connection only after confirmed retirement. Lost channels report the need for native retirement evidence; a vanished PID does not remove the fence. Ordinary chat can retire independently of an older fenced native owner.

MCP `structuredContent.error`, dynamic-tool output and Companion error presentation carry `code`, `phase`, `delivery`, `cleanup`, `recovery` and `correlationID`. Validated native pre-dispatch refusals stay certain; earlier successful mutations in the same request remain reported as dispatched. Bootstrap sends typed failure over the inherited host channel before MCP readiness. Ordinary diagnostics retain bounded error categories and local identifiers, excluding code, captured content, clipboard payloads and tokens.

Shell remains unrestricted. These are managed-runtime guarantees, not enforcement over external scripts or hostile same-user software.

## Verification

- Reviewed pre-repair backend baseline: `eb460ae`. Exact vendor pins/diffs matched recorded patches; no private-key/token patterns were found in included source. Vendor checkouts remain intentionally patched at their pinned commits.
- Original failure reproduced with an ordinary two-second idle manifest in an isolated helper home: both `list_apps` and `end_session` refused after expiry. Trace: `research/evidence/lifecycle-repair-baseline/trace.json`.
- Node: 220 tests passed. Python: 66 tests passed. Native core: 1,070 passed, one existing ignored test. Companion automated integration: 265 passed; separate Swift-to-real-MCP smoke: one passed. Native daemon status contract: two passed. Signed Companion build succeeded in a separate derived-data folder.
- Signed helper/MCP acceptance: `research/evidence/lifecycle-repair/b124d6a7-47cb-4f69-898c-8c0070078469/report.json`. Passed persistent idle renewal, new-connection renewal, absolute expiry, stale-cell non-execution, binding reset, independent fixture effects, host Stop with no later replay, fresh request recovery, exact native app scope refusal, and confirmed retirement of all disposable helpers/connections.
- Helper bundle identifier, signing team and designated requirement match the existing installed helper. Tests used ordinary short policy variants; production limits are unchanged.
- Failed trials are retained. They exposed a domain-separated hash mismatch, a `/tmp` versus `/private/tmp` entry-point defect, an expiry-dependent permission probe, and a completed-cleanup accounting defect. They are not counted as passes. The accounting trial has a separate evidence-backed cleanup correction.

Automated coverage includes valid reuse, idle/absolute expiry, saved grants, denial/revocation/malformed policy/missing TCC, current versus foreign reservations, native pending/partial cleanup, serialized cleanup retry, late acknowledgements, permanent failure, old callbacks, stale contexts, two-client admission, crash/lost-channel fences and text-only retirement. These checks establish the tested boundaries; they do not establish all real-application effects or performance/reference parity.

## Rollout blocker and remaining acceptance

The personal helper is a legacy build. Its failed connection reservation names PID 92403, which is gone; live native inventory is empty, but that helper does not expose cleanup-hook completion. The repair does not delete this reservation, restart the helper or replace its bundle on that evidence alone. The existing personal helper and installed runtime are left paired at their prior versions. Chrome's new saved native scope is pending there.

The signed candidate is staged at `build/package/Companion Computer Use.app`; the runtime snapshot/profile is under `/tmp/ccu-lifecycle-acceptance/installed`. The latest signed Companion candidate is `/tmp/companion-lifecycle-signed/Build/Products/Debug/MacVoiceCompanion.app`.

After legacy retirement is established, install the matching helper/runtime together, then complete actual signed Companion Stop/Force Stop/Reconnect and fresh-request acceptance. The successful MCP host harness does not substitute for that GUI test. Automatic recovery from a crashed owner remains unavailable when independent native/browser retirement proof is missing. Browser profile repair, authorization popup and stronger shell enforcement remain separate follow-ups.
