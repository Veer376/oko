# Browser targeting implementation checkpoint

26 October 2026. **Source candidate verified; not deployed.** This checkpoint completes the initial diagnostic foundation and a bounded connection-probe harness. It does not implement invocation-tab context, current-tab acquisition, website approval UI or connection reuse across turns.

## Implemented

The existing Companion diagnostic context now supplies a local UUID tool-call identity alongside interaction/submission/run identities. Dynamic-tool dispatch captures that context before suspension. The computer-use bridge and transport retain it through admission, bootstrap, initialize, request/response, Stop, cleanup and late-result discard. Structured failure correlation, delivery and cleanup are decoded from validated MCP `structuredContent.error`; agent-visible text is not parsed for diagnostic identity.

MCP calls carry the versioned correlation envelope in `params._meta["dev.macvoicecompanion/diagnostics"]`, outside model-authored code and arguments. The backend accepts these IDs only after its existing host lease check. Correlation neither grants authority nor changes admission. Standalone or denied requests remain untrusted; malformed metadata does not change execution behavior.

The backend adds bounded phase spans to its existing journal, including actual worker startup, Chrome process/token preflight, the Playwright connection factory, returned CDP readiness, target/document validation, borrowed-tab permission checks, locator/snapshot work and retirement. Worker events keep their original instance, sequence and timestamp while the parent records receipt order. A constructed worker is not a connected browser, and an attempted browser RPC is not proof of target effect. Factory-internal connection steps remain combined rather than assigned invented timings.

The app/backend inspectors preserve these fields and select by interaction/tool/operation. `scripts/computer-use-timeline.py` joins their already-allowlisted metadata by UUID in one command. It reports source coverage, missing/rotated/omitted data and output limits. It also reads app collection health: dropped records, stale/missing health or a different launch cannot appear complete merely because both sides retain some events. It does not infer a shared monotonic clock, read page contents, replay input or install anything.

```sh
python3 scripts/computer-use-timeline.py \
  --interaction LOCAL_INTERACTION_UUID \
  --backend-directory /absolute/private/backend-diagnostics
```

Use `--tool-call LOCAL_TOOL_UUID` for one call. The backend reader is the adjacent development repository's existing `scripts/diagnostics.py`; an absent/inaccessible reader yields an explicit unavailable source. The installed app/helper/runtime still use their prior builds until a separate deployment.

## Connection proof

Backend `scripts/chrome-session-probe.mjs` validates an explicitly supplied, owned endpoint marker and accepts only a loopback browser WebSocket. Without `--authorized`, it performs discovery only. Its raw CDP channel allows version, explicit tab/page inventory and window lookup commands. CDP's default inventory excludes tab targets, so the explicit filter is tested on the wire. Reports contain capability/count/timing metadata, not endpoint strings, page titles/URLs or snapshot contents.

An additional opt-in Playwright proof requires an exact page target ID. It brackets a bounded ARIA read with main frame/loader validation. The connection can initialize other pages: `noDefaults` does not mean untouched browser internals or single-page attachment. An outer supervised process deadline bounds otherwise unbounded CDP/Playwright waits, and reports whether the probe process exited. This is not proof of host Stop or application effects.

The standard marker at the personal Chrome profile root returned `marker_access_denied`, including after a scoped read check. The probe returned this same discovery result and confirmed its own process exit. This does **not** prove remote debugging is disabled, the endpoint absent, or direct CDP incompatible. No settings/security protections were bypassed. A live direct-CDP attachment and window/tab/page mapping remain unverified.

The same installed Chrome 156 binary was separately launched headless with a new empty temporary profile and localhost fixture. The real CDP inventory exposed one tab target with active metadata and one page target. Playwright connected and read the explicitly identified page, with frame/loader validation and confirmed probe-process exit. Its profile was removed afterward. This proves software/protocol compatibility on that fixture; it does not prove personal-profile authorization, native foreground mapping or invocation-time selection. The single observed duration is not a latency distribution or user-experience benchmark.

## Verification

- Final Companion automated integration: **461 XCTest tests and 11 Python tests passed**, including the reviewed host-cleanup outcome correction.
- Focused Swift suites: **109 tests passed**, followed by the added structured-failure test and two cleanup-response tests. The final full integration includes those cases. Host failure receipts remain failures with or without a structured error, and successful cleanup retries retain their completed outcome.
- App diagnostic inspector: **37 Python tests passed**; joined reader: **5 Python tests passed**.
- A separate synthetic fixture passed through both actual inspectors and the joined reader, linking one tool call and two backend phase events with matching healthy app-capture metadata. A paired fixture with dropped app records correctly reports incomplete evidence. This verifies the reader chain, not a live signed Companion-to-Chrome request.
- Backend: **272 Node tests and 110 Python tests passed**, including **15 probe tests** and **11 new browser-diagnostic tests**. Cross-review also verified worker diagnostics cannot replace the parent request's validated operation/action categories.
- Probe tests cover command restrictions, tab filtering, private marker validation, malformed protocol responses, timeouts, subprocess termination, document changes, missing targets and sanitized outputs. These use a disposable loopback peer/fake browser, not the user's Chrome profile.
- Test-generated visual evidence was restored byte-for-byte to its pre-run baseline. No installed application, helper/runtime, browser preference, credential, TCC or signing configuration changed.

Logs: `/tmp/companion-browser-trace-integration-final.log`, `/tmp/companion-browser-trace-swift-tests.log`, `/tmp/companion-browser-trace-structured-swift-test.log`, `/tmp/companion-browser-trace-host-cleanup-tests.log`, `/tmp/backend-trace-npm-final.log`, `/tmp/backend-trace-python-final.log`. Content-free reports and the disposable Chrome proof script are retained in the backend's ignored `research/evidence/browser-targeting-2026-10-26/`. This is local investigation evidence, not frozen personal-profile or signed-release acceptance.

## Next gate

The user approved the personal-profile read-only proof after this initial checkpoint. Its result is recorded below. Select direct CDP for the product only after exact profile/window/tab/page resolution and practical authorization are demonstrated; otherwise adapt the existing open-source extension acquisition layer. Keep Playwright for actions in either case.

Then implement both explicit target modes: resolve the invocation reference from `/context`, or acquire the browser's current tab now. Both produce pinned handles; neither follows later tab switches. Invocation-time exactness needs a proven selection source/sequence rather than a delayed active-tab query. Website permission, target intent and per-turn action authority remain independent.

Remaining work is owned by [computer-use-todos.md](../computer-use-todos.md) and [codex-todo.md](../codex-todo.md). Cold/warm live timing, automatic preservation of failed trials, website grant UI, target references/context serialization, reusable transport and combined signed acceptance are pending. No latency improvement or seamless current-tab product behavior is claimed by this checkpoint.

## Approved personal-profile proof

User approval covered temporary debugging enablement if needed, read-only attachment, disconnect and restoration. Chrome's actual `chrome://inspect/#remote-debugging` UI showed the checkbox already enabled and a local server at port 9222. The checkbox was left unchanged before and after the proof. A temporary settings tab was closed and the original selected public tab was restored. No page input, form action, navigation of a personal tab, credential read/export, TCC change or installed-runtime change occurred.

The protected endpoint marker remained inaccessible. Inspection of pinned Playwright 1.64.1 `resolveChannelEndpoint` established the sanctioned canonical `/devtools/browser` path, using the port displayed by Chrome. New `scripts/chrome-approved-session-proof.mjs` connects directly to that explicit loopback endpoint; it neither scans ports nor reads around the protected profile directory. A private configuration selects the proof mode and preidentified public-page precondition; that temporary file was removed after use. The supervised process bounds protocol waits and cleanup. Each sequential trial used one Playwright connection and disconnected with confirmed process exit.

The strict active-tab trial connected successfully, then refused target resolution before reading a snapshot because its complete-metadata requirement was unmet. That failed trial is retained. An explicit, separate `native-observed-unique-page` trial matched exactly one already-observed page in the live inventory, pinned its CDP target ID, read a bounded ARIA snapshot and checked unchanged main-frame/loader identity and page/window identity afterward. The snapshot content was discarded; the report retains its byte count only. This is an exact selected-page attachment proof, not implementation or acceptance of a current-tab API.

The second trial reported 18 tab targets, 17 page targets, boolean active metadata on 17 tab targets, one active tab and **zero page-parent links** in that inventory. The missing tab metadata's cause and the tab-to-page relation remain unresolved. Partial metadata must not be described as universally unavailable, and URL matching is only this controlled experiment's explicit precondition—not the product target identity strategy. The trial's historical `selectionUnchanged:true` means the selected page target/window was unchanged; it does not prove foreground/UI selection. The final script uses narrower evidence labels (`observedTargetUnchanged`, `activeSelectionValidated`, `foregroundMapping:unverified`).

Single-trial timings: strict-trial connection 6,174 ms before refusal; explicit-page trial connection 3,394 ms, ARIA extraction 31 ms and total measured work 3,547 ms. These are sequential samples, not matched cold/warm distributions, and include the behavior of the current running profile. No overall speed or connection-reuse gain is established.

UI setup used built-in native CUA after our installed Companion helper refused unambiguous ordinary-window input. The actual browser connection/read used our repository's proof harness and pinned Playwright. Companion desktop control was released and subsequently reported idle with cleanup confirmed. No native-helper targeting correction is claimed from this proof.

The backend regression suite now passes **278 Node tests**, including six deterministic tests of the new proof: canonical endpoint validation, duplicate/changed targets, strict versus explicit-page semantics, one connection, document validation, sanitized failure inventory and disconnect. Previous Swift/Python results above remain historical validation of unchanged source. Raw reports, qualifications/restoration observations and source hashes are retained under ignored backend `research/evidence/browser-targeting-2026-10-26/personal-*`.

Next investigate authoritative tab-to-page and foreground-window/profile mapping using the existing authorized protocol/source evidence. A paired extension remains the fallback if direct CDP cannot meet those contracts. No additional personal-profile attachment or security-setting expansion is implied by this checkpoint.
