# Computer Use — Mac Voice Companion module

A native macOS computer-use MCP service built around the upstream **CuaDriver**, maintained inside the Mac Voice Companion repository under `ComputerUse/`. The service remains a **separate process** from the Swift application. It provides a persistent, isolated JavaScript REPL, native accessibility observations and actions, authenticated host turns, cancellation, and bounded diagnostic events.

**Scope:** Native macOS only. Browser automation and the former OpenSky backend are not in this production module. The original standalone repository retains browser research and independent worktrees; its history is reachable from the monorepo's subtree import commit.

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

CuaDriver is pinned in `sources.lock.json` and retrieved on demand by `scripts/prepare-sources.py` into the ignored `vendor/cua/` checkout. The reviewed compatibility patch is `patches/native-identity.patch`. It is **not** an embedded Git submodule of the Swift repository. The service **does not auto-launch or grant** a native driver.

## Setup

Requires macOS, Node.js 24+, npm, Python 3, a separately provisioned native CuaDriver, and the appropriate macOS Accessibility/Screen Recording permissions. Run the following from the monorepo's `ComputerUse/` directory:

```sh
npm ci --ignore-scripts
python3 scripts/prepare-sources.py
npm run build
npm run check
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
- `npm run check`: full local quality gate, also run by the monorepo's Computer Use CI workflow. The parent repository manages its own Git hooks.
- `uvx --from ruff==0.14.1 ruff format --check scripts/*.py tests/*.py`: Python formatter gate.

Native signed/permissioned acceptance uses **explicit, isolated fixtures**, never the ordinary unit-test gate. See `docs/ARCHITECTURE.md`, `docs/UPSTREAM_NATIVE_REPL.md`, and `AGENTS.md`.

## History

The former separate backend's history was imported by Git subtree, with archival research commit `2598725` and original `chatgpt/c01` worktree still recoverable from that checkout. Importing source does not change the installed runtime or existing users' profiles. Installed artifacts remain independently frozen and validated.
