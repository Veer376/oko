# Computer Use — Mac Voice Companion module

A native macOS computer-use MCP service built around the upstream **CuaDriver**, maintained inside the Mac Voice Companion repository under `ComputerUse/`. The service remains a **separate process** from the Swift application. It provides a persistent, isolated JavaScript REPL, native accessibility observations and actions, authenticated host turns, cancellation, and bounded diagnostic events.

**Installed production scope:** Native macOS unless the explicitly configured
Playwright Extension token flow is installed. The browser integration is under
qualification in the playwright-current-tab worktree; see
../docs/BROWSER_SETTINGS_TOKEN.md. It uses the pinned official
@playwright/mcp@0.0.84 provider with macOS Keychain, not OpenSky or a custom
relay. An unconfigured installation continues using native CUA.

## Architecture

```text
Mac Voice Companion (two agent-facing tools)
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

**Authoritative native-driver source: [`Veer376/cua`](https://github.com/Veer376/cua)**, pinned at `dc65afd44` (published at `companion/driver-baseline`) in `sources.lock.json`. The checkout is `vendor/veer376-cua/`; the historical `vendor/cua/` checkout is no longer needed. `scripts/prepare-sources.py` verifies the exact repository, commit and clean state; `scripts/native_build_manifest.py` records the same source identity. The archived `patches/native-identity.patch` targeted an older fork and is NOT applied. All future fixes, `select_text` changes and chosen upstream PRs must first land as reviewed commits in `Veer376/cua`, then update the source pin explicitly. Do not use any automatic upstream product downloader or switch to `trycua/cua` / `tanishqkancharla/cua` on failure.

**The only accepted installed driver:** `/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local` (bundle `com.trycua.driver.local`), signed with a stable identity. The installer and bootstrap fail closed on the official `CuaDriver.app` and require the selected local driver to advertise `select_text`. This enforces a driver _identity and capability policy_, not cryptographic proof of a specific source commit for an already-installed binary; exact source-to-binary provenance requires a build manifest created in the same validated source build. The service **does not auto-launch or grant** a native driver.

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

Mac Voice Companion advertises only `cua_repl_js` and `cua_repl_js_reset` to its agent. Host-controlled turns are granted/revoked outside model arguments. A normal standalone client releases its desktop ownership explicitly or on idle expiry.

Start with `await cua.rewriteDocumentation()` to read the runtime's installed capability contract. The adapter supports native app discovery, exact-window observations, screenshots, supported accessibility actions and text selection when advertised by the driver. Paste, drag and modified/held input are explicitly unavailable through this upstream adapter. **Coordinate input defaults to denied** and is not enabled as part of this cleanup.

The JavaScript evaluator does not load Node modules.

## Reliability and diagnostics

Each native request has a bounded correlation trail, a native-operation receipt (where available), and a classified outcome. Transport success does not prove an application effect. Stop/reset prevent new input; already delivered input must be verified before any retry.

**P5 evaluator reliability:** see [`docs/COMPUTER_USE_P5_JS_RUNTIME_RELIABILITY_PLAN.md`](../docs/COMPUTER_USE_P5_JS_RUNTIME_RELIABILITY_PLAN.md). The source-only suites `tests/p5-repl-contract.test.mjs`, `tests/p5-failure-origin.test.mjs`, and `tests/p5-repl-correctness.test.mjs` cover real REPL wrapping, supervised worker errors, parser ambiguity, and synthetic native delivery. P5.1 adds an optional, allowlisted `structuredContent.failureOrigin` object (`kind`, `stage`) on failed JS cells. It **does not** replace `structuredContent.error` or its delivery/cleanup/recovery contract. The same closed metadata is recorded on `execution_end` in the backend diagnostics, without raw source or exception messages. P5.2 preserves strict directives and standalone named declarations, rejects declarations that would overwrite helper bindings, and no longer repairs malformed outer-parenthesized statements. Historical errors that lack evidence remain unclassified; source checks alone are not signed-desktop acceptance.

**P5.3 worker lifecycle:** `tests/p5-worker-lifecycle.test.mjs` exercises an actual forked evaluator against a synthetic native provider. Timers are scoped to an execution and removed on completion. Uncaught timer callbacks and unhandled promise rejections during suspended executions now fence the worker immediately, retire its kernel, and retain native-effect certainty. The parent also retires on authorization loss rather than ignoring a worker completion until timeout. These are source/runtime changes, not a signed installed-app verification or a license to replay uncertain input.

**Deferred promise ownership:** a cell cannot leave unresolved evaluator-owned promises behind for a later cell to resume. Completion detects outstanding realm promises (including native `async`/`await` continuations) and retires that worker with a visible error before accepting another cell. This deliberately loses that kernel's bindings rather than allowing old callbacks to mutate later state. Ordinary fully settled promises and synchronous bindings remain persistent. Await the work you intend to keep; do not depend on detached background promises spanning cells. The source regression is not signed desktop acceptance.

**P5 resource budgets:** execution timeout is capped at 90 seconds and submitted code at 256 KiB (UTF-8). Each text output is limited to 128 KiB, aggregate text to 1 MiB, each image to 2 MiB decoded, aggregate image bytes to 4 MiB, evaluator IPC messages to 12 MiB, evaluator-to-native requests to 1 MiB, and the final result to 8 MiB. Excess output/IPC retires the worker and reports a tool failure rather than forwarding oversized data to the Swift transport. Native delivery certainty is preserved if any input was already dispatched. The worker has a 256 MiB V8 old-space ceiling and a 512 MiB RSS watchdog sampled every 250 ms; the RSS watchdog is not a strict OS memory reservation, and V8 heap limits do not cap external allocations. These limits require validation with real desktop screenshots before release.

**P5 seeded fault-injection regression:** `tests/p5-fault-injection.test.mjs` runs real forked evaluator workers with an independent synthetic native provider. Fixed seeds permute admission outcomes (including missing receipts and caught uncertain failures), Stop/reset/crash/forced-completion during an in-flight native operation, late responses and recovery. A separate model checks persistent REPL bindings across successful, failed, reset and abandoned-promise cells. Each test prints its seed and scenario index. Run `npm run test:unit` for the standard CI corpus; to explore/reproduce another ordering, run `P5_FAULT_SEED=0x1234 node --test --test-concurrency=1 tests/p5-fault-injection.test.mjs` after `npm run build`. These are synthetic source tests, not proof of native macOS delivery or signed desktop acceptance.

**P5.4 frozen candidate preflight (not signed desktop acceptance):** after staging an isolated runtime with `scripts/install-upstream-runtime.py`, run `node scripts/p5-staged-smoke.mjs /absolute/private/installed/upstream/connection.json`. It verifies every frozen file hash and the pinned Node/driver hashes, then executes the **frozen** worker with a synthetic provider. Its four scenarios cover strict declarations, timer retirement, bounded failure classification, and uncertain native delivery with no automatic replay. It never opens the native driver or takes desktop control. A green result cannot certify a signed Companion fixture run: compare the **installed** backend release to the staged release, require an unlocked console and a fresh independent fixture oracle, and keep the signed GUI gate explicitly incomplete otherwise. See the P5 plan's acceptance record.

```sh
python3 scripts/diagnostics.py --directory "$HOME/Library/Application Support/CompanionComputerUse/diagnostics" summary
```

No raw text, credentials, screenshots or evaluated JavaScript are included in normal metadata events. The diagnostic recorder must not change authorization, execution or cleanup outcomes.

## Quality gates

### Experimental official Playwright browser bridge (source-only, opt-in)

The JS evaluator now has a **single agent-facing API** for native and browser
operations. Native CUA remains the default: `await cua.getApp(name)`. Optional
browser actions use `cua.browser` through the same `cua_repl_js` tool:

```js
nodeRepl.write(await cua.browser.tabs({ action: 'list' }));
await cua.browser.navigate('https://example.com');
nodeRepl.write(await cua.browser.snapshot());
await cua.browser.type('#search', 'example');
await cua.browser.click('button[type=submit]');
nodeRepl.write(await cua.browser.snapshot()); // independent observation
```

**Default safety boundary:** In `isolated` mode this is a disposable **Chrome
profile owned by official Playwright MCP 0.0.84**, not the person's Chrome
account or current tab. The browser API fails closed unless a tested CLI is
explicitly configured. The
source-only development bootstrap accepts
`COMPANION_OFFICIAL_PLAYWRIGHT_CLI=/absolute/path/to/@playwright/mcp/cli.js`
and `COMPANION_OFFICIAL_PLAYWRIGHT_MODE=isolated`. It verifies that the
adjacent manifest is `@playwright/mcp@0.0.84`; it never invokes floating
`npx@latest`. The installed signed runtime and
`CompanionComputerUse/installed/upstream/connection.json` **do not enable
this feature**. No native-driver identity or TCC permissions are modified.
No everyday Chrome attachment, CDP access to a personal profile, background
extension mode or borrowed-tab closure is available through this default path.

The new `cua.browser.currentTab()` is also available in **source-only,
test-profile-scoped `paired_test` mode**. It prefers the immutable Chrome
document captured at Companion's voice shortcut, carried over the trusted
host-control channel and revoked when the turn ends. Without that record it
reads the presently focused Chrome document through a bounded native AX
helper. The experimental extension must be approved separately in its
dedicated local scratch profile. Native CUA remains the default. Tab selection
and creation are disabled in paired mode; ordinary tab enumeration reveals
only the invocation tab, not the extension's full browser tab catalogue.
This does **not** imply that signed Companion or the user's normal Chrome
profile have been paired or granted access.
See [implementation, test evidence and open release gates](../docs/BROWSER_CURRENT_TAB_INTEGRATION.md).

This adapter owns exactly one official MCP worker per CUA connection. The
existing turn/lease/generation admission fence serializes browser and native
operations. Stop/reset retires the worker and makes late responses unavailable;
an already delivered effect must still be treated as potentially uncertain.
Playwright diagnostic artifacts go to a private temporary directory removed
when the worker retires. Input is limited to strict supported methods
(`tabs:list/select/new`, `navigate`, `snapshot`, `click`, `type`);
HTTP(S) URLs only. A returned success is an MCP **delivery receipt**, not
independent proof that a requested page effect occurred.

Run the real-browser source acceptance using a disposable local fixture and
the pinned CLI:

```sh
npm run build
COMPANION_PLAYWRIGHT_TEST_CLI=/absolute/path/to/@playwright/mcp/cli.js \
  node --test --test-timeout=25000 tests/official-playwright.test.mjs
```

Before signed release: vendor/verify a redistributable published Playwright
release, update the frozen installer manifest, verify current-tab attachment
and exact user approval using a released extension, prove background behavior,
test Stop/Force Stop and reconnection in the signed GUI, then obtain explicit
approval to enable Chrome pairing. `--no-tab-group` and `--background`
remain unavailable in the published 0.0.84 CLI, so neither is silently assumed.
See [the official extension QA report](../docs/OFFICIAL_PLAYWRIGHT_EXTENSION_QA_2026-11-07.md)
for verified real-browser results, the official upstream no-tab-group trial,
and the reproducible background-click limitation.

- `npm run format` / `npm run format:check`: deterministic formatting of owned JavaScript, TypeScript, JSON, and Markdown.
- `npm run lint`: TypeScript lint rules; `npm run typecheck`: static types.
- `npm run test:unit`: isolated Node tests; `npm run test:python`: installation and provenance tests.
- `npm run check`: full local quality gate, also run by the monorepo's Computer Use CI workflow. The parent repository manages its own Git hooks.
- `uvx --from ruff==0.14.1 ruff format --check scripts/*.py tests/*.py`: Python formatter gate.

Native signed/permissioned acceptance uses **explicit, isolated fixtures**, never the ordinary unit-test gate. See `docs/ARCHITECTURE.md`, `docs/UPSTREAM_NATIVE_REPL.md`, and `AGENTS.md`.

## History

The former separate backend's history was imported by Git subtree, with archival research commit `2598725` and original `chatgpt/c01` worktree still recoverable from that checkout. Importing source does not change the installed runtime or existing users' profiles. Installed artifacts remain independently frozen and validated.
