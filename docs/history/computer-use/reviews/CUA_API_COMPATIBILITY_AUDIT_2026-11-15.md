# CUA API compatibility audit — 15 November 2026

## Conclusion and scope

The old Oko facade was adapted to a subset of the native driver, rather than reconciled with its contracts. This explains several confirmed mismatches; it does not prove every WhatsApp failure has that cause. The original correctly targeted AX press still lacks a proven explanation.

**Correction to the earlier comparison:** the native fork has a JavaScript API, not just raw MCP tools. It exposes `app.doubleClick()`, `typeText(text, target, options)`, `hotkey()`, structured `getState()` and `verify()`. The earlier comparison missed this layer. The built-in OpenAI CUA documentation was an interface reference, not evidence about its private implementation and not the authority for this integration.

Reviewed all **6 global methods, 13 bound-app methods, 11 compatibility methods**, output helpers, provider mappings, result handling, and host lifetime/delivery wiring. Compared against the authoritative fork at `15f6e4a68cf2e18359d2070d40ee6acd32e39536`, including its JavaScript prelude, raw tool contracts and relevant macOS implementations. Oko base: `82073fed9faa5af2d02b5e7c7610a7bc1263b3f8`.

This is an audit and fix plan. The only applied product-source edit is the approved lifetime documentation; the corresponding developer paragraph was corrected too. No native fork, runtime behavior, installed release, permission, signing, or live-app changes.

**16 November cleanup refinement:** prefer direct native signatures/results and driver-owned operation validation. Remove Oko's old count form and unnecessary compatibility aliases; do not build a second action whitelist or operation validator. Preserve the existing Oko authority/lifecycle boundary. This refinement updates the remedies below without changing the recorded failures. Concise verification defects live in [bugs-cua.md](../../../../bugs-cua.md).

**Latest scope clarification:** separate binding from observation, retaining `getAXState`, `getScreenshot` and `getAXStateAndScreenshot` as explicitly requested. Map these getters faithfully to native modality flags; adding/replacing them with public `app.getState` is not required. All foreground work is deferred to CUA-003 in [bugs-cua.md](../../../../bugs-cua.md). The [current decision log](CUA_FIX_DECISIONS_2026-11-15.md) controls implementation scope.

## 1. Input intent is narrowed or silently changed

**Confirmed, P1.** Oko's `typeText(text)` discards any extra positional arguments. A native-style `typeText(text, field, {delivery_mode:"foreground"})` therefore executes untargeted background typing without rejecting the unsupported arguments. Both the target and delivery intent disappear. The native API also targets `pressKey`/`hotkey`; our adapter cannot. In incident A, Search was clicked but typing reached Composer: activation success had not established keyboard focus.

**Confirmed, P1.** Oko sends numeric `click(index,{clickCount:2})` to ordinary native `click` with `count:2`. The native AX path does not implement double-click through this count. Native `double_click`/`app.doubleClick` is a distinct operation: use `AXOpen` when supported, otherwise double-click the element center. Sending an ordinary press twice is not an equivalent implementation.

**Confirmed, P2.** Oko parses `pressKey("+")` into `hotkey(["",""])`. Native raw `press_key` accepts `+` or `plus`; native `hotkey` accepts an array. The native JS convenience parser also mishandles a lone `+` (its key becomes absent). Copying the entire native prelude would import this weakness too.

**Smallest coherent correction:** directly map native signatures while keeping Oko's session/window boundary. Forward targets/options on text/key operations and use the native hotkey and double-click operations. Remove the old `clickCount` form and update callers/docs; do not retain a compatibility alias. Forward operation options to the native validator and preserve its errors instead of maintaining duplicate Oko schemas. Keep focus-only typing explicit and keep `setValue` (replacement/selection) distinct from insertion. The driver cannot validate arguments that our facade has already discarded, so faithful signature mapping is required first.

Native validation was rechecked at `cua-driver-core/src/tool.rs:208,1998`: closed live schemas produce `invalid_arguments` for unknown fields before platform dispatch. The macOS `click` and `type_text` schemas are closed. This supports delegation for forwarded operation arguments, not a claim that JavaScript rejects excess positional arguments or every API uses the same validator. Oko-specific authorization and output/transport bounds remain Oko's responsibility.

Native JS also accepts token strings and selector objects; Oko currently accepts observed numeric indices or coordinate pairs. That narrower target vocabulary is not inherently wrong: Oko already resolves indices to native tokens with window/snapshot checks. Reuse this boundary first. Native option bags can carry scope fields, so do not copy unrestricted option spreading into Oko or allow caller options to override host-owned PID/window/session. Normalize names only where meanings actually match (`clickCount` versus native pixel `count`, for example, is not sufficient by itself).

**Limit:** target-aware native typing is not yet a proof that keyboard fallback cannot affect another field. Its fallback calls `focus_element` without establishing a reliable focus postcondition before typing (`type_text.rs:1236`; `ax_actions.rs:252`). Since native edits are deferred, expose the actual capability without advertising stronger field-safety guarantees. Qualification with Search and Composer is required before claiming this solves WhatsApp.

**Acceptance:** native-style target arguments survive or fail before dispatch; invalid targets never downgrade to current focus; AX and pixel double-clicks exercise the correct routes; single-key and hotkey-array tests include literal `+`; unknown effects are never blindly retried. Hardware acceptance is separate from payload tests.

## 2. Action results lose their meaning at two boundaries

**Confirmed, P1.** The provider receives typed native results but reads legacy top-level `delivery_mode` instead of `delivery.mode`, replaces effect with `not_independently_verified`, and drops route/escalation/partial-delivery details. Nested `error.code` and useful hints are also lost. Then the app facade awaits the result without returning it: actions resolve to `undefined`, preventing agent code from inspecting the native result.

An offline `suspected_noop / accessibility / background` response becomes `completed / unknown / not_independently_verified`. Here `completed` is transport completion, not proof that the UI changed. The original incidents contain 18 receipts with actual delivery unknown; their missing raw native responses cannot be reconstructed from this probe.

**Fix:** one per-tool result decoder used consistently by provider receipts, agent return values and error translation. Preserve native effect, route, actual delivery, delivered-count information, escalation and safe error details. Keep transport completion, input delivery and task verification separate. A refused action is no-dispatch only when its contract proves that; partial effects remain uncertain. The fork's `select_text` has its own verified-range result and must retain that validation rather than being forced into an unrelated result shape. Agent-visible evidence and sanitized diagnostics need different projections; do not copy UI text into ordinary logs.

**Acceptance:** native success, suspected no-op, verified refusal, partial delivery and lost acknowledgement retain their distinctions through the facade; nested errors preserve codes; Stop/late responses cannot publish success or resurrect authority.

## 3. Observation is AX-biased and loses structured evidence

**Confirmed, P2.** `getApp()` automatically obtains/emits AX text with no observation choice; instructions say “Read AX first.” `getScreenshot()` still requests AX (`include_accessibility_tree` defaults true), then hides its rows. This replaces the numeric target map even though the caller asked only for an image. Native screenshot-only reads can preserve current rows when its snapshot checks permit it.

**Confirmed, P1 for verification data.** Native `get_window_state` already returns structured label, value, identifier, actions, frame and parent information. Oko discards those fields and exposes the AX read as a string. The separate `query()` projection silently clips label/value/role to 512 characters and identifiers to 256, discarding ancestry/frame and display-only metadata. Its `completeness:"unknown"` describes search coverage, not clipped field values, so it does not disclose this loss.

Incident B additionally used a model-written regex that retained a control identifier while dropping the preceding conversation name/value. That is a demonstrated observation error, not evidence that the identity was absent from the original read or the sole cause of the whole failure.

**Neutral correction, not screenshot-first:**

- Make app binding select/pin the destination without capturing AX. Follow with an explicit observation.
- Keep `getAXState`, `getScreenshot` and `getAXStateAndScreenshot`; map their native `include_accessibility_tree` / `include_screenshot` flags to true/false, false/true and true/true respectively. A screenshot-only read must not invent an AX refresh; preserve/invalidate rows according to native snapshot metadata. No additional public observation API is required.
- Return bounded structured observations with identity and value intact. Compact text is a presentation, not the only data source. Do not silently clip decision-critical fields: retain their full value within the output budget, or explicitly report incomplete data and require a lossless narrower read before exact verification.
- Expose effective capabilities after native availability, wrapper support and host policy are applied. Driver support alone is not wrapper availability.
- Replace the unconditional AX-first instruction with task-dependent selection: use the representation that reveals the target and the needed postcondition; change approach when evidence shows a no-op or inadequate observation. Keep equivalent freshness/identity requirements for both modalities.

This removes implementation bias; it does not mandate that the agent split its actions evenly between AX and pixels. Pointer permission and foreground activation remain separate policy decisions.

**Existing generalized verification:** native `app.verify()` maps to `verify_state`. It checks bounded window/element predicates, can compare `value_equals`, and returns `satisfied`, `unsatisfied`, or `unknown` with stability evidence. Ambiguous value matches, missing/untrusted observations and inadequate stability can return unknown. Expose it through the same pinned-window/cancellation boundary if needed; no new verification engine is warranted. Its current selectors are role/label substring, not arbitrary exact identity predicates. Existence may succeed for multiple matches; it cannot certify a recipient or task completion by itself. Full identity context must still accompany the task check. Verification observations must also invalidate/update Oko's affected target maps.

**Acceptance:** screenshot-only payload excludes AX; combined reads retain both representations; same-window/sibling snapshot invalidation stays correct; values differing only beyond character 512 stay distinguishable; display-only/ambiguous/partial rows do not become unique actionable targets; verification unknown stays unknown. Multiline native filtering remains deferred with the fork.

## 4. Displayed actions and accepted actions disagree

**Confirmed, P2.** Native output displays short action names such as `press`. Oko's secondary-action method accepts only a small `AXPress`-style table. Native `map_action` already accepts its short names, AX-prefixed names and supported aliases. Oko independently redefined this vocabulary and made it narrower.

The window example is a different error: index `0` represented the whole window and advertised `raise`. The agent asked to **press the window**, rather than the Search control. `AXPress` versus `press` does not correct that target/action mismatch. `raise` is also not one of native `click.action`'s supported operations; showing an OS action does not make it executable through every wrapper method.

**Revised fix:** remove Oko's duplicate action whitelist and forward the native action vocabulary/errors. Keep advertised actions with observed rows so the agent can select a meaningful operation. The mistaken window press remains a target-selection error; it does not justify a new wrapper action-support cache or validation layer. Native dispatch owns operation support and legitimate selection/pointer fallbacks. Native behavior defects, if demonstrated, belong in the driver and remain outside this frozen-fork scope.

**Acceptance:** displayed supported names reach native unchanged; native failures retain their details; default click selection fallbacks continue to work. Any observation used to refresh action metadata must refresh its target too, not reuse an old row number.

## 5. Delivery mode belongs to host policy — queued discussion

`delivery_mode` chooses **how input reaches the app**, independently of how a target was located. AX versus pixels concerns observation/targeting. Background versus foreground concerns input delivery and whether the target window is activated.

Current wiring: `AppCoordinator` sets foreground allowed; Bridge passes the setting; server validates it but constructs a background-only provider and reports `background_only`; provider action payloads hardcode background. There is no implemented agent request → host approval → foreground execution path. A screenshot-derived coordinate click still requests background delivery. The configuration does not currently enable a usable foreground route.

**Deferred by user:** recorded as CUA-003 in [bugs-cua.md](../../../../bugs-cua.md). Do not enable foreground or add approval UI during the current cleanup. A later fix must reconcile the unused setting with effective native delivery support. Native already implements front/act/restore semantics (`tool_schema.rs:54`; `platform-macos/src/input/skylight.rs:1236`); no second focus controller is needed. Modifier-click availability remains linked to foreground support. Preserve Stop and never automatically replay uncertain input.

## 6. Lifetime wording — applied in source

The accepted user turn owns Oko's evaluator session. Bindings persist between its cells, then are cleared on retirement; the idle MCP transport may be reused. A continuation must bind and observe again. Updated the opening bundled reference in `ComputerUse/src/native/documentation.ts` and corrected the stale transport-close statement in `ComputerUse/docs/UPSTREAM_NATIVE_REPL.md`. No evaluator lifetime or authority extension. Source-only; installed reference unchanged until a later reviewed deployment.

## Complete exposed-API inventory

“Gap” means a capability is missing; it does not automatically justify implementing it.

| Current Oko API | Native counterpart / comparison | Disposition |
|---|---|---|
| `cua.listApps` | `list_apps`; renames fields, projects a small inventory | Valid adaptation. Consider retained metadata only when needed; not a proven failure. |
| `cua.listWindows` | `list_windows`; keeps identity/title, omits bounds/visibility metadata | Valid limited inventory; exact window selection is preserved. |
| `cua.getState` | Inventory via `list_apps`, not native **app** state | Remove the redundant inventory form in the coordinated cleanup; use `listApps`. |
| `cua.initialize` | Alias of inventory `getState`, no native initializer | Redundant compatibility alias, not a separate capability. |
| `cua.getApp` | Oko resolves/launches then pins and reads; native JS `getApp` follows frontmost unless explicitly pinned | Preserve exact-window binding/authorized launch. Remove forced AX observation; do not copy native window-following default. |
| `cua.rewriteDocumentation` | Oko reference emission; no native equivalent | Keep; lifetime wording now corrected. |
| `app.getAXState` | `get_window_state` with screenshot false and full tree | Faithful AX request but lossy string-only projection. `disableDiffing` is a documented no-op: full rows deliberately preserve mappings. |
| `app.query` | Fixed internally generated native `run_script` → exact-window `app.query/find` | Good existing ID/ancestry proof guards; remove silent clipping and retain needed metadata. Bound of 50/miss-inconclusive remains truthful. |
| `app.getScreenshot` | Currently AX+image; native supports image-only | Correct modality forwarding and snapshot handling. |
| `app.getAXStateAndScreenshot` | Native combined read | Valid request; preserve structured state and explicit image availability. |
| `app.click` | Native `click`; counts only implemented on pixel path | Remove Oko `clickCount` and expose native `doubleClick`. Native right-click can map directly too; a new name alone is not a reliability fix. Modifier and held-input options currently refuse. |
| `app.typeText` | Native target-aware `type_text` / JS `typeText(text,target,options)` | Missing targets/mode; extra arguments silently ignored. Correct with explicit contracts and native fallback caveat. |
| `app.pressKey` | Native targeted `press_key` or `hotkey` | Missing target and array-based hotkey; delimiter bug. Held duration explicitly unsupported. |
| `app.scroll` | Native `scroll` with `by:"page"`, integer amount and target | Limited but intentional. Native also supports line units. “Page” is native scroll units (targeted wheel uses nominal 600 pixels), not a measured viewport height. Fractional pages refuse. Preserve same-window visual grounding; native scroll has no `capture_id` input. |
| `app.selectText` | Fork-specific `select_text` | Strong existing exact-range/UTF-16/identity verification; preserve it. Return its verified result instead of void. No need to recreate selection. |
| `app.setValue` | Native `set_value` accepts strings; can replace value/select options | Mapping is valid; retain replacement/selection meaning and return result. Do not conflate with insertion or mislabel string input as a mismatch. |
| `app.performSecondaryAction` | Native `click.action` | Replace the separate wrapper vocabulary with direct native action options/errors. |
| `app.drag` | Native `drag` exists; Oko always refuses because capture binding is not mapped | Honest capability gap. Keep unavailable until coordinate/policy handling is qualified; no fake successful alias. |
| `app.paste` | No equivalent atomic rich paste/restoration operation; native clipboard primitives differ | Keep unavailable; clipboard write plus hotkey is not equivalent to promised rich/restore semantics. |
| `cua.computer` compatibility methods (11) | Same validated provider methods, not unrestricted native tools | Remove legacy method aliases in the coordinated cleanup; preserve a platform label only if consumed. |
| `nodeRepl.write`, `emitImage`, `console` | Oko evaluator output helpers | Separate from driver action semantics; no mismatch established in this audit. |

Native methods not currently exposed also include `doubleClick`, `rightClick`, `hotkey`, `waitFor`, `verify`, `zoom`, explicit `launch`, and generic `cua.call`. Double-click/hotkey address demonstrated mismatches. Verification is an existing optional general primitive; wait/zoom are capability gaps, not demonstrated bugs. A generic pass-through or wholesale switch to native `run_script` would require a separate authority/Stop review and is not recommended as this fix.

## Implementation grouping and validation

1. **Direct contract mapping:** preserve native arguments/results/errors and double-click/hotkey semantics with focused tests. Delegate operation validation to the native driver; retain Oko authority/lifecycle checks. Remove legacy forms and update callers/docs together, without a compatibility layer.
2. **Observation contract:** neutral modality choice, structured state, full critical values, truthful capabilities and optional existing verification. Preserve capture/snapshot invariants, current unknown coverage and ID/ancestry proof guards.
3. **Deferred delivery scope:** foreground support/configuration and any approval UI are tracked as CUA-003 and excluded from this cleanup. Preserve current delivery restrictions while changing signatures.
4. **Reference consistency:** lifetime wording applied; update other docs/examples with their respective implementations. Do not describe proposed capabilities as shipped.

Use existing facade → validated contract → provider → native boundaries. This is a focused reconciliation, not a new framework or fork rewrite. Correct duplicated vocabulary and schema/result expectations at these owners. Compatibility fixtures should include real pinned-driver shapes, not only mocks designed from the wrapper's own assumptions.

Offline characterization: [original probe](../../../../evaluations/cua-reliability-2026-11-15/contract-probe.mjs) and [full-sweep probe](../../../../evaluations/cua-reliability-2026-11-15/api-sweep-probe.mjs), with [results](../../../../evaluations/cua-reliability-2026-11-15/api-sweep-results.json). They use incident installed runtime hash `18050fdad850d90f47a69fca90803676a7beb921b0418b1cf9d649c82997c4ad`, release `6f25772d17f730517975`, and synthetic clients; the latter also evaluates the actual pinned native JS prelude. They reproduce loss of target/options, return values, delivery/effect, literal-plus parsing, query clipping and image-only modality; they establish native JS routing, not native UI success. Existing earlier focused suite: 45 passed. No hardware or WhatsApp input was performed. Process inventory was unavailable under the sandbox; no processes were restarted or controlled.

Current-turn validation: full-sweep probe passed; `npm run typecheck`, ESLint and Prettier checks for the edited bundled reference/developer document, and `git diff --check` passed. Cross-component integration and signed hardware acceptance were not run: only lifetime documentation changed in product source; proposed runtime changes remain unimplemented.

## Source map

- Oko API and adapter: `ComputerUse/src/runtime/facade.ts:47`, `native/contract.ts:5`, `native/provider.ts:79,322,443,526,562,571,617,668`.
- Host/result owners: `ComputerUse/src/runtime/runtime.ts:417`, `native/client.ts`, `src/server.ts:38`; `Sources/ComputerControl/ComputerUseBridge.swift:61,288`; `Sources/AppCoordinator.swift:135`.
- Native JS API: `/Users/aryaveer/Projects/cua/libs/cua-driver/rust/crates/cua-driver-core/src/script_tool/prelude.js:93`; query projection: `script_tool.rs:588`.
- Native verification: `cua-driver-contract/src/verification.rs:109`; `cua-driver-core/src/expectation.rs:245,515`.
- Native operations: `platform-macos/src/tools/{click,double_click,right_click,type_text,press_key,hotkey,set_value,select_text,scroll,drag,get_window_state}.rs`; action normalization: `platform-macos/src/input/ax_actions.rs:228`.
- Native result projection: `cua-driver-core/src/tool.rs:3540`, `action_record.rs`; typed tool list: `cua-driver-contract/src/lib.rs:107`. Paths in the last four bullets are relative to the native Rust `crates` directory unless absolute.

Native multiline filtering and field-focus fallback changes remain deferred. Historical task-evaluation repairs remain excluded. [Concise decisions](CUA_FIX_DECISIONS_2026-11-15.md) are the implementation-scope record; [original forensic plan](CUA_WHATSAPP_FIX_PLAN_2026-11-15.md) retains incident evidence.
