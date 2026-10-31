# OpenClaw browser adapter experiment — 30 October 2026

## Decision

**Continue with OpenClaw's public browser API as the maintained backend candidate. Keep the installed Companion browser backend until the remaining gates pass.** The persistent REPL does not require our own CDP relay or a generic Playwright connection to OpenClaw. The exploratory adapter demonstrates that boundary with real Chrome effects.

This is a source prototype, not a deployed migration or a declaration that either implementation is universally more reliable. OpenClaw's public API uses snapshot references; it is not a drop-in implementation of our Playwright locator facade. Accept that explicit API difference instead of cloning private OpenClaw modules or maintaining another authentication/transport implementation.

The strongest outstanding product gap is exact **current tab in the focused Chrome window**. The prototype refuses to infer it from URL, title or an `active` field. Download acknowledgement also fails after Chrome actually saves the file. An earlier relay-owner disconnect remains unexplained despite successful subsequent Stop/recovery trials.

## Implemented boundary

```text
Existing trusted host turn/lease
  → existing persistent JS evaluator (cua_repl_js)
  → explicit browser/tab reference facade
  → OpenClawBrowserProvider
  → authenticated loopback public browser HTTP API
  → OpenClaw extension relay and its Playwright action engine
  → existing Chrome profile and disposable fixture tabs

Native app calls → existing CuaDriver path (unchanged)
```

Bindings survive tool calls within the same authorized turn. Retirement clears bindings; a new turn must reacquire the target. A persistent browser service is separate from persistent JavaScript variables.

Source is in `/Users/aryaveer/Projects/companion-computer-use`, not the upstream Cua checkout:

| File | Responsibility |
|---|---|
| `src/openclaw-browser-provider.ts` | Loopback/token boundary, exact target aliases, snapshot refs, public routes, uncertainty fencing, retirement |
| `src/browser-contract.ts` | Strict request schema and honest runtime documentation |
| `src/browser-facade.ts` | Persistent browser/tab objects; explicit ref API |
| `src/server.ts` | Opt-in backend selection; existing default preserved |
| `src/runtime.ts`, `src/diagnostics.ts` | Action receipts, truthful delivery after later JS errors, content-free action labels |
| `tests/openclaw-browser-provider.test.mjs` | Adapter/evaluator/lifecycle/diagnostic checks |
| `scripts/openclaw-api-acceptance.mjs` | Real MCP/REPL trials with an independent fixture oracle |
| `scripts/openclaw-api-lab.py` | Fresh private API service per scenario, exact release check, bounded process cleanup |
| `tests/fixtures/openclaw-parity.py` | Disposable form, cross-origin iframe, upload, dialog, download, popup and Stop checkpoint |

The ordinary Playwright provider explicitly refuses OpenClaw requests. It does not silently fall back to another browser controller. No upstream Cua source or OpenClaw runtime source was modified for this prototype.

## Frozen inputs and authority

- OpenClaw package/build metadata: `2026.10.8`, commit `dc2523e5a5c7a309517fd7fa834add938231d526`, build timestamp `2026-10-27T05:21:21.733Z`.
- Pinned package: `/Users/aryaveer/.local-system/scratch/2026-10-29/openclaw-isolated/node_modules/openclaw`.
- Test Node: `/Users/aryaveer/.local-system/scratch/2026-10-29/isolated-node/bin/node`, `24.22.1`.
- Running Google Chrome version read locally: `156.0.8078.49`. Trials use its existing extension-connected profile; mutations are restricted to unique disposable localhost fixtures. Loaded extension code identity was not independently attested in this experiment.
- API Gateway: new private state/configuration and random bearer token, numeric loopback only; localhost fixture allowlist, legacy relay authentication disabled, no global installation or default configuration changes.
- Existing authenticated relay at loopback port `18799` was borrowed through OpenClaw's supported owner connection. Its credentials were read in place, never printed or copied into the repository. Existing relay/config hashes were checked unchanged.
- Each trial checks for an active production desktop lease but uses a private trial lease. This is not a signed Companion/production controller-handoff qualification.
- Reports record source/compiled adapter hashes. Package version/commit metadata is not a complete binary or dependency supply-chain attestation.

## Exploratory capability matrix

These are controlled fixture observations, not the ten exploratory/thirty final paired-reference acceptance corpus. No Codex reference was driven in these trials.

| Capability | Evidence and status |
|---|---|
| Persistent JavaScript state | Passed between real MCP cells; retirement/fresh turn clears old objects |
| Existing tab acquisition | Passed when a subsequent turn reacquired the same disposable tab by exact inventory ID |
| Duplicate URL/title isolation | Passed: different target IDs retain different form values |
| Background form actions | Passed: Unicode text, select, checkbox and submit; independent events and unchanged active-tab IDs during the input sequence |
| Cross-origin frame input | Passed using embedded refs from the main snapshot; independent frame event |
| Separate frame-scoped snapshot | Failed: public endpoint returns a CDP `Target.attachToTarget` / `No target with given id found` error. Preserve as a separate unsupported/unqualified path |
| JavaScript confirm | Passed using the exact pending ID under `browserState.dialogs.pending` and the public dialog hook; fixture records `accepted:true` |
| Buffer upload | Passed: exact Unicode bytes and basename independently verified |
| Popup action | Passed after discovery/acquisition; the lab discovers it by its unique fixture nonce. Exact parent relationship is **not** proved |
| Download | **Acknowledgement failed:** both REPL and direct public `/download` time out. Chrome nevertheless saves the exact expected bytes. No automatic retry or duplicate download is attempted |
| Pending-action Stop | Passed in the latest controlled trials: host cleanup receipt, zero late click after enabling the control, old lease refused, fresh turn reacquires the tab and produces exactly one intentional click |
| Exact focused current tab | Unavailable: multi-window focus identity is not established by the public inventory used here |
| Borrowed user-tab closure | Intentionally refused; explicit trusted close authorization is not implemented in this prototype |
| Stale local snapshot/foreign refs | Automated refusal checks pass. External navigation races and full document-identity parity remain unqualified |
| Crash/reconnect/extension reload | Not qualified. An earlier lost relay-owner connection is retained as a recovery gap |
| Signed Companion Stop/Force Stop | Not tested for this adapter; no application was rebuilt or switched |
| General hover/drag, screenshots, navigation/history, broader sites | Not qualified through this adapter; do not inherit claims from upstream's broader catalog |

Background input does not prove tab creation preserves the user's original foreground selection. The runner measures input selection after fixture creation. JXA is used for metadata comparison and exact disposable cleanup, never as a scored page-action fallback.

## Stop ownership and observed failures

A fetch abort only ends our wait. The default `client-only` mode retains an uncertainty fence after interrupted mutation and sends no profile Stop. It cannot claim a clean handoff.

The trusted `exclusive-profile` mode is permitted only for a browser API service/profile owned by this host. It fences new requests, aborts local work, verifies an attach-only extension profile, sends documented `POST /stop`, checks the exact receipt, drains pending calls, then permits a new generation. It must not target a general shared Gateway. A receipt cannot retract effects Chrome already admitted, including downloads.

One initial owned-service Stop returned a confirmed receipt, followed later by `Relay owner connection unavailable` on status and inventory. That process was retained for diagnosis and then retired. Later fresh-service trials recovered successfully within the same Gateway after Stop. Their success does not explain or erase the earlier failure. Upstream owner/relay transition instrumentation is needed before production recovery can be called reliable.

The pending Stop experiment starts a click on an observed disabled button, requests Stop, then enables the button only after acknowledgement. No late click is observed during a one-second window. Native locator admission is not independently instrumented; this proves the stated sequence, not arbitrary cancellation or rollback.

Corrections made during the experiment:

1. The optional frame selector must request role refs; the upstream aria snapshot route rejects frame selectors. This corrected adapter request still exposed a separate CDP frame failure.
2. The dialog runner initially looked at the wrong response field. That was a runner defect, corrected before the successful acceptance trial; it was not evidence that dialog acceptance failed upstream.
3. Owned cleanup must drain aborted requests before clearing uncertainty. A delayed request can otherwise restore uncertainty after the receipt. Targeted ordering tests cover this.
4. OpenClaw input must participate in the existing delivery accounting. A successful type followed by a JS error now reports `dispatched`, rather than `not_dispatched`. Diagnostics retain only closed action names, not page text or tokens.

## Evidence

- Backend automated build/suite: **481 passed, zero failures/skips**, `/private/tmp/companion-openclaw-final-all-tests.log`. This includes 19 OpenClaw-specific checks, not 481 live browser trials.
- Broad fixture workflow: `/private/tmp/companion-openclaw-normal-67YXvx/report.json` and final-build rerun `/private/tmp/companion-openclaw-normal-a5b4Ne/report.json`. Both retain the separate frame-selector failure while form/upload/popup effects pass.
- Clean dialog/download/Stop series: `/private/tmp/companion-openclaw-api-lab-boel1o1a/summary.json`.
- Direct download diagnosis, embedded-frame proof and three repeated Stop/recovery trials: `/private/tmp/companion-openclaw-api-lab-6ka_sn8j/summary.json`.
- Final source/build hashes and listener-cleanup verification: `/private/tmp/companion-openclaw-api-lab-4t5l5dq5/summary.json`; normal workflows, embedded-frame refs, dialog and Stop/recovery were rerun. The normal scenario retains its separate frame-selector failure.
- Exact public download failure: `/private/tmp/companion-openclaw-download-api-JMfdMb/direct-download-api.json`; independent request event and browser-managed file evidence are adjacent. Response: HTTP 500, `Timeout waiting for download`.
- Download side effects: both `download-167DyQ` and `download-api-JMfdMb` roots contain `download-side-effect-evidence.json` and their exact receipt files. Those generated files were moved out of the user's Downloads folder; other files were untouched.
- Original owned Gateway retirement: `/private/tmp/companion-openclaw-prototype-ufa7iye5/cleanup.json`.
- Failed runs, including the dialog-runner error and later environment failure, remain under `/private/tmp/companion-openclaw-*`; they are not counted as successful feature trials.

Five latest recovery trials passed, including the final-build rerun. The four successful recovery trials before that rerun had Stop receipts around 512–516 ms and fresh-turn reacquisition plus input around 670–719 ms. These are exploratory per-run timings, without matched reference/coldness/model controls. They establish neither p95 nor a performance comparison.

Private temporary evidence can expire. No credentials, generated evidence, binaries or build outputs were added to Git. Browser changes remain uncommitted.

## Reproduce the isolated lab

Build the existing backend checkout, then explicitly supply the already installed pinned runtime and existing paired relay:

```sh
cd /Users/aryaveer/Projects/companion-computer-use
npm test
python3 scripts/openclaw-api-lab.py --run \
  --package-dir /Users/aryaveer/.local-system/scratch/2026-10-29/openclaw-isolated/node_modules/openclaw \
  --node /Users/aryaveer/.local-system/scratch/2026-10-29/isolated-node/bin/node \
  --relay-state /Users/aryaveer/.local-system/scratch/2026-10-29/oc-state \
  --relay-port 18799 \
  --scenario normal --scenario frame --scenario dialog --scenario download --scenario stop
```

The launcher starts a fresh owned API Gateway per scenario, runs actual MCP/REPL cells, preserves failures, retires its own process, removes its API token and checks shared configuration/credential hashes. Its nonzero result is expected while the separate frame snapshot or download scenario fails. A fresh service between scenarios isolates experiments; recovery within the Stop scenario must work without restarting that service.

Low-level opt-in configuration is `COMPANION_CUA_BROWSER_MODE=openclaw-api` with explicit `COMPANION_CUA_OPENCLAW_URL`, `_TOKEN_FILE`, `_PROFILE`, `_VERSION`. `COMPANION_CUA_OPENCLAW_OWNED_SERVICE=1` additionally asserts exclusive host ownership; the experiment's launcher supplies it only to its private service. These variables are not installed Companion settings.

Example agent surface after trusted admission:

```js
var browser = await cua.getBrowser({id: 'chrome'});
var rows = await browser.tabs.list();
var tab = await browser.tabs.get(rows[0].id); // select intended exact ID first
var state = await tab.getState({emit: false});
// Find the intended ref in this state; use tab.type(ref, text), click(ref), etc.
```

No `tab.playwright` facade or implicit current-tab selection is advertised.

## Remaining work in priority order

1. Resolve exact focused-window/current-tab metadata through a supported upstream API/extension change, without URL/title matching or opening a replacement page. Prove duplicate URLs across multiple windows and tab switches.
2. Reproduce the download acknowledgement failure upstream using the retained direct public request and exact browser-side file effect. Verify completion/receipt, interrupted transfer and cleanup; do not mask a timeout with automatic replay.
3. Investigate the intermittent relay-owner retirement failure; test normal turn end, Stop, disconnect, extension reload and fresh admission on the same long-lived service. Preserve uncertainty on failures.
4. Decide whether the successful main-snapshot frame refs meet ordinary workflows; separately qualify frame-scoped observation, nested frames and frame navigation. Qualify exact popup parent identity, external navigation/stale refs and explicitly authorized borrowed-tab closure.
5. After those gates, add owned service startup/shutdown to Companion and run signed host Stop/Force Stop/reconnect acceptance. Reproduce the existing backend's fixtures on frozen builds before switching the installed default. Website permissions and `/context` remain deferred by the user's scope decision.

Maintain one host adapter and tests while contributing transport/engine fixes upstream. Keep the custom backend as rollback during qualification; retire duplicate implementation after the replacement passes. There is no justification yet for rebuilding another extension/relay, importing OpenClaw private modules, or enabling this unqualified backend by default.
