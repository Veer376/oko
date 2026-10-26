# Computer-use follow-ups

- Implement an app authorization popup with **Allow for this conversation / Always allow / Deny**. Conversation grants belong to an accepted conversation/session; Always allow updates the durable selected-app list. Helper expiry remains separate from that durable approval.
- Verify running-profile/browser readiness separately from native Chrome authorization. The extension route has passed disposable DOM actions; seamless invocation-tab discovery and acquisition remain unimplemented. Native authorization for `com.google.Chrome` does not prove extension, tab or authenticated-session readiness.
- Expand signed native acceptance on frozen builds; keep unknown cleanup fenced and preserve failed trials. See backend lifecycle repair evidence and current coverage matrix.

## Current-tab browser plan — 26 October 2026

**Scope/order update:** [Browser extension integration plan](docs/BROWSER_EXTENSION_INTEGRATION_PLAN.md) now owns the agreed next implementation: one paired Chrome profile, exact existing/current-tab acquisition through our extension/relay fork, everyday browser workflows, then warm signed Companion acceptance. `/context` and website-grant UI are deferred. Existing tabs may be closed only for explicit user closure intent. The older B01–B05 entries below retain evidence and future work; they are not the current execution order.

Status: **implementation started, source candidate only**. Correlated diagnostics and a bounded connection-probe harness are verified; browser policy, current-tab API, persistent broker and browser context payload remain pending. See [implementation checkpoint](docs/BROWSER_TARGETING_IMPLEMENTATION_2026-10-26.md). Preserve the working Playwright engine and native backend. Backend implementation and compatibility gates belong to `../companion-computer-use`; this file owns Companion-facing browser work.

### Required outcome and target semantics

- **Invocation tab:** invoking Companion on tab A captures its identity before Companion changes focus. `/context` and automatic voice context carry an opaque browser reference alongside existing app/window evidence. One later tool call binds that reference and returns a fresh exact-tab observation, even if the user has switched to B.
- **Current tab now:** a separate explicit operation acquires the tab active when that operation executes. If B is now active, it returns B. Acquisition returns a pinned handle; subsequent actions do not continuously follow tab changes. Public syntax remains to be finalized after the connection proof.
- Current-tab resolution is scoped to an explicitly identified browser/profile. When Chrome is not foreground, distinguish its last-focused browser window from the OS foreground window and report that source; missing or ambiguous window/profile evidence is unavailable, not the first listed tab.
- For a request referring to attached invocation context, use A. An explicit request for the tab currently active resolves a new target. The response identifies the chosen target and observation time; missing identity is not resolved by guessing from URL/title or creating a duplicate page.
- Initial pairing or site approval may require user interaction. The normal authorized read creates, navigates, activates or regroups no tab as a substitute.
- Native AX remains useful for application UI. Browser DOM/ARIA locators and tab/document identity provide webpage control. Native background delivery and browser background delivery have separate acceptance evidence; AX is not inherently foreground-only.

### Identity, context and freshness

- The browser bridge owns `targetRef`, backed by verified browser/profile identity, browser connection/process epoch and exact tab instance/target identity. Window identity associates a tab with the invocation source; moving the same tab need not make it a different tab. Document/frame/navigation identity is separate. Titles, URLs, indices and geometry are evidence, not replacement identifiers.
- Extend `InvocationContextLease` and the versioned context projection, retaining recording/invocation identity, cancellation and late-result guards. Include browser capture status/timestamps, targetRef, bounded display metadata and document observation when authorized. Keep raw identity bookkeeping local. Historical context stays `live:false`, `actionAuthority:false`; targetRef is not a permission credential.
- The initial browser payload should emphasize identity and timing rather than attach the whole DOM automatically. Preserve existing native focused-field/selection evidence; fetch fresh browser page structure in the one-call observation. Any additional browser content capture remains explicitly bounded and authorized.
- A delayed RPC querying the active tab is not proof of shortcut-time selection. Use a warm selection source with sequence/timestamp evidence or report ambiguity/unavailability. Preserve microphone startup. Last-external-app fallback must not claim an exact historical browser tab.
- Prefer extending the existing bind-and-initial-observation boundary for context references. One tool call may perform several internal operations. Same-tab navigation preserves tab identity but invalidates old document observations and locators. Return `changedSinceInvocation` and recheck origin permission; do not act from the old snapshot.
- Closure/recreation, browser restart, ambiguous profile, missing grant or unproved reconnect continuity yield specific unavailable/stale/permission outcomes. No same-URL replacement or silent input replay.

### B01 — Instrumentation and connection decision

- [x] Add correlated phase tracing from [codex-todo.md](codex-todo.md), with metadata-only cross-inspector joining. Source/runtime fixture suites pass; installation and live timings remain pending.
- [ ] Measure the current extension route. Separate connection pages from task-created pages, cold setup from warm reads, and tool work from model reasoning.
- [x] Prepare a read-only, supervised Chrome session probe and verify its inventory/identity/cancellation/privacy boundaries on local protocol fixtures. The real marker returns `marker_access_denied`; this is not evidence of disabled debugging. No personal-profile connection attempted.
- [x] After explicit user approval, prove read-only Playwright attachment to one preidentified existing public page through Chrome's UI-advertised canonical CDP endpoint. Debugging was already enabled and stayed unchanged; both sequential trials disconnected, the temporary settings tab closed and original selection restored. Strict active-tab trial refused before snapshot; explicit-page read passed. See [qualified results](docs/BROWSER_TARGETING_IMPLEMENTATION_2026-10-26.md#approved-personal-profile-proof).
- [ ] Test Chrome's sanctioned existing-session CDP connection with the existing Playwright engine before committing to an extension fork. Installed app metadata reports Chrome `156.0.8078.47`; it does not prove an enabled endpoint or working protocol capability. No remote-debugging setting is changed by this planning task.
- [ ] Feature-detect tab metadata and prove exact native foreground-window → browser profile/window/tab → page-target mapping. Experimental `TargetInfo.embedderData.tabActive` describes selection inside a browser window, not OS foreground. Its changes are pull-only in the inspected Chromium implementation. MCP-selected page is also not UI selection.
  - Live inventory has active metadata on 17/18 tab targets and no page-parent links. Tab-to-page/window/profile mapping is still unresolved; the controlled unique-page read does not satisfy this gate.
- [ ] Check authorization/reconnect behavior, many open tabs, attachment side effects, Playwright compatibility and exact document identity. Retain the current provider for comparison.
- [ ] Decision gate: retain direct CDP if targeting, practical authorization, Stop/recovery and latency pass. Otherwise adapt Microsoft's open-source extension/relay for exact tab capture and scoped attachment without mandatory tab grouping. Neither route needs a Playwright clone or the whole ChatGPT host/extension stack.

References: [Chrome existing-session connection](https://developer.chrome.com/docs/devtools/agents/get-started/configuration), [Chromium tab metadata](https://chromium.googlesource.com/chromium/src/+/5aa804ae0b62bd1b0d54f57494211239e2ed5ffe), [Microsoft extension scope](https://github.com/microsoft/playwright/blob/main/packages/extension/README.md).

### B02 — Invocation/current-tab acquisition and one-call read

- [ ] Implement the selected identity source and opaque target registry at the existing browser boundary.
- [ ] Add optional browser evidence to `/context` and voice attachments; preserve native evidence and explicit unavailable outcomes.
- [ ] Expose both captured-reference binding and current-tab acquisition with explicit semantics above; return a fresh snapshot in one tool call and preserve existing CUA methods where possible.
- [ ] Verify tab switching after invocation and during capture, duplicate URLs, multiple windows/profiles, tab moves, closure/recreation, same-tab navigation, browser restart and cancelled/out-of-order captures. CDP alone must not be assumed to provide an event-accurate shortcut-time selection history.

### B03 — Website approval and tab intent

- [ ] Add **Allow once for this task / Allow for this site / Deny**, with an explicit separately selected allow-all option if supported. Read-versus-control grant separation and UI defaults remain open decisions; no new policy is active.
- [ ] Define the site key explicitly (origin is the initial recommendation), grant lifetime, revocation and cross-origin navigation/redirect behavior. Compose this with native app permission and host session authority rather than duplicate them.
- [ ] Enforce website eligibility and exact-tab intent independently: an approved site does not let a request choose any same-site tab or create a new one. A tab reference does not grant permission.
- [ ] Distinguish browser-level permissions from Companion grants. Native voice invocation cannot manufacture Chrome `activeTab` permission; use existing approved access or a supported browser grant flow.
- [ ] Verify once/site/deny/revoke/navigation at dispatch, including Stop during approval and late approval for a retired session.

### B04 — Warm transport and revocable action authority

- [ ] Give the paired browser transport one explicit owner independent of per-turn execution leases. Preserve one active controller; idle connectivity neither acquires desktop control nor retains an old agent's action permission.
- [ ] On Stop/turn-end, revoke the execution generation, fence future dispatch and account for in-flight/uncertain effects. Reuse requires confirmed cleanup; preserve existing conservative failure fences.
- [ ] Verify browser/worker/service-worker loss, disconnect, restart, permission revocation, competing-client handoff and app shutdown/recovery. Do not silently replay uncertain actions.

### B05 — Acceptance and latency

- [ ] Run reproducible cold/warm current-tab reads and actions on disposable fixtures. Record tool-call count, bootstrap/connect/target/permission/observation durations, model wait and host/UI delivery separately; report median/p95 and failures.
- [ ] Independently verify exact target effects and foreground/tab-group/pointer preservation. Background DOM input does not establish background behavior for every browser dialog/site interaction.
- [ ] Retain failed trials and frozen builds. Apply existing compatibility gates to final claims. One-call syntax alone proves neither low latency nor application effect.

Current implementation order: **forked exact-tab connection → everyday browser workflows → revocable warm integration and signed acceptance**. Browser context and website-grant UI follow later. The detailed ownership, cancellation constraints and gates are in the [agreed scope plan](docs/BROWSER_EXTENSION_INTEGRATION_PLAN.md).
