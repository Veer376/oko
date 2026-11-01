# Companion Computer Use

A native macOS computer-use MCP service built around the upstream **CuaDriver**. The service provides a persistent, isolated JavaScript REPL, native accessibility observations and actions, authenticated host turns, cancellation, and bounded diagnostic events.

**Scope:** Native macOS only. Browser automation and the former OpenSky backend are not in this production branch. Historical and experimental browser implementations remain on `research/browser-experiments-2026-11-01`.

## Architecture

```text
Mac Voice Companion (two agent-facing tools)
       | authenticated turn and Stop lifecycle
       v
src/server.ts                     MCP tools and control admission
       |
       +--> src/runtime/           Isolated JavaScript worker + native facade
       +--> src/lifecycle/         Desktop ownership, host channel, errors
       +--> src/diagnostics/       Structured event journal and correlation
       +--> src/native/            Exact-window CuaDriver adapter + MCP client
                                       |
                                       v
                              Signed native CuaDriver on macOS
```

CuaDriver is a pinned upstream Git submodule under `vendor/cua`. The reviewed local compatibility patch lives at `patches/native-identity.patch`, with its upstream revision in `sources.lock.json`. The service **does not auto-launch or grant** a native driver.

## Setup

Requires macOS, Node.js 24+, npm, Python 3, a separately provisioned native CuaDriver, and the appropriate macOS Accessibility/Screen Recording permissions.

```sh
npm ci --ignore-scripts
python3 scripts/prepare-sources.py
npm run build
npm run check
sh scripts/setup-hooks.sh
```

Use the standalone MCP executable after an explicit driver has been installed:

```sh
COMPANION_CUA_UPSTREAM_EXECUTABLE=/Applications/CuaDriver.app/Contents/MacOS/cua-driver \
  COMPANION_CUA_COORDINATES=deny \
  node dist/server.js
```

`COMPANION_CUA_HOME`, `COMPANION_CUA_DESKTOP_LEASE`, `COMPANION_CUA_HOST_FD`, `COMPANION_CUA_SELECTED_APPS` and the optional upstream socket are configured by the host/installer. Do not synthesize a host lease or re-use stale installed profiles.

## MCP tools

| Tool                     | Scope                                                |
| ------------------------ | ---------------------------------------------------- |
| `js`                     | Run persistent JavaScript against native CUA         |
| `js_reset`               | Reset state, fence future input, await exact cleanup |
| `get_status`             | Read status and desktop admission metadata           |
| `release_control`        | Explicit standalone controller retirement            |
| `js_add_node_module_dir` | Register an authorized module import root            |

Mac Voice Companion advertises only `cua_repl_js` and `cua_repl_js_reset` to its agent. Host-controlled turns are granted/revoked outside model arguments. A normal standalone client releases its desktop ownership explicitly or on idle expiry.

Start with `await cua.rewriteDocumentation()` to read the runtime's installed capability contract. The adapter supports native app discovery, exact-window observations, screenshots, supported accessibility actions and text selection when advertised by the driver. Paste, drag and modified/held input are explicitly unavailable through this upstream adapter. **Coordinate input defaults to denied** and is not enabled as part of this cleanup.

## Reliability and diagnostics

Each native request has a bounded correlation trail, a native-operation receipt (where available), and a classified outcome. Transport success does not prove an application effect. Stop/reset prevent new input; already delivered input must be verified before any retry.

```sh
python3 scripts/diagnostics.py --directory "$HOME/Library/Application Support/CompanionComputerUse/diagnostics" summary
```

No raw text, credentials, screenshots or evaluated JavaScript are included in normal metadata events. The diagnostic recorder must not change authorization, execution or cleanup outcomes.

## Quality gates

- `npm run format` / `npm run format:check`: deterministic formatting of owned JavaScript, TypeScript, JSON, and Markdown.
- `npm run lint`: TypeScript lint rules; `npm run typecheck`: static types.
- `npm run test:unit`: isolated Node tests; `npm run test:python`: installation and provenance tests.
- `npm run check`: full local quality gate. Git hooks run this gate before commit and push.
- `uvx --from ruff==0.14.1 ruff format --check scripts/*.py tests/*.py`: Python formatter gate.

Native signed/permissioned acceptance uses **explicit, isolated fixtures**, never the ordinary unit-test gate. See `docs/ARCHITECTURE.md`, `docs/UPSTREAM_NATIVE_REPL.md`, and `AGENTS.md`.

## History

Research branch: `research/browser-experiments-2026-11-01` at archival commit `2598725`. Separate worktree `chatgpt/c01` is preserved until its unique native changes are reconciled. The installed macOS application and its active configuration are not modified by a source cleanup.
