# Expiry, cleanup and recovery repair — 2026-10-20

Initial 20 October rollout: installed after a verified Mac reboot retired legacy processes, using runtime `dc80b091c3ff306308dd`. The 23 October startup repair was installed as `70d89a8261b4fe78b2e3`. Current backend release `7408cab8bc5198373932` fixes [Chrome signed-clone identity and complete browser guidance](CHROME_AUTHORIZATION_DOM_REPAIR_2026-10-26.md), preserving [multiple idle connections and exclusive session-level control](MULTI_CLIENT_CONTROL.md) and the [26 October ownership repair](REQUEST_OWNERSHIP_REPAIR_2026-10-26.md). Existing signed helper identity, macOS permissions and saved native scope are preserved.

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

## Installed rollout and remaining acceptance

The legacy cleanup blocker was resolved by a verified kernel boot-session change, not by assuming that a missing PID proved cleanup. Previous helper state, reservations, runtime profile and signed apps were archived under the private `checkpoints/post-reboot-51b0339a-aad5-40a5-9097-7325448d458d` directory before replacement. Deployment evidence: `research/evidence/lifecycle-repair/post-reboot-deployment.json`.

Matching release `dc80b091c3ff306308dd` is installed. Native authorization is valid; Accessibility and screen recording are granted; Chrome and the disposable fixture are in the saved native scope. Production expiry limits and designated signing requirements are unchanged.

Actual installed Companion acceptance observed a fixture mutation, clicked Companion's Stop, independently confirmed no later mutation, and completed a fresh native request. The sibling fixture remained unchanged, native sessions and unresolved cleanup reached zero, and desktop admission released. The owned disposable fixture was stopped. Evidence: `research/evidence/lifecycle-repair/post-reboot-signed/report.json`. The built-in UI harness operated only Companion's controls; Companion's own `companion_js` performed target mutations. An earlier attempt timed out before the Stop click and is retained as an invalid Stop experiment.

Actual Force Stop and Reconnect buttons have not been separately exercised on this installed GUI build; automated lifecycle cases passed. A later double-click Stop trial produced only a Stop diagnostic, so it does not establish Force Stop. Automatic recovery from a crashed owner remains unavailable when independent native/browser retirement proof is missing. Browser profile repair, authorization popup and stronger shell enforcement remain separate follow-ups. The existing external model proxy was restarted without credential or model-selection changes; no proxy startup service was added.


## Previous-boot startup recovery — 23 October 2026

A stale socket left by the 22 October reboot caused bootstrap to connect to a nonexistent listener and emit generic `bootstrap_failure`. The failed JavaScript had not been evaluated. The prior rollout had manually archived reboot-retired records; it did not implement recurring reboot recovery.

Installed release `70d89a8261b4fe78b2e3` now stamps helper receipts, connection markers and desktop admission owners with the kernel boot UUID. Recovery requires owned, validated record types and both filesystem change/modification timestamps before the kernel boot boundary; stamped UUIDs must differ. Legacy records use that conservative timestamp migration rule. A live socket, uncertain liveness, current/mixed ownership or malformed evidence blocks recovery. PID disappearance alone remains insufficient. All eligible records are archived with a private receipt, never silently deleted or replayed.

Bootstrap and the installer share a kernel-released serialization lock and desktop admission. Renewal requires the current parent's exact token/PID/boot. Connection refusal, malformed replies and early EOF return bounded typed `transport_failure` with unconfirmed cleanup over both startup output lanes. The installer preserves saved browser paths and token reference. The actual pre-boot personal socket/PID/receipt/reservation were archived, the previous release/profile were retained, and a fresh signed helper was started with the same saved grants and binary identity.

Verification: 221 Node tests and 98 Python tests passed. Tests cover real stale/listening/EOF sockets, boot migration/refusal, record changes and types, cancellation, process-death serialization release, interrupted archival, delegated renewal and installation failure/refusal. All 28,127 installed runtime inventory hashes match. Two installed MCP/host rounds passed the exact reported browser-list call, Stop during a pending wait, fresh binding recovery and reconnect; final sessions/unresolved cleanup/markers were zero and the desktop gate released. One parser-invalid trial is retained separately: the method's default emission and the explicit write are two valid outputs, not one JSON document.

Evidence: `research/evidence/startup-repair-2026-10-23/`. These transport checks do not establish GUI Reconnect/Force Stop, extension connectivity, existing-tab effects or full reference parity. The Swift app was not rebuilt/restarted for this runtime repair; no input was sent to user applications and no TCC/signing/credential configuration was changed.


## Request ownership update — 26 October 2026

Current installed backend `b7b5fbe5643501c15454` has exact acquisition handles, serialized request admission, joined Stop/reset/shutdown, verified reservation removal and explicit installed single-client refusal with bounded blocker metadata. Native expiry renewal still requires exact quiescent retirement and never replays the submitted cell. Companion's source preserves owner metadata and avoids inventing local authority after a foreign pre-admission cleanup refusal. See [scope, validation and rollout](REQUEST_OWNERSHIP_REPAIR_2026-10-26.md). The subsequent [multi-client controller extension](MULTI_CLIENT_CONTROL.md) permits compatible idle connections and retains exclusive session-level control; its rollout and verification are recorded there.
