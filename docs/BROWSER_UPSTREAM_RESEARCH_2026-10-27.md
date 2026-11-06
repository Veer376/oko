# Browser upstream decision research — 27 October 2026

## Decision

Pause expansion of the custom browser executor/CDP relay. Prefer a maintained browser connection and action implementation, retaining Companion's native CuaDriver, persistent JavaScript interface, host authority and reusable acceptance fixtures.

**Recommended first route:** upstream Playwright's native library connected to the user's authorized running Chrome through direct CDP. Keep a reduced extension only for authoritative current-tab/profile metadata if required. This is a proposed replacement architecture, not a completed migration or proof that the installed path works.

**Best maintained extension/SDK candidate:** Playwriter. **Closest extension product behavior:** jackwener/BrowserMCP. Neither is a mature, verified drop-in satisfying all our requirements unchanged. Do not replace the current implementation based on a README or star count.

This research performed no installation, browser operation, permission change, app restart or production migration. Existing implementation work is paused. Public source snapshots and metadata were read; no candidate dependencies or code were executed.

## Requirements used to judge fit

The browser is the user's actual running, authenticated Chrome profile. Required outcomes are existing-tab discovery without mandatory regrouping, current-tab acquisition and observation in one agent call, exact identity with duplicate URLs, background DOM actions, frames, dialogs, files and popups. Companion's Stop must prevent later input, preserve uncertain outcomes and recover without replay. Persistent JavaScript and the unified native/browser interface are product requirements, not reasons to reproduce an upstream browser engine.

There are three distinct reusable parts: connection/transport, action engine, and agent-facing execution/session policy. A mature engine does not establish that an extension transport or the consuming app's cancellation policy is complete.

## Candidate comparison

| Candidate | Actual running Chrome | Existing/current-tab scope | Persistent execution / integration | Decision |
|---|---|---|---|---|
| Microsoft Playwright, direct CDP | Supported with authorized Chrome debugging connection | Connected profile's pages; true UI-current-tab still needs authoritative metadata | Native Page/Frame/Locator API fits the existing REPL/provider boundary | First route to qualify; removes custom CDP emulation |
| Microsoft Playwright Extension | Existing profile supported | User-selected/group-owned tabs; initial connection can focus Chrome; token is not a current-tab selector | Maintained Playwright MCP/extension; library engine already used by us | Not a drop-in for unrestricted, group-free access |
| Google Chrome DevTools MCP | Supported by `--autoConnect` with Chrome consent | Selected page is MCP state, not necessarily the visible Chrome tab | Puppeteer-based typed tools; page evaluation is not a persistent host REPL | Strong maintained comparison baseline, less direct fit for our JS facade |
| remorses/playwriter | Extension attaches to existing Chrome | Explicitly enabled tabs; managed groups remain part of behavior | Stateful `state` object, execute/reset, public `connectViaExtension()` SDK | Best extension SDK to trial if its scope is acceptable |
| jackwener/BrowserMCP | Extension + Native Messaging | All normal HTTP(S) user tabs; active claim; borrowed tabs need no regrouping | Persistent Node REPL; supported service is MCP, public package export is adapter SDK | Closest behavior, but experimental dependency rather than mature infrastructure |
| BrowserMCP product 2.0 / BrowserMCP/mcp | Product supports existing Chrome | One-time pairing plus managed client groups | New batched tool; page eval, not host REPL | Product evaluation possible; current reusable source not established |
| hangwin/mcp-chrome | Extension + Native Messaging/HTTP MCP | Tab-ID tools and background options | Broad tool catalog; no verified equivalent persistent host REPL/Stop contract | Do not select as default maintenance foundation |
| Vercel agent-browser | Direct CDP/auto-connect supported | Driver-selected target differs from actual UI-current tab | Rust daemon + CLI/MCP; no persistent JS SDK | Maintained alternative, but more facade adaptation than native Playwright |
| Browser Use browser-harness | Direct CDP to running Chrome | Initial connection chooses a page, not verified foreground selection | Python workspace/CDP/MCP | Useful broader product; not the closest fit to the existing JavaScript layer |

Sources: [Playwright connection modes](https://playwright.dev/mcp/configuration/browser-extension), [Google auto-connect](https://developer.chrome.com/docs/devtools/agents/use-cases/auto-connect), [Playwriter](https://github.com/remorses/playwriter), [jackwener/BrowserMCP](https://github.com/jackwener/BrowserMCP), [BrowserMCP 2.0](https://browsermcp.io/changelog/), [hangwin](https://github.com/hangwin/mcp-chrome), [agent-browser](https://github.com/vercel-labs/agent-browser), [Browser Harness](https://github.com/browser-use/browser-harness).

## Findings that change the decision

### Playwright direct CDP: preferred foundation, not a complete product

We already use Playwright's engine. The repeated compatibility work arose in our extension transport, synthetic browser/session mapping, public facade and lifecycle ownership. A different brand around another relay does not inherently remove those responsibilities.

Direct CDP removes the extension's reduced protocol surface and our synthetic browser-domain translation. It preserves native Playwright objects and lets the existing provider boundary be reused. Official extension group ownership is implemented in [connectedTabGroup.ts](https://github.com/microsoft/playwright/blob/main/packages/extension/src/connectedTabGroup.ts); its [reconnect regression tests](https://github.com/microsoft/playwright/blob/main/tests/extension/extension.spec.ts) also show maintained behavior we should reuse rather than dismiss.

Direct attachment still needs explicit profile authorization, correct endpoint discovery, exact UI selection mapping and cancellation. MCP direct mode uses `noDefaults:true`, so attached-profile downloads must be qualified rather than inferred from launched-browser tests. Browser-context download overrides can affect the user's other tabs. [Connection factory](https://github.com/microsoft/playwright/blob/main/packages/playwright-core/src/tools/mcp/browserFactory.ts), [Chromium implementation](https://github.com/microsoft/playwright/blob/main/packages/playwright-core/src/server/chromium/crBrowser.ts).

Our retained [personal-profile proof](BROWSER_TARGETING_IMPLEMENTATION_2026-10-26.md) already established a limited read-only attachment through an explicit Chrome-displayed endpoint. It did not establish current-tab mapping or product acceptance. The separate [CuaDriver denial](CUA_BROWSER_AUTHORIZATION_DIAGNOSIS_2026-10-27.md) was an OS denial reading the endpoint marker under that helper's identity; another package does not bypass that permission boundary.

### Playwriter: the most credible extension reuse candidate

Verified stable release: **0.9.0, 20 October 2026**; repository created November 2025, approximately 4,000 stars at inspection, MIT root license. It has a public connection SDK, concrete relay integration tests, and actively maintained popup/detach compatibility. The explicit session `state` persists; ordinary top-level lexical bindings are not the persistence contract. [Release](https://github.com/remorses/playwriter/releases/tag/playwriter%400.9.0), [SDK and session contract](https://playwriter.dev/docs/sessions).

Its integration tests cover download events, dialog dismissal and cross-origin frame messages, but also retain a skipped unsupported root-cookie-routing case. Popup windows can be relocated into normal tabs. Attachment code removes other extensions' injected restricted iframes; these can remain absent until the owning extension reinjects them. Those are material behaviors to evaluate on the user's profile. [Relay tests](https://github.com/remorses/playwriter/blob/main/playwriter/src/relay-core.test.ts), [extension implementation](https://github.com/remorses/playwriter/blob/main/extension/src/background.ts).

Its enabled-tab/group model conflicts with our automatic whole-profile requirement. Its reset is queued with execution, and timeout fencing cannot retract already dispatched input. Do not call its reset a verified immediate Companion Stop. [Executor](https://github.com/remorses/playwriter/blob/main/playwriter/src/executor.ts). Forking admission/group policy may be possible, but its actual patch surface must be measured before calling it small.

### jackwener/BrowserMCP: closest behavior, short maintenance history

This is distinct from BrowserMCP/mcp. Created **17 September 2026**, stable **0.0.34 on 22 October**, Apache-2.0; approximately 112 stars at inspection. Pinned source inspected: `b4e2022149f32a485569b48d7c191b14d86cfcf9`. [Release](https://github.com/jackwener/BrowserMCP/releases/tag/v0.0.34), [source snapshot](https://github.com/jackwener/BrowserMCP/tree/b4e2022149f32a485569b48d7c191b14d86cfcf9).

Actual implementation supports discovery across normal windows, `claimTab({active:true})` through Chrome's last-focused window, identity rechecks, and borrowed-tab control without grouping. New tabs and adopted popups use managed groups. It exposes native Chrome APIs and owns its own action/CDP/frame/session implementation, using extracted Playwright selector/accessibility code rather than full Playwright. [Session implementation](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/extension/src/sessions.ts), [injected-engine extraction](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/scripts/extract-playwright-injected.mjs).

The source contains 19 Vitest tests in eight files plus four smoke scripts. Real-browser smoke code covers nested/OOPIF actions and uploads. Inspected tests do not assert active-tab claims, native dialog behavior or completed download paths. The checked-in release workflow is manual and does not run those browser smokes. This is useful, thoughtful code with limited automated browser evidence—not mature infrastructure yet. [Tests](https://github.com/jackwener/BrowserMCP/tree/b4e2022149f32a485569b48d7c191b14d86cfcf9/tests), [observation smoke](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/scripts/smoke-observation.mjs), [workflow](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/.github/workflows/release.yml).

Cancellation terminates a generation-owned worker and fences pending host work; delivered browser operations can still finish. Downloads correlate Page events to Chrome records using sequence and URL, reporting ambiguity where detected; this is not an exact GUID-to-file mapping. A stable browser-embedding SDK is not exported. Adopting it means using its MCP/REPL service or accepting an internal/fork dependency. [REPL](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/src/mcp/js-session.ts), [downloads](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/extension/src/cdp.ts#L493), [package exports](https://github.com/jackwener/BrowserMCP/blob/b4e2022149f32a485569b48d7c191b14d86cfcf9/package.json).

### Other candidates: useful distinctions

- **Chrome DevTools MCP 1.12.0, 22 October:** Google-maintained, Apache-2.0. Current source has lazy page initialization; old reports about eagerly emulating focus on every page must not be repeated as current behavior. Its UI-current-tab feature is still [open #933](https://github.com/ChromeDevTools/chrome-devtools-mcp/issues/933). Typed tools handle dialogs/uploads but lack a download lifecycle/save API; request cancellation is not fully propagated into tool actions. [Release](https://github.com/ChromeDevTools/chrome-devtools-mcp/releases/tag/chrome-devtools-mcp-v1.12.0), [tool reference](https://github.com/ChromeDevTools/chrome-devtools-mcp/blob/main/docs/tool-reference.md), [request handler](https://github.com/ChromeDevTools/chrome-devtools-mcp/blob/main/src/index.ts).
- **BrowserMCP product 2.0:** released 26 October with pairing, multi-client operation and popup Stop/Resume. Its public GitHub source still represents an older incomplete build with missing monorepo components. The new product cannot currently be treated as a verified reusable open-source implementation. [Changelog](https://browsermcp.io/changelog/), [public source/build qualification](https://github.com/BrowserMCP/mcp).
- **hangwin/mcp-chrome:** MIT; stable 1.0.0 on 29 December 2025, latest master change 6 January 2026. Popularity does not offset that maintenance gap and unresolved connection/profile issues. Open security reports are allegations, not reproduced vulnerabilities in this research. [History](https://github.com/hangwin/mcp-chrome/commits/master/), [release](https://github.com/hangwin/mcp-chrome/releases/tag/v1.0.0), [issues](https://github.com/hangwin/mcp-chrome/issues).
- **agent-browser 0.39.4, 26 October:** Vercel Labs, Apache-2.0, broad CI including macOS/Windows and native browser tests. `--auto-connect` targets running Chrome, whereas `--profile` copies profile data to a separate browser. It is a credible maintained driver; its CLI/daemon model is less direct for our persistent JavaScript objects. [Release](https://github.com/vercel-labs/agent-browser/releases/tag/v0.39.4), [CI](https://github.com/vercel-labs/agent-browser/blob/main/.github/workflows/ci.yml).
- **Browser Harness 0.1.13, 4 September:** Browser Use-maintained MIT Python/CDP workspace. It supports the running browser but initial target selection is not verified foreground selection. It does not remove the need for Companion's tab/session contract. Its published task comparison used cloud browsers and does not establish local authenticated-Chrome reliability. [Project and disclosed experiment](https://github.com/browser-use/browser-harness), [daemon](https://github.com/browser-use/browser-harness/blob/main/src/browser_harness/daemon.py).

## Replacement boundary and qualification

Keep native CuaDriver, the persistent evaluator, host Stop/session authority, diagnostics and disposable labs. Replace browser transport behind the existing provider interface. Avoid copying another project's low-level implementation into Companion when a supported library/service interface exists.

The proposed reduced extension would return Chrome's actual active tab and corresponding CDP target identity, without carrying browser commands. Chrome documents both [active/last-focused selection](https://developer.chrome.com/docs/extensions/reference/api/tabs#method-query) and [target metadata containing tabId and target id](https://developer.chrome.com/docs/extensions/reference/api/debugger#type-TargetInfo). Exact profile binding, acquisition races and stale-target behavior still need testing. This reduces custom ownership; it does not make that component automatically correct.

Before choosing the replacement, run unchanged upstream behavior against the existing fixture corpus: actual profile connection, duplicate URLs/current selection, background nested-frame actions, a dialog paused beyond 15 seconds, Stop during waiting input, reconnect, and simultaneous same-URL downloads with verified artifact ownership. Use published source versions and retain failures. Do not redesign the whole facade before these results.

If direct CDP cannot meet the authorized existing-profile connection requirement, trial Playwriter's public connection SDK next. Evaluate jackwener/BrowserMCP as an independent service if its stronger product semantics justify accepting a young dependency. Keep the current custom implementation as a comparison/rollback candidate rather than continuing feature expansion by default.
