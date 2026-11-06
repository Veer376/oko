# Codex account in Companion

Companion's **Account** settings section holds two independent identities:

- **Companion account:** sign-in and sign-up are nonfunctional UI placeholders; no credentials are collected or stored.
- **Codex integration:** native account read, quota, activity and browser-based ChatGPT login. The actual account is managed by Codex's app-server, not Companion.

## Ownership and boundaries

- The Codex process uses the app-owned `CODEX_HOME` at `~/Library/Application Support/MacVoiceCompanion/Codex`, not `~/.codex`. Accounts may legitimately differ.
- `CodexClient` owns the RPCs: `account/read`, `account/rateLimits/read`, `account/usage/read`, `account/login/start`, `account/logout`.
- `CodexAccountReader` performs metadata reads through a short-lived app-server using the **same isolated Codex home**, independent of the selected conversation model. This is important when the conversation uses a custom provider: its worker cannot be the source of truth for the ChatGPT account.
- `CodexAppServer` and `CodexAgentCoordinator` retain browser login/logout operations through the existing worker. Account switching and logout are rejected during active or queued turns.
- `CodexAccountSnapshot` converts RPC data into typed presentation fields, with no secret storage. Absent limits/activity remain absent rather than becoming synthetic zeros.
- `CodexAccountStore` owns refresh, in-flight ordering, login follow-up, display errors, and confirmation-controlled account changes.
- `AccountSettingsView` renders the independent Companion placeholder and Codex detail view. `CompanionSettingsView` contributes only the Account navigation entry.

## Lifecycle

Opening Account first reads the current Codex identity and immediately publishes Connected when authenticated. Quota and token usage load afterward; a slow usage request must not hide valid authentication. Login completion, account update, macOS app activation or manual refresh trigger fresh reads. Rate-limit update notifications do not trigger immediate recursive reads because reading quota can provoke another update. Browser login also uses bounded follow-up polling to cover missed callbacks. A transient read failure leaves the last snapshot visible **with an error indicating it may be stale**.

Switch account confirms the action, signs out the current **Companion** Codex account, and launches Codex's browser authorization. It does **not** switch the desktop Codex CLI login, copy credential files, or delete local chat history. If authorization is cancelled, the integration may remain signed out.

## Verification

- `Tests/CodexAccountTests.swift`: Free and Plus windows, optional quota/credits/activity and signed-out/malformed response.
- `Tests/CodexClientTests.swift`: fixture-backed account read, quotas, usage and logout with no real account changes.
- The signed running app, OS login callback, and real account switching need separate interactive acceptance. Unit tests and the app-server fixture cannot establish those flows.

## Operational caveat

Changes to the voice or audio pipeline are unrelated. Avoid relaunching a running signed Companion app or modifying its credentials while another agent is testing voice behavior.
