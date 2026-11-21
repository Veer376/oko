# Computer Use — Oko module

Oko bundles the pinned native driver and a Swift JavaScriptCore helper. The app owns App grants, exact window binding and Stop. The driver handles macOS observation and input.

```text
Codex or Harness → Oko bridge and App grant → JavaScriptCore cell
                         ↑                        |
                         └── native call request ──┘
                                   → pinned CuaDriver → exact app window
```

Build from the repository root using `bash ComputerUse/scripts/bootstrap-build-tools.sh` and `bash ComputerUse/scripts/build-native.sh`. Xcode embeds the driver after verifying its provenance and signs each signed build with Oko’s identity. See [runtime API](../docs/cua/API.md) and [integration testing](../docs/INTEGRATION_TESTING.md).

## Legacy standalone runtime

The Node MCP service and local driver installer below remain available for legacy tests and rollback. Oko’s current runtime loads its bundled helpers.

## Architecture

```text
Oko (two agent-facing tools)
       | authenticated turn and Stop lifecycle
       v
src/server.ts                     Bootstrap and transport wiring
  src/mcp-tools.ts                Public tool definitions
  src/mcp-session.ts              Request ownership and retirement
       |
       +--> src/runtime/           Isolated JavaScript worker + native facade
       +--> src/lifecycle/         Desktop ownership, host channel, errors
       +--> src/diagnostics/       Structured event journal and correlation
       +--> src/native/            Exact-window CuaDriver adapter + MCP client
                                       |
                                       v
                              Signed native CuaDriver on macOS
```

**Authoritative native-driver source: [`Veer376/cua`](https://github.com/Veer376/cua)**, pinned at `15f6e4a68` (published at `companion/screen-context-verified-selector`) in `sources.lock.json`. The checkout is `vendor/veer376-cua/`; the historical `vendor/cua/` checkout is no longer needed. `scripts/prepare-sources.py` verifies the exact repository, commit and clean state; `scripts/native_build_manifest.py` records the same source identity. The archived `patches/native-identity.patch` targeted an older fork and is NOT applied. All future fixes, `select_text` changes and chosen upstream PRs must first land as reviewed commits in `Veer376/cua`, then update the source pin explicitly. Do not use any automatic upstream product downloader or switch to `trycua/cua` / `tanishqkancharla/cua` on failure.

**The legacy service’s accepted installed driver:** `/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local` (bundle `com.trycua.driver.local`), signed with a stable identity. The installer and bootstrap fail closed on the official `CuaDriver.app` and require the selected local driver to advertise `select_text`. This enforces a driver _identity and capability policy_, not cryptographic proof of a specific source commit for an already-installed binary; exact source-to-binary provenance requires a build manifest created in the same validated source build. The service **does not auto-launch or grant** a native driver.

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
COMPANION_CUA_UPSTREAM_EXECUTABLE=/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local \
  COMPANION_CUA_COORDINATES=deny \
  node dist/server.js
```

`COMPANION_CUA_HOME`, `COMPANION_CUA_DESKTOP_LEASE`, `COMPANION_CUA_HOST_FD`, `COMPANION_CUA_SELECTED_APPS` and the optional upstream socket are configured by the host/installer. Do not synthesize a host lease or re-use stale installed profiles.

## Safe driver upgrade and deployment

1. Review upstream issues/PRs against `Veer376/cua` and commit selected changes **there**, preserving `select_text` and native targeting contracts. Publish a reviewed fork commit; update `sources.lock.json` to that immutable SHA. Never install a prebuilt upstream release as a substitute.
2. In `ComputerUse/`, run `python3 scripts/prepare-sources.py`, `npm run check`, and native source/build checks when the Rust toolchain is available. `scripts/build-native.sh` builds the pinned fork; a missing Rust toolchain is a blocker, **not** permission to fall back to a different binary.
3. Use the fork's `libs/cua-driver/scripts/install-local.sh --require-stable-signing` only when no active client is using the local driver. Preserve the designated signing requirement and macOS Accessibility/Screen Recording grants; verify `select_text` and exact-window tests before switching.
4. Install the frozen Node runtime with `python3 scripts/install-upstream-runtime.py --root "$HOME/Library/Application Support/CompanionComputerUse/installed/upstream" --node /usr/local/bin/node --driver /Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local` and run the installed `bootstrap.py --check`. The installer checkpoints previous profiles and only affects **future** child process launches. Do not forcibly terminate active CUA sessions.
5. Run fixture and signed-app acceptance (focus, typing, selection, click, scroll, Stop/reconnect) before declaring production readiness. Note the outcome of each separately. Do not grant wider app permissions, foreground, coordinates or browser scope implicitly.

## MCP tools

| Tool              | Scope                                                |
| ----------------- | ---------------------------------------------------- |
| `js`              | Run persistent JavaScript against native CUA         |
| `js_reset`        | Reset state, fence future input, await exact cleanup |
| `get_status`      | Read status and desktop admission metadata           |
| `release_control` | Explicit standalone controller retirement            |

Oko advertises only `cua_repl_js` and `cua_repl_js_reset` to its agent. Host-controlled turns are granted/revoked outside model arguments. A normal standalone client releases its desktop ownership explicitly or on idle expiry.

Start with `await cua.rewriteDocumentation()` to read the runtime's installed capability contract. Bind an exact window, then choose structured AX, screenshot or both. Bound actions return native results and support explicit targets, native click options, double-click and key arrays. Paste, drag and held-input aliases are absent; foreground requests refuse. **Coordinate input defaults to denied** and is not enabled as part of this cleanup.

The JavaScript evaluator does not load Node modules.

## Reliability and diagnostics

Each native request has a bounded correlation trail, a native-operation receipt (where available), and a classified outcome. Transport success does not prove an application effect. Stop/reset prevent new input; already delivered input must be verified before any retry.

**P5 evaluator reliability:** see [`docs/computer-use/COMPUTER_USE_P5_JS_RUNTIME_RELIABILITY_PLAN.md`](../docs/computer-use/COMPUTER_USE_P5_JS_RUNTIME_RELIABILITY_PLAN.md). The source-only suites `tests/p5-repl-contract.test.mjs`, `tests/p5-failure-origin.test.mjs`, and `tests/p5-repl-correctness.test.mjs` cover real REPL wrapping, supervised worker errors, parser ambiguity, and synthetic native delivery. P5.1 adds an optional, allowlisted `structuredContent.failureOrigin` object (`kind`, `stage`) on failed JS cells. It **does not** replace `structuredContent.error` or its delivery/cleanup/recovery contract. The same closed metadata is recorded on `execution_end` in the backend diagnostics, without raw source or exception messages. P5.2 preserves strict directives and standalone named declarations, rejects declarations that would overwrite helper bindings, and no longer repairs malformed outer-parenthesized statements. Historical errors that lack evidence remain unclassified; source checks alone are not signed-desktop acceptance.

**P5.3 worker lifecycle:** `tests/p5-worker-lifecycle.test.mjs` exercises an actual forked evaluator against a synthetic native provider. Timers are scoped to an execution and removed on completion. Uncaught timer callbacks and unhandled promise rejections during suspended executions now fence the worker immediately, retire its kernel, and retain native-effect certainty. The parent also retires on authorization loss rather than ignoring a worker completion until timeout. These are source/runtime changes, not a signed installed-app verification or a license to replay uncertain input.

**Deferred promise ownership:** a cell cannot leave unresolved evaluator-owned promises behind for a later cell to resume. Completion detects outstanding realm promises (including native `async`/`await` continuations) and retires that worker with a visible error before accepting another cell. This deliberately loses that kernel's bindings rather than allowing old callbacks to mutate later state. Ordinary fully settled promises and synchronous bindings remain persistent. Await the work you intend to keep; do not depend on detached background promises spanning cells. The source regression is not signed desktop acceptance.

**P5 resource budgets:** execution timeout is capped at 90 seconds and submitted code at 256 KiB (UTF-8). Each text output is limited to 128 KiB, aggregate text to 1 MiB, each image to 2 MiB decoded, aggregate image bytes to 4 MiB, evaluator IPC messages to 12 MiB, evaluator-to-native requests to 1 MiB, and the final result to 8 MiB. Excess output/IPC retires the worker and reports a tool failure rather than forwarding oversized data to the Swift transport. Native delivery certainty is preserved if any input was already dispatched. The worker has a 256 MiB V8 old-space ceiling and a 512 MiB RSS watchdog sampled every 250 ms; the RSS watchdog is not a strict OS memory reservation, and V8 heap limits do not cap external allocations. These limits require validation with real desktop screenshots before release.

**P5 seeded fault-injection regression:** `tests/p5-fault-injection.test.mjs` runs real forked evaluator workers with an independent synthetic native provider. Fixed seeds permute admission outcomes (including missing receipts and caught uncertain failures), Stop/reset/crash/forced-completion during an in-flight native operation, late responses and recovery. A separate model checks persistent REPL bindings across successful, failed, reset and abandoned-promise cells. Each test prints its seed and scenario index. Run `npm run test:unit` for the standard CI corpus; to explore/reproduce another ordering, run `P5_FAULT_SEED=0x1234 node --test --test-concurrency=1 tests/p5-fault-injection.test.mjs` after `npm run build`. These are synthetic source tests, not proof of native macOS delivery or signed desktop acceptance.

**P5.4 frozen candidate preflight (not signed desktop acceptance):** after staging an isolated runtime with `scripts/install-upstream-runtime.py`, run `node scripts/p5-staged-smoke.mjs /absolute/private/installed/upstream/connection.json`. It verifies every frozen file hash and the pinned Node/driver hashes, then executes the **frozen** worker with a synthetic provider. Its four scenarios cover strict declarations, timer retirement, bounded failure classification, and uncertain native delivery with no automatic replay. It never opens the native driver or takes desktop control. A green result cannot certify a signed Oko fixture run: compare the **installed** backend release to the staged release, require an unlocked console and a fresh independent fixture oracle, and keep the signed GUI gate explicitly incomplete otherwise. See the P5 plan's acceptance record.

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
