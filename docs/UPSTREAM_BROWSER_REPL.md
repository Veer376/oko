# Typed Driver browser adapter

27 October 2026. Source candidate, separately enabled with `COMPANION_CUA_BROWSER_MODE=upstream` and `COMPANION_CUA_NATIVE_PROVIDER=upstream`. The installed Companion trial currently leaves browser configuration absent. This adapter shares the native provider's exact `UpstreamClient` session; no second Driver session or evaluator is introduced.

```js
var browser = await cua.getBrowser({id:'chrome'});
var windows = await browser.windows();
// Inspect the inventory and choose the intended exact window.
var connected = await browser.connect({pid: chosen.pid, windowId: chosen.windowId});
var tab = await connected.getTab(chosenTab.id);
var state = await tab.getState({emit:false});
// Select an actual ref from this observation.
await tab.click(chosenRef.ref);
await tab.getState();
```

`browser.windows()` reads native Chrome inventory without page attachment. `connect` performs read-only Driver binding and returns opaque tab IDs. `browser.tabs.list()` contains only explicitly attached windows and refuses when none are attached. It is not a full-profile inventory. `tab.getState()` returns semantic DOM state and opaque ref aliases; `click`, `type(ref,text,{replace?})`, `select(ref,{label|value})`, `goto`, `screenshot`, `title` and `url` are implemented. Driver refs are distinct from Playwright locators; no locator substitution is performed. Rebinding replaces the provider's authoritative inventory. References cannot cross tabs, documents, windows or execution generations.

No current-tab inference, automatic profile grant, preparation, launch, foreground retry, new-tab fallback, closure, history navigation, expanded frame API, dialogs, uploads or downloads is implemented in this adapter. Chrome must already satisfy Driver authorization, macOS access and browser consent. Native title matching is not treated as authoritative current-tab evidence.

## Connection qualification

The actual source MCP → shared signed Driver 0.38.0 path enumerated three Chrome windows and then returned `browser_consent_required` before attachment, correctly reporting `delivery:not_dispatched` and confirmed host cleanup. No page action ran. Evidence: `/private/tmp/companion-upstream-rollout-checkpoint/browser-adapter-proof.json`.

Earlier approved private-runtime qualification passed the launch-grant check but hit macOS App Data denial reading `DevToolsActivePort`; the source reader aborts before fallback. The shipped MCP has no explicit endpoint override. See the Companion [authorization diagnosis](/Users/aryaveer/Projects/mac-voice-companion/docs/CUA_BROWSER_AUTHORIZATION_DIAGNOSIS_2026-10-27.md). This adapter does not fix that packaging/discovery prerequisite and is not a live DOM success claim.

Potential next paths are a tested upstream discovery change preserving exact PID/listener ownership and Chrome's own consent, or deliberate extension acquisition. Chromium's approval-only server and inspect UI provide source evidence worth testing, not a shipped fix. No speculative Full Disk Access grant, signature replacement, profile-file relay or Chrome restart was attempted.

## Verification

Provider tests cover exact identity, same-URL isolation, stale/cross-document refs, suspended cancellation/authorization, malformed binding, safe refusal messages and uncertain partial input. Persistent-facade tests cover browser/window/tab objects, screenshots, exact click dispatch, reset, scope refusal, no implicit new tab, truthful read-only delivery and authoritative rebound/closed-tab inventory. These are deterministic mock/worker tests; real-browser actions and recovery remain unverified until attachment succeeds.
