# Idle connection blocks Companion — 26 October 2026

Reported error: `competing_client`, `registered_connection`, PID 58548, correlation `1dae89f4-ff26-40e4-8589-69bbe0ddea8b`, delivery `not_dispatched`.

## Observed

- PID 58548 is live, started at 12:09:07 IST, and has parent PID 8744, the Codex CLI embedded in ChatGPT; that process has parent PID 8664, ChatGPT. Its stdin/stdout remain pipes. This establishes the host, not the particular originating chat.
- The sole installed connection marker is `personal/connections/58548.json`, for release `b7b5fbe5643501c15454`.
- Desktop execution gate absent. Direct read-only native `sessions_list` returned `count: 0`, `sessions: []`, `unresolved_cleanup: 0`, `lifecycle_version: 1`.
- Companion is a separate running process (PID 67395 at inspection), with a separate agent-process lineage. No process was stopped or configuration changed during this diagnosis.

## Mechanism

The installed bootstrap reserves the entire MCP connection lifetime. `scripts/installed-bootstrap.py:208–218` refuses every foreign marker, including a live idle connection; `:319–330` performs this check before starting another server. The server removes its exact marker after runtime cleanup and server closure (`src/server.ts:191–207`). This behavior was intentional and explicitly tested by the preceding repair.

Companion uses its accepted run's existing transport for successive tools (`Sources/ComputerControl/ComputerUseBridge.swift:117–132`). A new accepted run creates a private stdio/host transport (`:77–82`). ChatGPT's stdio server is attached to ChatGPT's pipes and cannot be adopted by Companion by discovering its PID. The shared native helper is a different process and boundary.

The evidence supports a connection-lifetime policy conflict, not a stale native session or demonstrated cleanup leak. The supplied correlation identifies the reported refusal; the current metadata-only diagnostics do not independently link that exact envelope to an originating chat/tool call.

## Decision still needed

With the existing policy, transfer requires the owning host to disconnect normally. Restarting Companion cannot release ChatGPT's connection. Killing the server alone is not a durable configuration change because the host may reconnect it.

For sequential use across both hosts without manual disconnects, transport registration must stop conferring exclusive control. Several transports could remain idle, while one controller owns admission, renewal, native work and confirmed retirement. That requires lifecycle/Stop/renewal comparison tests before deployment; deleting the marker check alone is insufficient. This diagnosis changes no ownership policy and claims no new fix.
