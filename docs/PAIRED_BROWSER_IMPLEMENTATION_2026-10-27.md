# Paired Chrome implementation — 27 October 2026

This is the implementation/evidence checkpoint for the [agreed scope](BROWSER_EXTENSION_INTEGRATION_PLAN.md). Browser work remains uncommitted. The native CuaDriver integration remains the committed baseline; the installed browser trial is recorded below and does not establish completion of all release gates.

Latest installed runtime: **`a444f26409b3709fc2a1`**, native-messaging connector **`51652561ad4f6df67f80`**. The signed Companion image is unchanged. Event-driven discovery and its installed qualification are recorded at the end; earlier release IDs below are historical evidence.

## Implemented path

```text
cua_repl_js → existing host turn authority → paired browser provider
            → authenticated local CDP relay → Companion Browser extension
            → exact Chrome tab / child session → unchanged Playwright engine
```

Chrome launches a thin native-messaging host for pairing and endpoint discovery. That host does not execute browser actions. One chosen profile is paired to the distinct extension identity `acgonpobdobmgcblojlcifijldkcgnbe`. Discovery covers ordinary supported tabs without grouping or attaching every tab. Exact acquisition uses Chrome tab ID and verifies its CDP target; URL/title matching is not the runtime identity mechanism.

`browser.tabs.current()` resolves selection when called, returns a pinned handle and emits the initial observation. It truthfully distinguishes focused versus last-focused Chrome-window selection. `/context` and invocation-time tab capture remain deferred. New tabs are explicit operations. Reset/Stop retire owned debugger targets and JS handles, preserving physical tabs. Existing-tab closure remains protected pending the trusted human-intent path.

Source owners are in the adjacent [backend repository](/Users/aryaveer/Projects/companion-computer-use): `src/paired-relay.ts`, `paired-extension-provider.ts`, the existing browser contract/provider/facade, `browser-extension/`, and the native-host installer/scripts. CuaDriver is still the native application executor; its browser implementation has not been substituted silently.

## Provenance and compatibility corrections

The forked extension/relay subset is adapted from Microsoft Playwright **1.64.1**, commit `cfe490d941f992655948eee8fd4fd94e1c4234bf`. Unchanged upstream sources, license and notice are retained in `browser-extension/upstream/`; `source-lock.json` records the hashes. Those retained source hashes were independently verified. Playwright's locator/action engine is unchanged.

Two demonstrated corrections belong to our integration:

- **Frame initialization ordering:** real Chrome's extension events arrived before the corresponding frame-tree command reply. Playwright registers renderer listeners after that reply; the early default execution contexts were missed even though later isolated-world observations worked. The relay now waits for the queued frame-tree response before enabling Runtime on page/iframe sessions. Stop rejects that wait without later dispatch. Failed trials remain retained.
- **Stop during a JavaScript dialog:** a native input response can remain pending while a dialog is open. Waiting for all commands before handling the dialog deadlocked retirement. The extension now fences first, dismisses only its exact owned root/child-session dialogs on an independent cleanup lane, drains pending work, releases owned input/focus state and detaches. Cleanup failure retains the fence for exact-owner retry.

These findings do not establish a defect in Playwright's engine. A separate ordinary headless Playwright/Chrome experiment showed occasional nested-frame hit-testing failures despite successful click calls; that evidence is retained as an independent limitation, not counted as a relay correction.

## Controlled live evidence

All profile actions used disposable local fixture pages. Chrome was not restarted; the stock Playwright extension/token, browser privacy settings and TCC grants were unchanged. The user loaded, paired and reloaded Companion Browser explicitly.

| Trial | Outcome and retained evidence |
|---|---|
| Existing tabs, identical URLs, background Unicode DOM input and screenshot | Seven checks passed through real MV3/native messaging/MCP; sibling target unchanged, fixtures closed. `/private/tmp/companion-live-extension-xgoQud/report.json` |
| Current tab, locator-wait Stop, fresh-turn recovery | Four checks passed; zero post-acknowledgement clicks from the retired turn, cleared bindings, exact reacquisition. User closure independently confirmed. `/private/tmp/companion-current-stop-bduyfX/report.json` |
| Nested cross-origin frames | Four checks passed after the ordering correction; leaf and middle effects independently recorded, stale frame input refused after reload, exact fixture closed. `/private/tmp/companion-frames-live-avBU48/report.json` |
| Dialog, upload, Stop and recovery | Sequential dialog handoff, explicit prompt response after a three-second pause, Unicode file contents/MIME verified at the target, owned-dialog dismissal and fresh-turn recovery passed. Host cleanup acknowledged in one observed trial; this is not a latency distribution. User fixture closure independently confirmed. `/private/tmp/companion-dialog-upload-live-paSBpr/report.json` |

The initial creation-readiness trial and three failed frame trials are historical failures, not passes. The first creation test's old `fixtureCleanupConfirmed` field was overly optimistic if creation failed before the receipt; its report must be qualified. The harness now counts attempted versus acknowledged creations and refuses to confirm cleanup when creation provenance is uncertain. The user manually closed that earlier fixture; no independent closure oracle was retained for that first failed run.

## Workflow surface and remaining limits

- Exact frame inventory and `tab.frame(id).playwright` pin both main and frame document generations. Main navigation expires frame views; child navigation/detachment expires its own views and descendants.
- `tab.getJsDialog()` / `handleJsDialog(id,{accept,promptText?})` use exact dialog objects. A dialog-producing action emits `dialog_pending` and retains its input resources; unrelated input is fenced until resolution/settlement. Normal execution does not silently accept or dismiss dialogs. The default two-second **active-time** budget now pauses for the exact open dialog; every action retains a finite 30-second ceiling. An independent relay command deadline is 45 seconds, allowing the action ceiling plus bounded drain time. The frozen runtime passed a real MV3 trial with a 17-second pause, prompt acceptance, Unicode upload and owned fixture cleanup: `/private/tmp/companion-dialog-upload-live-Wv3fli/report.json`. A separate owned-headless trial exercised real 30-second expiry, exact-dialog recovery, old-locator rejection and fresh observation: `/private/tmp/companion-dialog-budget-engine-N4TGlA/report.json`. Expiry cannot retract an already admitted Chrome command; uncertain results expire observation tokens and require a fresh exact snapshot.
- `locator.setInputFiles([{name,mimeType,bytes}])` accepts up to 16 explicit files and 1 MiB total. It does not add arbitrary host-path reads. Upload effects can themselves enter the same dialog lifecycle.
- Download monitoring can use exact-tab Page events without changing browser download behavior. Those events provide GUID/frame attribution and completion, but **not the saved local path**. Matching Chrome download records by URL/time is not exact attribution. `Page.setDownloadBehavior` was demonstrated to affect other tabs in the browser context and is excluded from this integration. Saved-file workflows remain incomplete.
- App-scoped warm MCP transport is installed and passes 43 focused checks plus the broader 471 Swift/11 Python suite; see [connection lifetime](COMPUTER_USE_WARM_TRANSPORT.md). The running signed image is `ABB0A422-D1E3-3EAB-B88D-C1E2A6A59ACC`; its designated requirement matches the previous app. Installed-profile controller handoff evidence is recorded below.
- Existing user-tab closure, saved downloads, signed GUI Stop/Force Stop acceptance and the remaining Gate 1/2/3 scenarios remain release work. Popup discovery and the signed rollout have passed the bounded trials below. Multi-profile/incognito, website-grant UI and `/context` remain deferred as agreed.

## Popup investigation history and optional supported route

The failures and intermediate states in this section predate the installed trial below; they are retained as history, not the current installation status.

Real fixtures demonstrated that Chrome's tab-strip `openerTabId` could name a different tab from the page that executed `window.open`. A candidate CDP opener lookup then refused because the extension transport did not allow its global target-metadata query. Both failures remain retained; popup discovery is not counted as a live pass.

The next candidate uses Chrome's dedicated `webNavigation.onCreatedNavigationTarget` event, which supplies exact source and destination Chrome tab IDs, including source-frame identity. The extension offers an **optional** `webNavigation` permission through its **Enable popup tracking** button; source changes do not grant it. Relationships are bounded to 4,096 entries, expire with extension lifetime/tab closure, reject overflow instead of returning an incomplete list, and cover observed events only. Historical popup relationships before listener startup are unavailable. Results do not establish agent causation or grant closure ownership. Permission-enabled live acceptance is pending. [Chrome event and permission contract](https://developer.chrome.com/docs/extensions/reference/api/webNavigation#event-onCreatedNavigationTarget).

The user attempted enablement and received `Popup tracking permission unavailable.` That was our generic catch message; it does not distinguish a stale loaded Chrome manifest, Chrome request rejection or a reload failure after permission grant. The popup now checks the loaded manifest before requesting, preserves Chrome's bounded exact error, and reports grant-versus-reload failure separately. Four targeted UI tests and the complete **449-test** backend suite pass. The exact new live message is pending; the cause of the permission failure is not yet established. The installed Companion remains on native baseline `1b2cac84e2df9e518e2d` without a browser provider; the signed app and frozen browser candidates have not replaced it. Final inspection found no active desktop lease and zero registered browser endpoints.

Follow-up: the user reported enablement, but the paired live fixture still refused before popup creation. Source tracing established a reachable lifecycle gap: the worker cached its optional permission at startup and depended on the permission-request popup surviving to reload it. The worker now owns grant/removal subscriptions, rechecks Chrome's current permission after asynchronous initialization, activates/deactivates one listener and clears retired tracking state. Inventory exposes bounded grant/API/tracking booleans for the next discriminating observation. The 450-test backend suite passes, including running-worker grant, duplicate notification, removal and late-added notification tests. Live readiness is pending the requested reload; this source correction is not yet a verified explanation of the user's exact environment.

One failed popup trial created its parent before the following discovery call failed, leaving its creation-success flag unset. That test did not establish cleanup; the remaining disposable parent was reported to the user. The runner now attempts cleanup through the exact retained parent variable after partial cell success and refuses to invent creation provenance.

## Chrome debugging indicator

The extension uses `chrome.debugger`, so Chrome owns and displays its debugging notice. It is outside the page DOM and has no extension-level hide option. The implementation releases its attachments on confirmed retirement; Chrome controls the notice's own delayed removal. No silent-debugging startup flag or enterprise policy was enabled to suppress it. [Chromium indicator owner](https://raw.githubusercontent.com/chromium/chromium/main/chrome/browser/extensions/api/debugger/extension_dev_tools_infobar_delegate.cc).

## Initial installed trial — before discovery optimization

The final paired profile independently reported `popupPermission:true`, `popupAPIAvailable:true` and `popupTracking:true` before another fixture was created. The supported navigation-event route then passed exact popup discovery/acquisition, independently verified Unicode DOM input, fixture self-closure and parent/host retirement: `/private/tmp/companion-popup-live-5fKxCN/report.json`. It replaces the unsuccessful tab-strip/global-CDP-query assumptions for the normal permission-enabled route.

Frozen runtime **`e6e25cda98f8f22583dd`** subsequently passed frame and 17-second prompt/upload regressions through its installed bootstrap. Evidence: `/private/tmp/companion-navigation-final-frames.log`, `/private/tmp/companion-navigation-final-dialog.log`. The backend suite passes **450 tests**; native-host/installer checks pass **25 Python tests**. Warm transport passes **43 focused checks**, and the complete app suite passes **471 Swift and 11 Python tests**. These counts are not a replacement for the planned ten-exploratory/thirty-final paired-reference corpus.

The initial runtime was selected in `~/Library/Application Support/CompanionComputerUse/installed/upstream/connection.json` with `browserMode:paired`. Companion was gracefully stopped only after the desktop lease was idle, replaced with the verified signed build and relaunched. Its running image UUID **`ABB0A422-D1E3-3EAB-B88D-C1E2A6A59ACC`** matched the prepared build; its designated signing requirement was unchanged. Launch diagnostics reported healthy writer/main-actor heartbeats and zero collection-health failures. Chrome and the official CuaDriver were not restarted. Installed-profile frame actions and cleanup passed: `/private/tmp/companion-frames-live-ca9DYY/report.json`.

Durable rollback metadata/profile/bootstrap and the previous signed app are at `~/Library/Application Support/CompanionComputerUse/checkpoints/browser-e6e25cda98f8f22583dd-20261027/`. The copied app passes strict signature verification and the two configuration copies match the original checkpoint byte-for-byte. `rollout.json` identifies both installations; `sha256.json` records configuration hashes. The original temporary checkpoint also remains. No browser implementation commit was made.

The earlier orphan parent fixture was closed through Chrome's native scripting API using its unique disposable URL, then checked through extension inventory. This was test cleanup, not evidence that the public MCP supports closing borrowed user tabs.

Still open: saved-file download access/cancellation, trusted explicit existing-tab closure, broader representative sites and signed GUI Stop/Force Stop acceptance, full paired-reference repetition/performance gates. Optional popup relationships cover only the current tracking lifetime. Website grants, `/context`, multi-profile/incognito and polished Companion pairing remain deferred.

## Initial installed controller handoff qualification

`scripts/paired-handoff-acceptance.mjs` in the backend starts two independent installed MCP transports and an authenticated metadata observer. One exact disposable page is used throughout each run. Each trial verifies persistent bindings within its turn, a competing client's `competing_client` / `delivery:not_dispatched` refusal, independent Unicode page effects, confirmed retirement and fresh bindings for the next owner. Both MCP process identities remain unchanged across handoffs. This proves sequential controller reuse, not simultaneous input.

Ten exploratory trials passed at `/private/tmp/companion-handoff-live-B5QpMW/report.json`; thirty final trials passed at `/private/tmp/companion-handoff-live-TR8N0P/report.json`. Both runs also waited for a real diagnostic locator-admission marker before Stop, exposed the previously missing button only after cleanup acknowledgement, observed zero stale clicks, refused retired authority and verified exactly one click from a fresh host. Fixture closure was independently confirmed. Cleanup uses Chrome's native scripting API for that exact disposable URL; it does not implement public borrowed-tab closure.

| Scripted phase, 30 final candidate trials | Median | p95 |
|---|---:|---:|
| Exact fixture acquisition and initial observation, with MCP already running | 921.5 ms | 985.7 ms |
| DOM fill/click plus independent target observation | 70.5 ms | 98.8 ms |
| Host retirement acknowledgement | 3.5 ms | 4.7 ms |

Acquisition includes one initial creation sample; the other 29 are exact existing-tab acquisitions after fresh turn admission. These are candidate-only measurements on one local fixture, with no model reasoning or reference comparison. They do not qualify the full native/browser corpus, current-tab latency, or the GUI Stop/Force Stop path. The approximately one-second reacquisition cost remains an optimization investigation, not a claimed regression against an unmeasured reference.

## Event-driven discovery — installed and qualified

The delay was isolated before Playwright: ten metadata-only relay connections showed approximately one-second waits in native-host endpoint discovery. `browser-native-host.py` previously used a one-second periodic registry scan. It now watches the private registry/root directories through macOS kqueue, using notifications only as wakeup hints; `Host.poll` still revalidates sender, pairing, private files, live PIDs and tickets. The periodic scan remains for missed/unavailable notifications and PID death. Watchers follow registry creation/replacement, close on EOF, and fall back after setup/drain errors. No browser authority is granted by a filesystem event.

The relay now writes a private staging ticket and publishes its complete contents through an exclusive atomic hard link. A failed identity collision preserves the existing record; unpublished staging is cleaned up. This prevents a notification from exposing partially written JSON. Target binding, Playwright input, Stop ownership and Chrome permissions did not change.

Runtime `a444f26409b3709fc2a1` and connector `51652561ad4f6df67f80` are installed. The connector update preserved pairing and restarted only its verified idle native-messaging process after confirming no desktop lease or relay endpoint remained. Chrome, CuaDriver and the signed Companion bundle were unchanged. The extension needed no reload or new permission.

Verification: **451 Node tests**, **21 native-host tests on both system Python 3.9 and development Python 3.14**, and **9 installer tests** pass. Real-process notification tests use a 30-second fallback interval to distinguish notifications from polling. Injected setup/drain faults verify fallback execution explicitly. A deliberate partial-creation runner failure also confirmed exact fixture cleanup; its expected error is not classified as a product failure.

Ten exploratory installed handoffs passed at `/private/tmp/companion-handoff-live-m3jHUH/report.json`; thirty final handoffs passed at `/private/tmp/companion-handoff-live-A23Kud/report.json`, including competing-client refusal, exact effects, retired-authority rejection, pending-locator Stop and fresh-host recovery. The same frozen runtime passed live frame (`companion-frames-live-6sl5QJ`), 17-second dialog/upload (`companion-dialog-upload-live-LeOZqC`) and popup (`companion-popup-live-26aid7`) regressions. Every fixture was closed and cleanup confirmed.

| Exact existing-tab acquisition, excluding initial creation; 29 observations per build | Previous | Optimized |
|---|---:|---:|
| Median | 919.8 ms | 77.0 ms |
| p95, nearest rank | 963.1 ms | 83.0 ms |

The complete optimized 30-trial set including initial creation has median/p95 77.1/107.6 ms acquisition, 63.5/90.2 ms fill/click plus target oracle, and 1.9/5.0 ms retirement. This comparison measures our two installed candidates on the disposable fixture. It is not reference parity, personal-site performance, current-tab latency or overall agent speed. Frozen component hashes and detailed reports are retained with the durable rollout checkpoint.

The isolated metadata-only experiment reduced discovery/connection median from 999.3 ms to 1.7 ms across ten observations per build. Final inspection confirms paired popup grant/tracking readiness, unchanged frozen component hashes, zero local Companion fixture tabs, zero registered relay endpoints and no desktop controller lease. Companion was reopened; launch `488E5DF4-2DC2-40E8-B45C-78ADCF5BE71B` reports the same signed image, fresh writer/main-actor heartbeats and zero collection-health failures. Detailed retained evidence is under the checkpoint's `discovery-qualification/` directory.

Remaining product work is unchanged: saved-file download access/cancellation, trusted explicit existing-tab closure, signed GUI Stop/Force Stop and broader representative/reference gates. `/context`, site-grant UI, multi-profile/incognito and polished pairing remain deferred.
