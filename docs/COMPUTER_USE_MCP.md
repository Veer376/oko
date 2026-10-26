# Companion Computer Use integration

Companion uses the separate Companion Computer Use MCP runtime and signed helper. Backend source and native execution remain in `../companion-computer-use`; they are not embedded in the Companion app.

```
Companion accepted turn → ComputerUseBridge → installed MCP runtime → signed helper
Desktop Codex          → installed MCP runtime ────────────────────┘
                                           └→ existing Chrome extension
```

## Configuration and permission ownership

Install a frozen runtime with the backend's `scripts/install-runtime.py`. Its private connection profile lives at `~/Library/Application Support/CompanionComputerUse/installed/connection.json`; it references the existing Chrome credential file without copying the token. Companion launches the installed bootstrap rather than the development checkout. MCP transport is the daemon transport; foreground activation is allowed. Coordinate input remains disabled pending new-backend grounding acceptance.

Enable computer use in Companion's context settings, select native applications, and use Reconnect. The saved native scope includes the disposable fixture and Chrome. Native Chrome scope does not establish extension or profile readiness. Application removal/addition is saved immediately and applied by bootstrap after all connected clients retire. Compatible idle MCP connections may coexist, including connection startup while another controller is active. Changed scope still requires coordinated retirement; an active or uncertain desktop lease blocks reconfiguration. App termination is denied. Reconnect never replays input. Retire a desktop Codex MCP connection before applying a changed app scope. Browser tabs remain limited to those authorized through the Playwright extension.

The separate helper owns Accessibility and Screen Recording permissions under `dev.macvoicecompanion.computeruse`. Companion's window-context capture has its own permission requirements. MCP does not transfer permissions. The old native executor, forwarding CLI and bundled skill have been removed.

## Turn and process ownership

The coordinator retains one bridge across worker changes. Each accepted run captures a synchronously revocable `ComputerUseRun`. Registration does not launch MCP; the first computer-use call performs bootstrap and host admission. Disabled computer use refuses without starting a helper. Ordinary chat therefore does not depend on helper availability.

The host exposes `cua_repl_js` and `cua_repl_js_reset`. Start with `await cua.rewriteDocumentation()` for the installed API. The bridge inserts a host-issued capability after checking run/thread/turn identity. It travels over MCP; minting and retirement travel over inherited duplex FD 3, independently of the model channel. Capabilities, evaluated code and environment values are not logged by the bridge. Text, images, `isError` and structured effect metadata are preserved.

New threads advertise these names. Resumed older threads keep their stored schemas; dispatch-only `companion_js` / `companion_js_reset` aliases invoke the same guarded handlers without replacing the conversation. The backend wire methods remain `js` / `js_reset`.

Stop/Force Stop revoke the captured run before asynchronous retirement. Terminal turns await retirement. Lock/sleep/session resignation uses the existing workspace reset path; unlock does not replay work. Native/browser cleanup and pending replies must settle before desktop ownership is released. Failed retirement remains fenced across worker replacement. Reconnect joins an in-flight retirement and can retry a completed failed attempt over the same control channel and exact lease. A confirmed retirement closes the old process before fresh readiness and admission. A lost channel retains the fence and reports the need for native retirement evidence; ordinary text chat remains usable.

The helper keeps a 30-minute idle limit and four-hour lifetime; accepted Companion turns keep ten minutes of authority. Saved app approvals survive restarts. Bootstrap checks the live helper's policy identity, expiry and non-prompting macOS permission preflight. Ordinary expiry renews only after native quiescence and shared desktop admission. Denials, revocation, invalid policies, missing TCC and competing/unresolved owners refuse separately. Persistent connections receive `native_context_reset` after renewal without evaluating that submitted cell; old JavaScript bindings are cleared. No dispatched input or evaluated cell is automatically replayed.

MCP `structuredContent.error` and dynamic-tool output preserve `code`, `phase`, `delivery`, `cleanup`, `recovery` and `correlationID`. A later refusal does not erase earlier delivered input. Trusted bootstrap failures arrive on the inherited host channel before MCP startup; normal diagnostics contain bounded categories and correlation only.

Compatible MCP connections share one private controller lease across JavaScript calls. Companion releases it at host retirement; standalone clients use `release_control` or reset, with a 60-second idle deadline when no call is pending. Competing controllers refuse as busy; each keeps its own JavaScript context. Transfer clears bindings and awaits native/browser cleanup. Stop and session cleanup bypass acquisition. Uncertain crash records stay fenced. Shared helper renewal requires exclusive admission and native quiescence; legacy connection reservations still block safe transfer. These are cooperative local-process boundaries, not a sandbox against hostile same-user software.

A fresh development conversation is selected once when the new dynamic-tool backend is enabled. Models and account configuration are unchanged. Historical legacy runtime metadata stays redacted from conversation rendering.

## Verification status

Automated bridge tests exercise lazy startup, disabled control, policy injection, output conversion, Stop during startup/cells, cancellation, timeout/crash fencing, worker replacement and legacy metadata redaction. Backend tests include two MCP clients contending for desktop ownership while Stop drains pending input. Installation is verified separately through real stdio initialize/list/status/persistent execution/reset.

Signed Companion changed exactly fixture B while preserving A, then retired its connection and lease. Actual Stop interrupted a pending JS cell; Stop and Force Stop retired a pending browser connection. These observations do not establish native pending-mutation breadth or functional browser acceptance. Chrome connection selected the wrong profile according to the user, who deferred profile setup. Borrowed-tab effects and the combined voice/native/Chrome workflow remain pending. Automated or standalone MCP checks do not establish those remaining gates. Full reference parity, multi-display coverage and exhaustive fault/performance trials remain deferred. See `notes.md` for the current implementation checkpoint and pending acceptance.

### Current lifecycle repair activation — 2026-10-20

The matching signed helper/runtime release `dc80b091c3ff306308dd` and signed Companion are installed after a verified kernel boot-session change retired the legacy owner. Existing macOS grants, saved native app selections and production expiry limits are preserved. Latest automated validation: 265 Companion integration tests, one Swift-to-real-MCP smoke, 220 backend Node tests, 66 Python tests, 1,070 native core tests (one existing ignored) and two native status-contract tests passed.

Actual installed Companion native input, Stop without subsequent replay, and a fresh native request passed independent fixture observations; the sibling target stayed unchanged and cleanup released desktop admission. The disposable fixture was stopped. Actual GUI Force Stop and Reconnect remain separately unverified on this build. Browser profile/extension acceptance remains deferred. Backend details: `../companion-computer-use/docs/LIFECYCLE_REPAIR.md`.
