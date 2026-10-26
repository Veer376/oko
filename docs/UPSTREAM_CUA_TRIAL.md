# Upstream Cua MCP trial

26 October 2026. This is direct upstream MCP configuration for the existing Companion app, not a replacement of its `companion_js` implementation or accepted-turn bridge.

## Checkpoint and source ownership

- Baseline app commit: `cc0cc5b0918e5794151c6380160e71cc9b2437c3`.
- Baseline tag: `companion-v1-before-cua-2026-10-26`.
- Active app checkout: `/Users/aryaveer/Projects/mac-voice-companion`, branch `codex/cua-v2-exploration`.
- The extra V2 worktree was archived through Codex; other existing worktrees were left alone.
- Upstream fork checkout: `/Users/aryaveer/Projects/cua`, `origin=https://github.com/Veer376/cua.git`, `upstream=https://github.com/trycua/cua.git`.
- App source and the separately installed old helper are preserved. No `git clean`, destructive reset or stash was needed.

## Installed trial

The official Driver component release `cua-driver-rs-v0.38.0` is installed at `/Applications/CuaDriver.app`, bundle ID `com.trycua.driver`. The downloaded archive matched its published SHA256SUMS and both extracted and installed app bundles passed strict deep codesign verification. No local signing identity was substituted.

Companion's existing private Codex configuration, `~/Library/Application Support/MacVoiceCompanion/Codex/config.toml`, now contains the table in [the configuration example](../config/cua-upstream-trial.toml). Existing model, account, approval and sandbox configuration was preserved; the desktop Codex global config was not edited. New stdio MCP clients proxy through the CuaDriver-owned daemon so the cursor overlay and macOS permissions have the supported app owner. This is not `mcp --direct`.

Initial config bytes and an integrity manifest are retained outside Git at `/Users/aryaveer/Projects/cua/.companion-exploration/companion-mcp-checkpoint-2026-10-26/`. Credentials and generated evidence are not in this commit.

Product telemetry and update checks are disabled in the MCP environment; Driver's persisted telemetry setting was also disabled. The initial permissions CLI invocation used the vendor default before that setting was applied; this trial does not claim zero first-launch telemetry. An update is a separate reviewed candidate rather than an automatic replacement of this pinned version.

## Verified and pending

- Published executable MCP discovery returned server `cua-driver`, version `0.38.0`, with 62 tools.
- A separate Codex app-server 0.157.0 using Companion's actual Codex home discovered `cua_upstream`, its matching server version and all 62 tools. Discovery exited cleanly without a model request or action tool call.
- After the user granted permissions, `check_permissions` through that Codex app-server returned Accessibility and Screen Recording as granted, attributed to the installed `com.trycua.driver` daemon. Direct ScreenCaptureKit readiness was explicitly `not_checked`; screenshot capture remains unverified.
- Companion was gracefully restarted and is Ready. Its process tree now owns a Codex app-server and an upstream MCP proxy. The old bridge's `ComputerUse.enabled` preference is disabled; its previous value is retained with the checkpoint.
- No native/browser mutation, cursor feedback or agent-generated task has passed acceptance for this trial yet. Catalog discovery and the read-only permission call do not establish those behaviors.

The full local schemas and catalog are at `/Users/aryaveer/Projects/cua/.companion-exploration/runtime/0.38.0/mcp-tools.json` and `.companion-exploration/MCP_CATALOG.md`.

## User trial

Start a new Companion conversation and explicitly ask it to use `cua_upstream` for a disposable native app task. For example: “Use cua_upstream to open Calculator, calculate 6 × 7 and verify the displayed result.” The first observation should establish the target before input. Web-profile control has its own upstream authorization/setup boundary and is not established by the native grants.

The existing computer-use switch governs the old `companion_js` bridge only. It does **not** disable a separately configured MCP. For this trial the old bridge should be disabled to avoid selecting the wrong execution path. To disconnect upstream, disable/remove its MCP table and restart the app's Codex runtime. This limitation needs a unified setting if the trial becomes permanent.

Cua owns its driver sessions, cancellation/deadlines and cleanup. Companion currently uses Codex's ordinary MCP path for these tools. This does not establish our old bridge's private host leases, terminal-turn retirement, Force Stop or recovery guarantees for the new provider. Do not claim those contracts have migrated. Keep the trial to observable, reversible tasks until those paths are exercised.

`run_script` batches native JavaScript operations with a fresh QuickJS environment per call; it is not persistent `companion_js`. The later adapter can retain our evaluator and call the upstream tools, but it must deliberately map sessions, handles, images, cancellation and cleanup. Spaces/Teleport, VMs and notch UI are separate components and are not installed by this Driver trial.

## Rollback

Disable `mcp_servers.cua_upstream.enabled` in Companion's private config (or remove only that server's tables), then restart Companion's Codex runtime. Re-enable the old computer-use switch if needed. Keep unrelated config changes; restore the exact backup only when its before/after hashes and lack of intervening edits have been checked. Driver can remain installed but disconnected. Do not reset TCC or change either app's signing identity for rollback.

References: [Driver component release](https://github.com/trycua/cua/releases/tag/cua-driver-rs-v0.38.0), [upstream embedding](https://github.com/trycua/cua/blob/main/libs/cua-driver/rust/Skills/cua-driver/EMBEDDING.md).
