# Cua browser authorization diagnosis

27 October 2026. Driver executable 0.38.0; inspected upstream source `aeae5569473beb1c19a05d8ce6013a2b39a102b2`. This records actual MCP refusals before and after a temporary trusted launch grant, with correlated macOS privacy evidence. Browser-action acceptance remains pending.

## Observed result

The user reported that Companion fell back to opening a URL through the operating system after existing-profile browser preparation failed. The quoted account is context; this investigation did not recover a complete diagnostic trace identifying that exact tool call. A new read-only MCP reproduction confirms the relevant boundary:

- Registered `cua_upstream` in Codex's own `~/.codex/config.toml` using `/Applications/CuaDriver.app/Contents/MacOS/cua-driver mcp`, matching the existing Companion trial. No existing-profile grant was added. Original config bytes were preserved with only the new server tables appended; a private backup is outside Git.
- MCP initialize/discovery returned `cua-driver` 0.38.0 and 62 tools.
- `list_windows` returned the running Chrome's native windows. Read-only `get_browser_state(pid, window_id, session)` returned `status: refused`, `refusal.code: browser_consent_required`, `reason: consumer_profile_endpoint_requires_grant` on three layer-0 windows. No page snapshot or browser mutation was attempted.
- `end_session` returned `active: false`; the probe's MCP process exited 0. Shared Driver and Chrome processes were left running. No Chrome setting, tab or profile was changed.
- Evidence and private config backup: `/Users/aryaveer/Projects/cua/.companion-exploration/browser-qualification-2026-10-27/`. The current chat's tool catalog does not automatically acquire a newly registered server; this probe exercised MCP through a local client using the configured executable.

## Causal boundary

Four checks are distinct: macOS permissions, Driver authorization, Chrome's connection/consent, and exact tab/window identity. Native Accessibility and Screen Recording grants do not authorize existing-profile CDP attachment. A reachable debugging endpoint does not authorize it either.

In standard mode, existing-profile preparation requires a trusted launch grant or application-owned authorization callback before endpoint discovery. The shipped CLI does not install that callback. Ordinary MCP tool approval is not its substitute. The current shared daemon was started without that profile grant, so registering its MCP proxy does not complete browser setup.

Adding `--grant existing-profile` to a proxy while its daemon is already listening is explicitly rejected. The grant configures a newly launched runtime; it cannot upgrade a running daemon. A dedicated test runtime can use the signed CuaDriver app with both a private socket and private PID file, then connect an MCP proxy to that socket. Both paths matter: selecting only a socket leaves the default PID-file path in use.

Source owners:

- `libs/cua-driver/rust/crates/cua-driver-core/src/browser/prepare.rs`: standard-mode grant/provider check before endpoint setup.
- `libs/cua-driver/rust/crates/cua-driver/src/cli.rs`: daemon launch and refusal to apply new grants to an existing daemon.
- `libs/cua-driver/rust/crates/cua-driver/src/main.rs`: CLI runtime authorization configuration and PID-file selection.
- `libs/cua-driver/rust/crates/cua-driver-core/src/browser/grant.rs`: scoped in-memory profile grants and expiry.

## Transport comparison

CDP is a protocol, not a requirement for one particular port:

| Route | Connection |
|---|---|
| Cua existing-profile browser operations | Authorized connection to a provably owned Chrome debugging endpoint |
| Playwright extension route used by `pw` and the old Companion provider | Playwright connects over CDP to a local relay; the extension forwards commands through `chrome.debugger` |
| Direct Playwright CDP | Connects to the browser's authorized WebSocket endpoint |
| Bundled Chrome integration | Extension/native-host integration documented locally, with browser/DOM/Playwright APIs; no live extension connection was available in the comparison session |

The full `pw` skill includes dialog commands, compound Playwright code, tracing and temporal screenshot/contact-sheet observation. The old Companion facade exposes a smaller allowlist. Neither the breadth of Playwright actions nor a saved connection token removes the stock extension's granted-tab acquisition boundary.

Opening a URL with the operating system demonstrates neither DOM attachment nor exact tab selection. An isolated browser proves only its own route; it does not satisfy reuse of the user's existing signed-in tab. The earlier personal-profile proof established one explicitly identified page read, while general current-tab mapping remained unproved.

## Approved private-runtime proof and second blocker

The user approved a temporary existing-profile runtime and actions only inside disposable local fixture tabs. Launched the original signed CuaDriver app as a new process with `--grant existing-profile`, a fresh mode-0700 directory, private socket and private PID file. A persistent MCP client connected to that exact socket. The shared daemon and Chrome were not restarted.

`browser_prepare` against Chrome PID 688 / window 142 passed the missing-launch-grant branch, then returned `browser_route_unavailable`: `could not read the browser's DevToolsActivePort file: Operation not permitted (os error 1)`. The single call took 162.23 ms; this is one refusal timing, not a browser benchmark. It returned before CDP attachment or Chrome setup UI. No fixture tab was opened and no page action ran.

The matching TCC request at 00:27:38 IST identifies `com.trycua.driver`, private PID 41729. The App Data service `kTCCServiceSystemPolicyAppDataDetailed` returned `authValue=0`; the system logged `does not allow prompting for unentitled binaries; returning denied`. The preceding Full Disk Access preflight was also denied. This attributes the marker-read failure to macOS privacy enforcement; it does not establish the correct packaging/entitlement correction or justify granting Full Disk Access. Inspection confirmed the installed app has no `com.apple.security.app-sandbox` entitlement. Adding a usage-description string alone is not a demonstrated fix.

Source `platform-macos/src/browser/platform.rs` reads the exact profile marker before its other discovery paths. Any read error except NotFound returns immediately; EPERM therefore skips both later discovery and setup UI. Modern Chrome's bridge also differs from legacy `/json` discovery, so ignoring the read error would not establish a working alternative. The typed preparation request has no explicit endpoint override. Supplying a guessed endpoint or fetching protected profile data through another process would not qualify the shipped route.

`end_session` returned `active: false`, MCP exited 0, and expected-PID shutdown stopped only the private daemon. Its private socket/PID file were removed; the unused loopback fixture server was stopped. The original Chrome and shared Driver remained running. No browser setting, installed binary, signing requirement or TCC grant was changed by this investigation. Evidence: `private-mcp-trace.json`, `tcc-profile-access.json`, `private-runtime.json`, `cleanup.json` alongside the earlier read-only proof.

## Remaining proof and decision

The prepared fixture records its own document identity, input, click count, visibility and timing. Existing-tab binding, current-tab evidence, duplicate-URL isolation, background effect, stale handles and reconnect remain unrun because the connection prerequisite failed. They are not passes and do not yet diagnose the DOM action engine.

Next resolve the supported app-data permission/packaging prerequisite or an upstream-supported endpoint discovery route that preserves authorization and exact process ownership. Repeat the same private-runtime qualification afterward. If this cannot provide the desired existing-profile experience, use the extension acquisition route, preserving the full Playwright engine and extending only the demonstrated acquisition gaps. Both fit the proposed persistent evaluator. Companion's trusted authorization UI/session ownership remains implementation work; a broad permanent launch grant is not equivalent to that integration.

References: [Chrome auto-connect](https://developer.chrome.com/docs/devtools/agents/use-cases/auto-connect), [Chrome remote-debugging flag changes](https://developer.chrome.com/blog/remote-debugging-port), [upstream browser guide](https://github.com/trycua/cua/blob/aeae5569473beb1c19a05d8ce6013a2b39a102b2/libs/cua-driver/rust/Skills/cua-driver/BROWSER.md).
