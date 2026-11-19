# CUA fix decisions — 15 November 2026

Current decisions from the user's review. This supersedes the implementation scope/order in [the original forensic plan](CUA_WHATSAPP_FIX_PLAN_2026-11-15.md). The [complete API audit](CUA_API_COMPATIBILITY_AUDIT_2026-11-15.md) records every exposed API, grouped root causes, evidence and acceptance checks. Only approved lifetime wording has been applied in source; runtime behavior and native fork are unchanged.

**16 November refinement:** use direct native operation/argument/result mapping and native operation validation. Retain Oko-owned window/session/Stop and permission checks. Remove the old `clickCount` API rather than supporting an alias; update callers and documentation together. No new wrapper action whitelist or general argument-validation framework is proposed. Concise verification defects are tracked in [bugs-cua.md](../../../../bugs-cua.md).

**Latest decisions:** separate binding from observation, but retain `getAXState()`, `getScreenshot()` and `getAXStateAndScreenshot()` for now. Map those getters to the native modality flags; adding public `app.getState()` is not required for this cleanup. Foreground work is deferred as CUA-003 in [bugs-cua.md](../../../../bugs-cua.md), outside the upcoming implementation scope. No authorization or runtime behavior was changed.

## Agreed direction

| Item | Problem | Fix to carry forward | Status |
|---|---|---|---|
| F1/F3 — input mapping | Targeted native typing loses its target/options in our facade; AX `clickCount:2` reaches ordinary click instead of native double-click. | Map native signatures faithfully, use native `doubleClick`, remove the old count form, and let the driver validate forwarded operation arguments. Preserve Oko scope/lifecycle checks. Native typing fallback still needs qualification. | Cleanup direction agreed; implementation pending. |
| F2 — action outcomes | Wrapper reads response `delivery_mode` instead of `delivery.mode`, discards route/effect and nested error detail; facade returns void. | Decode existing native results through agent return values and sanitized diagnostics; retain uncertain/partial outcomes and fork selection validation. | Accepted for planning; not implemented. |
| F4 — action vocabulary | Native accepts its displayed action names; our separate AX-prefixed whitelist rejects them. | Forward native action names and preserve native errors/fallbacks; remove the duplicate vocabulary. Keep target action metadata available to the agent. | Revised to avoid duplicate validation; implementation pending. |
| F6 — identity/value preservation | Model regex dropped the conversation name; the API sweep also found silent clipping in query results. | Retain complete structured identity/value data, disclose bounded omissions, and use narrower lossless reads for exact checks. Existing native `verify_state` is an optional bounded predicate primitive, not a recipient oracle. | Generalized correction identified; implementation pending. |
| F8 — neutral observation | Binding emits AX, docs prescribe AX first, and screenshot-only calls also refresh AX. | Separate binding from observation and keep the three existing getters, mapping each to the correct native AX/image flags. Retain structured data and expose effective capabilities; instructions choose by task evidence. | Separation and getter retention explicitly agreed. No behavior change yet. |
| F7 — lifetime | Reference said only “same live session”; developer docs incorrectly said transport closes each turn. | State accepted-turn binding lifetime and rebind/observe on continuation; distinguish evaluator reset from idle transport reuse. | Applied in bundled source reference and developer documentation; not deployed. |
| Foreground wiring | The host passes a foreground-allowed flag that never reaches the provider; all input remains background. | Tracked as CUA-003 in the bug file; resolve effective policy and native delivery together later. | Deferred by user; excluded from upcoming implementation scope. |

## Boundaries

- **Native fork frozen for this work.** F5 multiline AX filtering and F1's proposed native keyboard-focus guard are deferred. Do not patch vendor, change the native pin, or claim wrapper-only targeting proves field-safe fallback.
- **F9 historical evaluation work excluded** at the user's request. Existing evidence remains in the forensic record.
- **F6 generalized:** no new opaque-reference system or WhatsApp-specific recipient resolver. Preserve existing structured observations without silent field clipping. Native verification already exists but cannot certify arbitrary task identity.

## Open decisions and verified comparisons

| Question | Verified answer / remaining decision |
|---|---|
| Does successful AX press prove focus? | No. Activating a control and keyboard focus are separate. Wrong-field typing is a real failure; whether WhatsApp mishandled the original press is unresolved. |
| Why our `typeText(text)` API? | The focus-only signature predates the native-driver integration. Commit `fdaa6f1` adapted the existing facade to a subset of driver operations. No per-feature rationale for omitting targeted typing was found. Preserve the wrapper's session/window/Stop ownership; improve its mappings rather than expose an unguarded driver escape hatch. |
| Built-in CUA versus ours | The retrieved built-in reference documents native macOS typing at current focus; its optional field index is documented for Linux. Browser tabs have a separate targeted signature. This compares public contracts, not OpenAI's private implementation. Crucially, the authoritative fork has a separate JS API that DOES expose `app.doubleClick()` and targeted typing. The earlier comparison omitted that API. |
| What does our native driver provide? | `type_text` accepts an element token or a coordinate focus-and-type target, plus background/foreground delivery. Our wrapper forwards only PID/window/text and hardcodes background. Targeting exposure remains open; native fallback limitations remain while the fork is frozen. |
| Does native double-click exist? | Yes: both `app.doubleClick()` and `double_click` at pin `15f6e4a`. An AX token uses `AXOpen` if exposed, otherwise a real double-click at its center. Remove our `clickCount` form and expose that native operation. No legacy alias or fork implementation. |
| What does separating binding and observation mean? | Native `getApp` resolves the app/window without a state capture; native `app.getState` performs the observation. Oko will keep its three observation getters while separating them from binding and correcting their native modality requests. Preserve exact-window binding; no public method rename is needed. |
| Where is the lifetime contract? | Updated the opening of `ComputerUse/src/native/documentation.ts`, emitted by `rewriteDocumentation`, and `ComputerUse/docs/UPSTREAM_NATIVE_REPL.md`. Bridge already states accepted-turn persistence. No evaluator/authority lifetime change. |
| What is blocking foreground input? | Coordinator sets `foregroundAllowed:true`; bridge passes it; server validates the setting but does not pass it into provider behavior, reports `background_only`, and provider hardcodes background actions. Native supports explicit foreground delivery. Exposing a policy-checked per-action mode is a pending wrapper decision, not an automatic retry or guaranteed WhatsApp fix. |

## Evidence pointers

- Wrapper: [facade](../../../../ComputerUse/src/runtime/facade.ts), [provider](../../../../ComputerUse/src/native/provider.ts), [server](../../../../ComputerUse/src/server.ts), [bundled reference](../../../../ComputerUse/src/native/documentation.ts).
- Host policy: [coordinator](../../../../Sources/AppCoordinator.swift), [bridge](../../../../Sources/ComputerControl/ComputerUseBridge.swift).
- Native source, read-only at `15f6e4a`: `/Users/aryaveer/Projects/cua/libs/cua-driver/rust/crates/platform-macos/src/tools/{type_text,double_click,click}.rs` and `input/ax_actions.rs`.
- Capture: session `5969E801-F2DA-4A38-A271-94F73DF2332B`, text lines 713–714 and 755–756 confirm the lossy regex; screenshot calls/results are 581–582 and 723–724. No private chat content copied here.
- Focus semantics: [Apple AX action API](https://developer.apple.com/documentation/applicationservices/1462091-axuielementperformaction), with separate focus attributes and native focus-readback helpers. A successful action response is not a field-focus postcondition.

## Observation API comparison — verified 16 November

| Surface | `getApp` | Window observation |
|---|---|---|
| Built-in CUA public reference | Returns binding and automatically displays AX. | `getAXState`, `getScreenshot`, `getAXStateAndScreenshot`; no native-app `app.getState` is documented. |
| Pinned native CUA JavaScript API | Resolves app/window metadata; no AX/image capture. | `app.getState(options)` calls native `get_window_state`; the two modality flags already exist and default true. The three built-in-style getter names are absent from this prelude. |
| Current Oko wrapper | Binds an exact window and automatically reads/emits AX. | The three built-in-style getters; no `app.getState`. Screenshot getter still asks native for AX plus image, then hides the AX output. |
| Agreed Oko cleanup | Bind an exact window without automatic observation. | Keep `getAXState`, `getScreenshot`, `getAXStateAndScreenshot`; map them internally to AX-only, image-only and combined native requests. |

`cua.getState()` in built-in CUA and Oko is global inventory, distinct from native `app.getState()` for one window. Native flags: AX-only = true/false; image-only = false/true; combined = true/true (`include_accessibility_tree` / `include_screenshot`). Both false is invalid for an ordinary read. Native `getApp(name)` follows the app's frontmost window; supplying an exact window pins it. Preserve Oko's explicit pinning when adopting the API. Built-in facts come from its freshly retrieved public tool reference, not private implementation inspection.

Foreground mode and approval UI are deferred to CUA-003; do not block the current cleanup on that discussion or enable foreground as part of it. Other fixes are grouped in the API audit; only lifetime wording is applied in product source.
