# Single-client ownership repair — 26 October 2026

Historical checkpoint: this repair was subsequently extended and deployed as `5b19125a40e8111d47db`; see [multiple connections, one controller](MULTI_CLIENT_CONTROL.md) for current behavior. The original validation and migration record below is retained.

Status: backend release `b7b5fbe5643501c15454` is installed and verified. Following separate explicit user approval, Companion's error/bridge changes were built, installed and relaunched on 26 October at 05:41 UTC. Existing signing identity/designated requirement were preserved, the previous bundle was retained, and installed executable/library hashes, running image UUID, fresh heartbeats, Ready UI and empty ownership records were verified. Other concurrent app edits were preserved. [App rollout evidence](/Users/aryaveer/Projects/mac-voice-companion/docs/evidence/computer-use-client-ownership-2026-10-25/app-rollout-2026-10-26.json) records this subsequent deployment; the earlier backend validation artifact remains historical. Physical voice/shortcut and GUI Force Stop acceptance were not performed.

## Implemented behavior

The installed backend admits one MCP connection. A second connection is refused before helper reuse/renewal or JavaScript evaluation, including when the existing connection is idle and authorization is still valid. This deliberately replaces the former behavior that allowed multiple idle transports until expiry. A live registered owner yields `competing_client`; a missing-process reservation yields `cleanup_unconfirmed`. Neither causes automatic takeover or PID-based reaping. Normal confirmed disconnection permits the next connection.

Within the connection, one request owns admission/evaluation/retirement. Admission is reserved synchronously before suspension, so an overlapping call cannot overwrite the tracked admission task. Every desktop acquisition returns an exact release handle. Refused calls never settle or release another request's ownership; a completed old handle cannot release a later acquisition. Stop/reset/shutdown abort evaluation, join pending admission and await exact cleanup before releasing that handle. Unconfirmed cleanup retains ownership for explicit retry. Module roots survive ordinary reset and are cleared when host authority retires, including when Stop joins a pending reset.

Connection reservations are removed only after graceful runtime retirement and verification of the exact private file, PID, release, boot identity and unchanged file identity. A crash, malformed/changed marker or cleanup refusal cannot claim successful shutdown or remove another owner's record. Previous-boot archival remains governed by the existing kernel-boot proof; no same-boot crash cleanup was inferred from PID disappearance.

Errors carry optional bounded `blocker` metadata: kind and, where known, PID. Kinds distinguish an executing request, registered connection, desktop owner and bootstrap. Status reports this connection's request phase and safe desktop-owner information. Tokens, arbitrary record fields and captured content are excluded. Old clients may ignore the additive field.

Companion's source validates and preserves that metadata for display and agent output. It also discards a provisional local connection after a trusted pre-admission startup refusal, even when the refusal reports a foreign owner's unconfirmed cleanup. This does not clear the foreign record. A host begin that was sent but lost its acknowledgement remains fenced; lack of a local lease alone is not treated as proof.

The public CUA method signatures and browser implementation are unchanged. Configured browser enumeration is still not a tab/extension connectivity check. Coordinated multi-client renewal, waiting queues and concurrent browser execution are outside this repair.

## Validation

- Full Node suite: **236 passed**, zero failures/skips.
- Full Python suite: **103 passed**.
- Companion automated integration on the final Swift source: **401 passed**. These include repeated registered-client startup refusal, foreign unconfirmed startup cleanup, metadata sanitization and existing lost-begin/retirement tests.
- Swift-to-real-MCP smoke: **one passed**, covering persistence, host Stop and fresh-run recovery. The final smoke rerun used the compiled test host containing the startup-state correction.
- Frozen-candidate signed-helper acceptance: **five** overlap/Stop/fresh-request trials passed. Additional cases passed reset, idle and absolute expiry renewal without replay, early refusal of idle/active competitors, normal connection transfer and same-boot crash fencing. The private helpers retired with native quiescence proof. Tests dispatched no physical application input and connected to no browser tabs.
- Actual installed bootstrap/MCP/host channel: **two** sequential rounds passed the original browser-list snippet, pending-wait Stop, fresh bindings and normal disconnect/reconnect. Final native sessions, unresolved cleanup and reservations were zero; the desktop gate released.
- All **28,127** installed files match the release inventory. Stable and immutable bootstraps match. The helper binary/signature identity, selected apps, browser configuration/token reference and TCC grants were preserved.

Initial validation failures were retained as development evidence: a missing TypeScript return-type annotation; a test that initially failed to expect `client.close()` to reject a deliberately changed marker; sandbox restrictions on Xcode caches; and an optional smoke run without an explicit test plan. Each was corrected or rerun at the appropriate boundary before success was reported.

## Rollout and limits

The previously registered ChatGPT MCP subprocess had changed from the earlier diagnosis to PID 38492. It was re-verified against the exact installed command and signalled with SIGTERM under desktop/bootstrap admission. Its own graceful shutdown removed its reservation; no record was manually deleted and no forced kill was used. Native inventory remained empty. The prior profile/bootstrap and immutable release were retained under a private `request-ownership-4d215afb-0653-44cc-8951-843b0fb7d784` checkpoint. Ordinary quiescent expiry renewal then made the helper ready.

A fresh request can now use the installed backend when no other MCP connection owns it. Opening another application's MCP connection first can intentionally reserve single-client access; disconnect it normally before transferring to Companion. This is explicit single-client policy, not an automatic idle handoff.

Evidence: `research/evidence/request-ownership-repair-2026-10-26/`, including deployment metadata, final status, complete test logs, signed acceptance runner/results and installed smoke results. The running app was left intact; its existing binary may omit the new owner label until the updated Swift source is shipped in the next app build. Actual installed GUI Stop/Force Stop/reconnect, physical input and browser-tab effects were not newly established here. No reference-parity claim is made.
