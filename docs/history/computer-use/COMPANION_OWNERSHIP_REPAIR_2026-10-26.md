# Companion ownership repair — 26 October 2026

The backend fix is installed as `b7b5fbe5643501c15454`. The installed launcher admits one MCP connection; another connection receives an owner-specific refusal before JavaScript runs. Normal confirmed disconnection permits transfer. This is the user's chosen single-client scope, not coordinated multi-client sharing.

The request-lock race is fixed: each acquisition has an exact release handle, and a refused overlapping call cannot release or replace the first request's ownership. Stop/reset/shutdown join the owning request, including pending admission and cleanup. Unconfirmed cleanup stays fenced for explicit retry. Connection-marker removal verifies private-file identity, PID, release and boot after successful retirement; a crash or changed marker cannot be mistaken for clean shutdown.

Companion source validates and preserves bounded blocker kind/PID metadata for agent output and error display. A trusted startup refusal before host begin no longer invents local turn ownership when a foreign record reports unconfirmed cleanup. The foreign record remains fenced. Existing lost-begin acknowledgement protection still applies.

## Verification and rollout

- Node: **236 passed**. Python: **103 passed**.
- Final Companion automated integration: **401 passed**.
- Swift to real MCP: **one passed** on the final compiled test host, including the startup-state correction.
- Signed candidate: **five** overlap/Stop/fresh-request trials plus reset, idle/absolute expiry, normal transfer and crash-fence cases. Both private helper instances retired with confirmed cleanup.
- Installed MCP/host channel: **two rounds** of the original browser-list call, Stop, fresh bindings and normal reconnect passed.
- All **28,127** installed inventory hashes match. Final verification reported valid native authority, existing permissions granted, zero sessions/unresolved cleanup/reservations and no desktop lock.

The previous idle MCP subprocess was re-identified as PID 38492 and retired by normal SIGTERM shutdown under admission. It removed its own reservation after cleanup; no ownership record was manually deleted and no forced kill was used. The previous immutable release/profile/bootstrap were retained. Helper signing identity, selected native apps, browser configuration/token reference and TCC grants were preserved.

After explicit user approval, Companion was built with its existing Apple Development identity, installed at its existing location and relaunched on 26 October at 05:41 UTC. The previous app bundle is retained in a private checkpoint. Strict signature verification and the designated requirement match passed; the installed executable and app-code library hashes match the candidate, and the new diagnostic image UUID matches the running build. Both heartbeats are fresh, diagnostic health counters are zero, the UI reports Ready, and no connection reservation or desktop lock remains. The ownership/error-display changes are now active in the running app. Build inputs remained unchanged during compilation; other concurrent app edits were preserved. [App rollout evidence](../../../evaluations/evidence/computer-use-client-ownership-2026-10-25/app-rollout-2026-10-26.json) records paths, hashes, backup, PID and verification scope. The preceding automated/runtime checks were not repeated through the installed GUI; physical shortcut, microphone/playback and GUI Force Stop acceptance remain unclaimed.

No physical application input, browser-tab connection or installed GUI Force Stop acceptance was performed in this repair. Browser extension connectivity, broader reference parity and coordinated multi-client support remain outside this scope. A second application's idle MCP connection intentionally blocks transfer until it disconnects normally.

Detailed source paths, causal reasoning, initial validation issues and reproduction coverage: [backend repair record](/Users/aryaveer/Projects/companion-computer-use/docs/REQUEST_OWNERSHIP_REPAIR_2026-10-26.md). Immutable local evidence is under `/Users/aryaveer/Projects/companion-computer-use/research/evidence/request-ownership-repair-2026-10-26/`.
