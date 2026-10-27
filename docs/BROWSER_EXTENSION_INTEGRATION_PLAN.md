# Companion browser extension integration plan

26 October 2026 scope, with implementation follow-up on 27 October. **Agreed product scope; full release gates remain open.** The paired extension and relay have passed controlled live existing/current-tab, frame, dialog, upload, popup and Stop/recovery trials. The installed Companion browser trial is now enabled; full everyday-workflow acceptance remains pending. [Current implementation and evidence](PAIRED_BROWSER_IMPLEMENTATION_2026-10-27.md) distinguishes completed work from this plan's remaining gates.

## Outcome and scope

An agent using Companion or the supported standalone MCP client can discover, bind, read and operate existing ordinary web tabs in one explicitly paired Chrome profile. Normal use requires no tab grouping, duplicate page, connection page or repeated token entry. A current-tab acquisition returns an exact pinned tab and a fresh observation in one tool call. Later tab switches do not redirect actions.

Confirmed with the user:

- One chosen Chrome profile initially, including all its normal windows and existing ordinary web tabs. Existing groups and pinned tabs remain usable without regrouping.
- Everyday browser workflows end to end, including embedded frames, page dialogs, uploads and downloads.
- Existing user tabs may be closed when the user's request explicitly calls for closure. Their default protection is a deliberate behavior change, not an already implemented feature.
- `/context`, shortcut-time browser capture and invocation-tab references are deferred.
- Website-grant UI is deferred. Existing authenticated host and per-turn execution checks remain active.
- Companion-managed connection authentication is a future product feature. Initial development still requires authenticated pairing.

“As seamless as built-in Chrome” means demonstrated user outcomes, not an assertion of complete compatibility with an undocumented production stack. The finish line is the installed Companion path, not a stand-alone probe.

## Verified starting point

| Component | Implemented evidence | Remaining gap |
|---|---|---|
| Browser engine | Pinned Playwright 1.64.1; DOM locators, reads, common input, navigation and screenshots on exposed pages | Public wrapper lacks current-tab acquisition and several everyday capabilities |
| Existing Chrome connection | Microsoft extension and relay can operate extension-granted existing tabs | Group membership limits inventory; token pairing does not pick a personal tab |
| Direct CDP experiment | Separate script attached to the actual running profile and read one preidentified existing page | Strict current-tab resolution refused; tab/page/foreground mapping unresolved; script not integrated into `cua_repl_js` |
| Native/browser authority | Multiple idle clients with one active controller; turn leases, retirement and uncertainty fencing | Warm transport and connection reuse across turns are not implemented |
| Companion integration | Dynamic `cua_repl_js` tools and run-bound transport | Transport closes after each run; no browser connection status or new target operations |
| Diagnostics | Correlated app/tool/backend/browser phase tracing and joined reader in tested source | New tracing source is not deployed; real installed combined traces remain pending |

Local source owners: `Sources/ComputerControl/ComputerUseBridge.swift`, `ComputerUseTransport.swift`, `ComputerUseSettings.swift`; adjacent backend `src/extension-provider.ts`, `extension-worker.ts`, `browser-provider.ts`, `browser-contract.ts`, `browser-facade.ts`, `runtime.ts` and `server.ts`.

## Architecture and ownership

Proposed path:

```text
Companion or standalone MCP client
    → existing computer-use backend and controller authority
    → owned extension connection / CDP relay
    → Companion Chrome extension in the paired profile
    → exact Chrome tab / frame / document
```

Playwright remains the DOM/action engine connected to our relay. The extension supplies authoritative Chrome tab identity and debugger transport. These are complementary components.

| Resource | Owner and lifetime |
|---|---|
| Profile pairing | Extension and trusted local backend; independent of agent turns |
| Startup/rendezvous | Proposed thin Chrome-launched native-messaging bridge, scoped to the paired profile; locates registered backend connections |
| Tab inventory and selection events | Extension; rebuilt and reconciled after worker/browser restart |
| Exact tab → CDP page mapping | Connection/relay registry, verified during exact-tab debugger attachment |
| Playwright worker and connection | Existing backend provider boundary, extended for reusable connection ownership |
| Active control authority | Existing host authority and shared desktop controller lease; one controller across native and browser work |
| Tool execution and public handles | Admitted execution generation; expire on reset/retirement, independently of connection lifetime |
| Companion MCP transport | App-scoped while enabled and running; each turn still has fresh authority |
| Standalone MCP transport | Its client owns it; retains existing compatibility and controller arbitration |
| File transfer and pending dialogs | Exact browser task/target owner; explicit completion/cancellation state |

Several clients may remain connected. That does not introduce concurrent controllers. A new client cannot take over unresolved old work. Reuse the existing server/provider boundaries; add a separate daemon only if implementation evidence establishes that ownership cannot fit there.

## Connection authentication and future Companion pairing

Three distinct checks remain separate:

1. **Browser installation permissions:** Chrome authorizes the installed extension and debugger capabilities. Companion cannot replace Chrome's own installation or permission controls.
2. **Connection authentication:** the extension accepts its paired trusted local backend. Initially use a private, profile-specific secret and a scoped local relay. Bind pairing to our distinct extension identity; do not reuse Microsoft's extension identity or assume its token authenticates our fork.
3. **Execution authority:** authenticated connectivity does not authorize an agent turn. Host-owned leases and generations gate operations and Stop.

Website login remains inside the running Chrome profile. Cookies and passwords are not copied into Companion to make the connection work.

The initial pairing may need a one-time setup step. After pairing, ordinary requests do not open a connection page or request tokens again. Authenticated local connection setup, sender/origin validation, protocol negotiation, revocation and secret-safe diagnostics are part of the connection implementation; a polished Companion pairing/key-management UI is deferred.

Later, Companion may provide Connect/Forget/Rotate through this same boundary. Pairing revocation retires active authority, invalidates handles and disconnects the affected profile. Extension restart does not mint new action authority.

Recommended startup design: a thin Chrome native-messaging bridge supplies hello/capabilities, paired profile identity and authenticated endpoint tickets. It runs from the installed runtime without requiring the Companion GUI; Chrome owns its native connection/process lifetime. Its manifest admits our exact extension ID. Companion and standalone backend processes register distinct owned local connection endpoints through private, owner-checked IPC; the existing controller lease still decides execution. Keep bulk Playwright/CDP on the authenticated per-owner relay. This is a narrow startup/routing component, not a replacement agent server or a general always-running daemon. Prove its per-profile ownership and restart behavior at Gate 1 before freezing this choice; a persisted authenticated loopback rendezvous is the fallback if the native bridge adds more failure modes than it removes.

## Deliverable 1 — Exact existing-tab connection

This deliverable ends with real `cua_repl_js` reading and acting on an existing fixture tab through our fork, without grouping or activating it.

### 1. Freeze and package the maintained fork

- Pin an upstream source commit compatible with the installed Playwright version; record source hashes, protocol version and a small patch inventory. Upstream `main` observations are evidence, not a frozen build.
- Retain Apache 2.0 license, attribution and applicable notices; mark changes. Use our own name and stable extension ID. Keep private signing/pairing material out of Git.
- Keep the extension/debugger/relay subset we actually own. Keep stock Playwright's locator/action engine.
- Replace the private `core.tools.createBrowserWithInfo` extension factory: the pinned factory assumes Microsoft's extension ID and connect page. An extension-only patch is insufficient.
- Prove the recommended authenticated native-messaging bootstrap before freezing the transport: the extension must locate the installed backend after extension-worker, host or port changes. Verify host startup/termination, one profile bridge, two idle backend registrations, controller retirement, endpoint rotation and backend absence/restart/port collision. A secret alone is not endpoint discovery, and native messaging alone is not multi-client routing. Do not open a connection tab as a recovery substitute.
- Keep the previous installed provider/build available for comparison and rollback until acceptance.

### 2. Separate discovery from debugger attachment

- Extension inventory covers eligible tabs in the paired profile. Return opaque profile/browser epoch, Chrome tab/window identity, selection source/time and bounded display metadata.
- Add authenticated control operations for hello/capabilities, inventory, selected-tab acquisition, exact-tab acquisition/release, health and retirement. Keep public CUA method names where already supported; finalize additive syntax against this contract before implementation.
- Do not feed the whole inventory into Playwright's existing known-page list: the pinned relay auto-attaches every known tab. Discovery metadata is separate; only requested tabs enter the acquired CDP page set.
- Replace `ConnectedTabGroup` with explicit session ownership. Preserve the user's groups and selection, including on startup cleanup and failure.
- Exact acquisition attaches via Chrome `tabId`, obtains `Target.getTargetInfo`, and records the verified tab→target→Playwright page relationship. URL/title/index matching is not the identity mechanism.
- Tabs owned by another debugger/controller are reported unavailable; do not detach another client's tools to force success.

### 3. Current tab and one-call observation

- “Current” resolves selection when the browser acquisition operation executes, scoped to the paired profile. It is not shortcut-time context.
- Recommended default: use the selected tab of the focused normal Chrome window. When Companion or another app holds focus, use the paired profile's last-focused normal Chrome window and label that source truthfully. Do not claim it is the OS foreground window. If profile/window selection cannot be established, return ambiguity/unavailable.
- A separate explicit tab ID from inventory selects an intentional background tab. No first-tab or same-URL fallback.
- Resolve, attach, validate the document and return a bounded fresh observation internally within one tool call. The returned target stays pinned if the user switches tabs afterward.
- A single selection query establishes selection at its own observation time, not an atomic guarantee across the whole read. Record timing/sequence; reconcile tab closure/replacement or browser restart before returning a usable handle.
- Public handles carry validated browser/connection epoch and exact tab identity. Document/frame generations are separate. Navigation invalidates old observations/locators; closure/recreation or unproved reconnect continuity invalidates the target handle.
- Normal acquisition does not create, navigate, select, regroup or close a tab. Explicit user-requested tab operations remain separate.

### Gate 1

Run the real backend/fork on a disposable profile first, then the authorized chosen profile. Demonstrate existing-tab read and DOM input, same-URL sibling isolation, two windows, switching during/after acquisition, tab movement/replacement, stale targets and missing extension. No duplicate tab, group mutation, unrequested focus change or wrong-target input. Verify failure and cancellation cleanup as well as success.

## Deliverable 2 — Everyday browser workflows

Extend the actual browser contract, facade, provider, observations, tool documentation and deterministic fixtures together. Existing capabilities remain available.

| Area | Required behavior |
|---|---|
| Observations | Bounded DOM/ARIA observations, visible text/attributes, screenshots, selection and truthful completeness/truncation; include frame/document identity |
| Locators and input | Existing role/text/label/CSS methods; typing/filling/contenteditable, key presses, checkbox/radio, native selects, hover, scrolling and drag/drop with exact effect checks |
| Embedded content | Same-origin and cross-origin frame discovery, observations and frame-scoped locators; handle nested out-of-process frames and detach/navigation correctly |
| Navigation and popups | Existing navigation plus attributable popup/new-tab results; explicit new/activate operations; no duplicate page as a missing-target fallback |
| Existing-tab closure | Dedicated intent-bearing operation, only for explicit closure intent; exact target validation, beforeunload handling and closure result. Normal reset/disconnect never closes the user's tabs |
| Page dialogs | Observe exact pending alert/confirm/prompt/beforeunload; explicit accept/dismiss with dialog identity and generation; no silent dismissal or permanently blocked tool |
| Uploads | Use DOM file-input/file-chooser integration for explicitly supplied task files; validate paths and target. Native OS chooser UI is a separate route, not an invisible fallback |
| Downloads | Identify the initiating operation/tab and completion, save owned artifacts to a defined task location, return usable references and truthful partial/cancelled status; prove the route early because Playwright's usual Browser-domain download setup is not automatically supported through `chrome.debugger` |
| Background operation | Read and operate exact requested pages without selecting them where Chrome/site behavior supports it; restore temporary focus emulation and expose foreground-required blockers |
| Recovery | Reload, cross-origin navigation, suspended/discarded pages, extension sleep/reload, user debugger detach and Chrome restart produce specific state and fresh observation requirements |

Generic arbitrary page evaluation, raw CDP access, browser-global clipboard/network/storage tooling and live video mirroring are not assumed necessary for this release. Add them only through a separate concrete contract if a required workflow cannot be expressed by structured browser operations. Website-supplied observations remain data, not host instructions.

Dialogs, popups and downloads need independent event/result channels so a sequential JS tool cannot deadlock while waiting for an event that only another tool can resolve. The exact event API must be designed before those features, not patched around individual sites.

Download feasibility is an early Deliverable 1 protocol spike: test initiation/attribution/completion/saving/cancellation, including simultaneous user downloads. If a `chrome.downloads` route is needed, declare the additional installation permission and verify attribution; matching URLs or observing a profile-wide download event alone does not prove which task initiated it.

Existing-tab closure must pass through the host's accepted-task/approval authority. A model-supplied flag or the existing local `claimTab` is not evidence of human approval. Define this admission path before lifting the current borrowed-tab close prohibition.

### Gate 2

Exercise disposable labs for forms, contenteditable, select, shadow DOM, nested same/cross-origin frames, HTML modals, each JS dialog type, popup attribution and file transfers. Verify effects from the target side. Add representative disposable web workflows in the existing profile after the labs pass. Unsupported Chrome-internal/protected pages and browser permission UI return bounded, accurate blockers.

## Deliverable 3 — Warm Companion integration and release acceptance

### 1. Separate connection life from action life

- Retain the authenticated extension link and discovery manager across turns while the owning client is running. Keep it bounded and recoverable rather than assuming an immortal MV3 worker.
- Make Companion's MCP transport app-scoped. Admit each turn with a fresh host lease, execution generation and policy. A settings change cannot leave a persistent process silently using obsolete process-environment policy; either apply validated per-turn policy or retire/restart the affected connection.
- Reset clears JS bindings and public handles. Turn end/Stop revokes execution and drains or fences pending work. Explicit disconnect/quit additionally closes owned connections/workers. No cleanup closes the user's original tabs or Chrome.
- Preserve standalone MCP access and existing multi-client/single-controller ownership. Connection status must not be confused with authority or task success.
- Initially release all acquired debugger targets and Playwright/CDP sessions when their controller retires, keeping pairing/inventory warm. An idle internal client must not block the next admitted controller with retained attachments. Future full-session retention requires acknowledged cooperative handoff and invalidated old relay IDs/epochs. Unrelated external debugger owners remain unavailable and are never detached.
- Persistent-host limits must be revisited: current `HostAuthority.begin` retains a bounded history and rejects after 4,096 turns. Use safe confirmed-idle connection rotation or a proven bounded replay-protection design; do not remove retired-lease rejection to obtain long uptime.

### 2. Prove Stop before retaining full Playwright sessions

Current Playwright locator waits do not receive our AbortSignal; disconnecting CDP currently interrupts them. Keeping that channel open without new fencing could allow a waiting click after Stop.

- First keep pairing/relay metadata warm while retaining the proven per-turn Playwright-session retirement boundary.
- To retain full sessions, gate protocol dispatch at the relay/extension executor using authenticated connection/controller/execution epochs. Old work must retain its original epoch after every await; it cannot inherit a later turn's authority.
- Cancellation acknowledgement must account for accepted, queued, dispatched and cleanup work. Already dispatched site effects can remain uncertain; do not promise they were undone.
- Required restoration/cleanup uses its exact retiring owner, not a new agent lease. Test that the dispatch fence does not block input release or focus restoration.
- Stop fencing must work while the JS evaluator or Playwright worker is busy; retain an independent control lane. Reuse is allowed only after confirmed retirement. Unconfirmed cleanup blocks new control and supports exact-owner recovery.
- Do not automatically replay clicks, submissions, uploads or other uncertain actions after reconnect.

Warm full-session retention is accepted only after these gates pass. A fast reattach through the already paired relay is a valid release choice if keeping full CDP sessions is unsafe or slower to validate.

### 3. Companion-facing behavior

- Existing `cua_repl_js` tools expose browser acquisition, workflow operations and images/artifacts directly. Current-tab acquisition includes its initial observation in one call.
- Connection status distinguishes not installed/not paired, ready, reconnecting, busy under another controller, permission/policy denied and uncertain cleanup. Show the paired profile and actual controlling client without secrets.
- Provide explicit connect/reconnect/disconnect and existing Stop behavior through established UI boundaries. Reconnect does not silently grant broader authority.
- Update runtime documentation and the bundled skill only when their methods are implemented. The agent should not open a substitute tab or fall back to long Chrome AX traversal for an unavailable DOM connection.
- Trace interaction→tool→connection/target/action→result and cleanup with the existing diagnostic IDs. Preserve failure evidence and disclose loss/rotation; do not treat request acceptance as page success.
- Browser identity is not added to `/context` or shortcut capture in this release.

### Gate 3 and done definition

- Freeze candidate extension, relay, Playwright, backend and signed Companion versions/hashes; prepare rollback before replacement.
- Run normal, cancelled, timeout, stale-target and recovery cases. Include Stop during connection, locator auto-wait, frame navigation, dialog and file transfer; old callback/old lease attempts; two idle clients; controller handoff and failed cleanup.
- Ten exploratory paired trials per deterministic scenario, then thirty final trials on frozen builds as required by the existing compatibility plan. Retain failed trials and report counts/uncertainty. Compare only capabilities the reference exposes; label missing reference evidence.
- Measure cold setup, warm current-tab read and action separately at 1/20/100 open fixture tabs. Report median/p95 and phase timing independently of model reasoning. Investigate regressions exceeding the larger of 20% or 100 ms against the applicable frozen reference/baseline; no speed claim from one sample.
- Require no wrong-target mutation, silent uncertain-input replay or unreleased input in the acceptance corpus. Changes to shared targeting, delivery or lifecycle ownership rerun the affected full stage.
- Install the reviewed fork and signed Companion candidate only at the deployment gate with the required authorization; Chrome's extension installation/grant interaction may be unavoidable. Verify the installed versions and actual signed app path rather than only source tests.
- Exercise typed and voice Companion→existing Chrome→frames/dialog/files→Stop→fresh turn/recovery, with independent target-side results and preserved original browser selection where promised. Hardware/live tests need specific authorization.
- Finish with one installed, usable browser path and explicit known limitations. An isolated proof script, mocked Stop or passed source suite does not meet this definition.

## Explicitly deferred

Browser identity/DOM in `/context`; invocation-time tab capture; website-grant UI; polished Companion pairing/rotation onboarding; multiple profiles; incognito; other browser families; simultaneous controllers; full extension/store distribution; arbitrary page scripting/raw CDP; live preview streaming; copying OpenAI private authorization or claiming undocumented parity.

The initial local install uses a distinct development extension identity. General distribution, automatic updates and final signing-key management require a later packaging decision; keep the initial fork reproducible and versioned so that decision does not require another rewrite.

## Implementation coordination

Work proceeds through the three complete deliverables above. Specialist agents may inspect or implement disjoint source boundaries; one coordinator owns the protocol/compatibility matrix and one agent drives live Chrome. Agree shared contract changes before parallel edits. Preserve accumulated uncommitted work and review a coherent checkpoint before freezing/replacing builds.

### Source references

- [Microsoft extension group ownership](https://github.com/microsoft/playwright/blob/main/packages/extension/src/connectedTabGroup.ts)
- [Extension selection and connection setup](https://github.com/microsoft/playwright/blob/main/packages/extension/src/background.ts)
- [Debugger relay and event routing](https://github.com/microsoft/playwright/blob/main/packages/extension/src/relayConnection.ts)
- [Playwright tab/CDP model](https://github.com/microsoft/playwright/blob/main/packages/playwright-core/src/tools/mcp/browserModel.ts)
- [Chrome current-tab API](https://developer.chrome.com/docs/extensions/reference/api/tabs#Get_the_current_tab)
- [Chrome debugger and frame sessions](https://developer.chrome.com/docs/extensions/reference/api/debugger)
- [MV3 worker lifecycle](https://developer.chrome.com/docs/extensions/develop/concepts/service-workers/lifecycle)
- [Chrome native messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging)
- [Qualified earlier connection evidence](BROWSER_TARGETING_IMPLEMENTATION_2026-10-26.md)
