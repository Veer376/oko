# Native acceptance — 16 October 2026

Pre-commit recheck (17 October 2026): `scripts/test-integration.sh automated` passed all 268 tests; the three Python grounding-evaluator tests also passed. The earlier one-pixel panel failure did not reproduce in this run; its cause remains unresolved. No additional signed-app/native acceptance was performed for this recheck. The 16 October results below retain their original verification boundaries.

**Current result:** native AX discovery and background Notes/TextEdit semantic edits are verified in the signed app. Same-title sibling targeting, edit redelivery and selected-window menu refusal were exercised. Stage Manager full-window screenshots remain unsupported; transformed surfaces are refused while AX stays available. Private read/event routes and raw model coordinates are off in the running normal-launch app. The final integration run passed 255 of 256 cases; the previously recorded one-pixel compact-panel failure remains unresolved.


## Follow-up: native AX identity correction

The controller now discovers and retains application AX windows with run-bound handles, independently of compositor surfaces. The public AX path does not require a Quartz title/frame match. The optional exact native-ID read bridge is separately gated and defaults off. The signed app retained its signing identity and macOS 14 deployment target.

Measured through actual production composer → App Server → bundled skill/CLI → signed Companion:

| Case | Follow-up evidence |
|---|---|
| Public AX-only Notes, bridge disabled | Two complete trees, 269 and 25 elements; native AX bounds retained |
| Public AX-only Chrome | Complete tree, 44 elements |
| Public AX-only Settings | 187 elements; incomplete external queries truthfully mark the tree partial |
| Background New Note AXPress | Note count increased 16 → 17; a fresh editor with a new note identity was observed |
| Empty editor text read | AXValue absent, explicit AXNumberOfCharacters = 0; complete empty text retained; missing character count remains unknown |
| Background direct Notes edit | `text_verified`, exact immediate readback; fresh snapshot independently matched all 101 characters of disposable title/body |
| Independent read-only oracle | OpenAI helper inspected the already-created Notes entry and displayed the same title/body. It performed no creation/editing for this workflow |
| Interaction evidence for Notes action/edit | Foreground and pointer unchanged; unrelated input destination unknown (`null`), not asserted preserved |
| Expired snapshot | First edit refused `stale_snapshot`, zero units; fresh observation allowed the edit |
| Cross-run/invented handles, unmapped numeric target | Signed service refused each with `target_required`, zero units |
| Experimental exact-ID Notes image, before final guard | Correct native ID still returned a tilted 200×254 thumbnail for an AX window of 1017×665 points; pixels actually opened and inspected |
| Experimental exact-ID Chrome image | 2318×1602 full window, actually opened by the agent |
| Experimental exact-ID Settings image, before final guard | No image returned; AX tree remained available |
| Final signed capture guard | Notes and Settings returned AX with explicit transformed-surface image errors and null image paths; no thumbnail published |
| Capture after refusals | Chrome subsequently returned a 2318×1602 full window; independently opened and inspected |
| Background AXRaise | `foreground_not_allowed`, zero units |
| TextEdit same-title sibling edit | Two native windows both titled Twin.txt; identified by full fixture content. Only A was edited through its retained handle; exact readback matched, and a timestamp-checked post-edit snapshot showed B unchanged |
| Native edit redelivery | Identical operation ID and arguments returned the identical original `text_verified` result, including original observedAt/ref/hash |
| TextEdit interaction evidence | Foreground, pointer and unrelated editing destination all reported unchanged for this trial |
| Wrong sibling application-menu action | B was freshly observed as keyboard window; File > New targeting A refused `receiver_unproven`, zero units |

The exact-ID bridge establishes identity, not untransformed rendering. The final source guard compares AX and Quartz geometry before capture and refuses transformed surfaces instead of publishing a thumbnail as a native-window screenshot. Raw input independently requires aligned geometry. `AXRaise` requires explicit foreground delivery; application menu actions require the selected AX window to be the application's current keyboard window.

Native rendering for Stage Manager thumbnails is **not fixed**. Broad mouse/key/paste/scroll compatibility, formatted Notes paste, physical cursor and unrelated editing preservation, minimized/off-Space rendering, and model coordinate targeting remain unaccepted. No private event route or model-coordinate gate was enabled. The identity read bridge was enabled only through a temporary launch argument during its trial.

Automated follow-up: 246 integration tests passed with zero failures, including retained-window validation, exact-catalogue fallback, missing/zero text evidence, transformed capture refusal, transport/recovery/cancellation and existing application flows. Fixtures do not establish native compatibility outside the measured cases.

Local evidence: Scratch `window-identity-public-report.json`, `window-identity-bridge-report.json`, `window-identity-final-report.json`, `window-identity-default-policy.json`; supplemental `/private/tmp/companion-native-acceptance/window-identity-refusals.json` , `final-window-guards.json` and `history-frame-measurement.json`. The first report also records a model-supplied invalid session path; that caller error was separate from native window resolution.

### Large-history failure uncovered by the trials

A normal relaunch exposed a separate App Server client defect. A read-only isolated probe measured the stored conversation at 47 turns/428 items: the full history response was 2,690,782 bytes, exceeding the unchanged 2,097,152-byte line-framer bound. The largest individual item was 314,906 bytes. Diagnostics recorded a framing failure while loading that response; no history file was damaged or reset.

The installed 0.157.0 generated schema and live read-only handshake confirm `thread/turns/list` and `thread/items/list` work with experimentalApi=false. History now uses metadata-only thread/read, 20-turn metadata pages and four-item pages per turn. Resume also sets excludeTurns=true to avoid a second full-history response. Cancellation/connection epochs are checked after every page; cursor cycles, duplicate/foreign-turn items and malformed pages refuse. There is no historical input/tool replay. The per-line transport bound remains; individual oversized items remain outside this measured acceptance.

Focused history/protocol checks: 49 tests passed, zero failures, including 5.4 MB of fixture history loaded through bounded pages, metadata-only resume of a large stored thread, cancellation, cursor cycles and foreign-turn ownership. The signed app successfully restored the original conversation through paged history; a subsequent native follow-up also completed using metadata-only resume. The real CLI doctor confirmed foregroundAllowed=false, experimentalWindowIdentity=false, experimentalRouting=false and visualGroundingEnabled=false. Notes then returned 277 elements with no AX error/truncation and no capture mapping, proving the public semantic path remains usable with the private bridge off.

The final broader post-history integration run executed 256 tests: 255 passed, with one failure. It observed the previously recorded one-pixel `NativePanelIntegrationTests.testSharedCompactContentStaysPinnedAndUsesStableWindow` discrepancy (`y=39` versus `y=38`). It repeated in the focused panel rerun. This failure was not hidden by loosening the assertion; its cause remains unresolved. The earlier controller-only increment passed all 246 tests.

### Source flow checks before native testing

| Flow | Enforced boundary |
|---|---|
| Normal semantic operation | Resolve retained handle → verify generation/membership/attributes → capture current references → validate again immediately before dispatch |
| Stop during external AX validation | Synchronous lease revocation; checkpoint rechecks the lease after AX queries before emitting the next unit |
| Old run queued behind new work | Serial execution plus run-bound registry/snapshot guards prevents reuse; revoked requests do not dispatch |
| Closed/relaunched/moved/retitled target | Validation refuses instead of rematching a title, sibling index or similarly sized surface |
| Transformed screenshot | Exact ID association remains evidence of identity, but geometry gate refuses capture; AX acquisition stays independent |

These are source traces plus automated boundary fixtures; they are not claims of universal OS scheduling or hardware behavior.

## Initial trial: execution identity and method

- Tests ran in the actual development-signed Companion app, using its existing signing identity and macOS 14 deployment target. The owner explicitly authorized stopping duplicate instances and relaunching. The previous app bundle was backed up before rebuilding.
- Two initial Companion processes shared one bundle identity. One was attached to Xcode; the debugger intercepted termination. That debug session was stopped through Xcode, and testing continued with one process outside the debugger.
- A debug-only `--show-conversation` launch argument opens the existing composer. This avoids automating a windowless menu-bar extra. There is no alternative agent, execution backend, lease-creation endpoint or permission helper.
- Actual prompts were submitted through the composer. The production `CodexAppServer` supplied the bundled skill and run-specific runtime data; the model used the bundled forwarding CLI and app-owned socket. Separate direct CLI probes exercised rejection/recovery behavior against that same signed service.
- No permissions, Stage Manager settings, model, experimental routing or coordinate acceptance gate were changed. No AppleScript or alternate UI executor was used to create a note.

## Measured results

| Case | Observed result | Interpretation |
|---|---|---|
| Skill/runtime discovery and invocation | Model invoked the correct bundled CLI with its current session | Passed through the real App Server path |
| Permission readiness | Accessibility, Screen Recording and Event Synthesizing reported true | Preflight passed; this does not establish action compatibility |
| Notes AX-only snapshot | `observation_unavailable` | Failed before editing |
| Notes image-enabled snapshot | Image acquired and actually read; 200 × 254 pixels, zero AX elements, AX matching error | Capture works for the selected surface, but it was a tilted thumbnail, not a full usable window |
| Cross-app AX-only observations | Two titled Notes surfaces, Chrome and System Settings all returned `observation_unavailable` | Background target acquisition failed in this desktop configuration |
| Detailed Notes validation | Two AX windows; zero geometry matches and zero exact title matches | Thumbnail identity did not map to a retained AX window |
| Detailed Settings validation | One AX window; title matches, geometry does not | Direct evidence of compositor/AX geometry mismatch |
| Detailed Chrome attempt | CLI returned `session_file` before acquisition | Separate caller/path-validation failure; no AX comparison obtained in that attempt |
| Xcode observation control | Model selected the largest titled surface, “App Shortcuts Preview”; returned `target_changed` | Not a successful control case; cause of this refusal remains unresolved |
| Visible Notes control setup | Helper raise/Escape did not establish a normal full-size Notes surface in subsequent inventory | Blocked; do not describe this as a successful foreground or background baseline |
| Re-delivery of a completed read-only operation | Original recorded readiness reply returned | Recovery behavior passed; mutating-operation deduplication remains untested natively |
| Status after run revocation | Original result recoverable | Passed |
| New input from an expired run | `revoked`, zero dispatched units | Passed |
| Foreground policy elevation attempt during an active run | `foreground_not_allowed`, zero dispatched units | Passed; CLI did not elevate the accepted policy |
| Wrong session token | `unauthorized`, zero dispatched units | Passed |
| Actual composer Stop during a harmless `sleep 90` turn | UI changed to Interrupted; subsequent readiness and text-input requests both returned `revoked`, zero units | Passed. Replies arrived in 7 ms and 4 ms in this trial; these are single measurements, not performance guarantees |

## Demonstrated mechanism

Stage Manager was enabled (`com.apple.WindowManager` / `GloballyEnabled = 1`). The captured Notes surface visibly showed a tilted miniature. Inventory included thumbnails and menu-like strips despite describing its output as “Standard windows.”

The detailed Settings refusal reported:

```text
reported=1, boundsMatches=0, titleMatches=1, titleAndBoundsMatches=0
Quartz bounds: [-139,315,123,111]
AX bounds:     [240,84,740,668]
```

Notes reported a Quartz surface `[32,144,100,127]`, versus AX windows `[193,100,1017,665]` and `[484,83,466,717]`. Neither matched the selected surface's title or bounds.

`NativeComputerControl.windows()` currently treats layer-zero compositor surfaces as candidate native windows. `accessibilityWindow()` requires an exact bounds/title match. Under the measured configuration, those sources describe different objects/geometries, so the resolver refuses. `observe()` previously discarded the AX failure when no screenshot was requested, leaving only the generic `observation_unavailable`. The diagnostic build now preserves that cause and bounded geometry comparisons. No routing guard was relaxed.

This establishes the observed matching failure. It does not establish that every Stage Manager configuration fails, that macOS cannot perform background AX actions, or that all earlier `target_changed` errors share this cause.

## Initial trial: proposed next work (superseded by follow-up above)

1. Make retained native AX windows the identity boundary for semantic operations. Keep compositor surfaces and screenshots as separately identified visual evidence; do not label every layer-zero surface a standard application window.
2. Establish a tested mapping before enabling coordinate delivery. Cover Stage Manager, overlapping/sibling windows, duplicate/dynamic titles, minimized/off-Space windows, relaunch and bounds changes. A title-only or arbitrary size fallback is not a demonstrated fix.
3. Repeat the disposable Notes workflow, then TextEdit and the remaining route matrix. Test actual resulting content, clipboard restoration, held-input cleanup, background foreground/cursor preservation and mutation deduplication only after acquisition works.
4. Diagnose the isolated `session_file` caller failure and Xcode `target_changed` separately rather than folding them into the demonstrated geometry mismatch.

Rich paste, actual mouse/key/scroll delivery, exact-window background effects, model-directed coordinates and private routing remain **unaccepted**. No synthetic fixture pass substitutes for those native trials.

## Evidence locations

The application's own Scratch folder contains `native-notes-observation.json`, `native-cross-app-report.json`, `native-notes-visible-control.json` and `native-window-validation-details.json`. Its App Server rollout contains the actual CLI calls and replies. Local supplemental probe summaries are under `/private/tmp/companion-native-acceptance/` (`session-safeguards.json`, `active-run-safeguards.json`, `stop-revocation.json`). Credentials were not included in these summaries. Scratch/temp retention means these are local trial artifacts, not permanent repository fixtures.

## Final verification boundaries

- Controller increment: 246 integration tests passed before the additional history work. Focused controller/scene checks initially passed 34 tests; the transformed-surface regression was then included in the integration suite. Three offline grounding scorer tests and both bundled/installed skill validators passed.
- Final history/client/protocol checks: 49 passed. Full automated integration: 256 executed, one previously recorded panel frame assertion failed and repeated in a focused rerun. No assertion was weakened.
- Final signed app was rebuilt, signature verified and relaunched without temporary policy overrides. The original chat restored and successfully completed a read-only follow-up. Source controller behavior is unchanged from the native mutation trials; history read/resume is the additional correction.
- The disposable Notes entry remains. TextEdit A's document buffer was changed and B's remained untouched; this is not a claim that A was saved to disk. Both disposable fixtures remain open for inspection.
- Rich paste/HTML formatting, raw keyboard/mouse/scroll, general dragging, minimized/off-Space/multiple-display capture, exact transient focus preservation and broad OS/app compatibility remain unaccepted. No successful basic edit establishes those capabilities.

Final signed executable SHA-256 (after history correction): `9ae64f167c1354df3ae5ee797ce9aa3c5ff58e5239b49d516c6b5c4306fe7d61`.
