# Computer control — implemented contract

Status: source implementation with signed native trials on 16 October 2026. The real App Server/skill/CLI path and service safeguards were exercised. Native AX window acquisition now works independently of compositor thumbnails: Notes and Chrome returned complete trees; Settings returned a correctly marked partial tree. Background Notes creation and direct text replacement were verified with fresh AX readback. Native text, screenshot and input acceptance is tracked separately in [the measured report](COMPUTER_CONTROL_NATIVE_ACCEPTANCE.md).

## Ownership

```mermaid
flowchart LR
    A[Codex and bundled skill] --> B[Existing command execution]
    B --> C[companion-control CLI]
    C -->|authenticated Unix socket| D[Executor inside Companion.app]
    D --> E[AX / ScreenCaptureKit / CGEvent]
    D -->|journaled result| C
```

`ComputerControlService` owns credentials, listener, run leases, the serial mutation lane and recovery journal. `NativeComputerControl` owns AX objects and observation mappings on that lane. The executable in `Contents/MacOS/companion-control` only forwards JSON; TCC-sensitive operations run in Companion. There is no separate helper `.app`, MCP service or new framework dependency.

Production workers register the bundled skill root using `skills/extraRoots/set`, verified against the installed 0.157.0 schema and an actual isolated App Server discovery handshake. Native `skills/list` exposes it in the existing composer selector. Its skill input also accompanies production turns, allowing ordinary voice requests to use it. Runtime paths and policies are separate per-turn data, hidden from restored user-message presentation. Personal skills/configuration remain unchanged. Tests keep this service opt-in at the worker boundary.

## Permissions and policy

The menu's **Allow computer control (Accessibility)…** explicitly requests native AX access from Companion. **Allow Screen Recording…** retains the existing request path. `doctor` only preflights Accessibility, Screen Recording and Event Synthesizing. It never prompts. Either observation modality can be unavailable independently; actual control requires AX access. XCTest, OpenAI's helper and signed Companion are different permission identities.

**Allow foreground control for next request** is in the composer attachment menu and app menu. It defaults off, consumes only when a submission is accepted, and snapshots into that submission. Later toggles cannot alter queued requests. New conversation/reset clears it. The CLI cannot elevate native policy; user history marks requests with foreground allowance.

Background input never activates an app, switches Spaces or falls through to global input. Foreground delivery activates and raises the selected AX window and verifies its keyboard-window identity. Background input checkpoints and completion sample the frontmost app, pointer and original focused-element identity, including other windows in the same app. A detected change pauses further mutations for that run; observations remain available. Missing evidence is `null`, not unchanged. Concurrent human changes cannot be causally attributed from before/after samples, and transient changes can escape those samples. Focus/pointer restoration is not attempted because it could overwrite newer user activity.

## Lifetime and recovery

Queued requests have policy but no credentials. The adapter creates a session when executing a request. Owner-only credentials live in `Scratch/ControlSessions/<run UUID>/session.json`. The socket uses a short, random owner-only temporary directory to respect macOS Unix path limits. Connections validate peer UID, token and endpoint. This is transport authentication, not isolation from arbitrary code already running with the user's full access.

Each operation has a caller-retained UUID. Admission records `running` before scheduling work. Identical requests return the existing result; changing input under the same ID is refused. Read-only `status` can recover results after disconnection/revocation. Unknown status does not prove absence of an effect. No automatic replay occurs. In-memory journals retain at most 32 sessions and 1024 operations/session; they are not crash-durable.

Stop/Force stop, reset, conversation changes, terminal turns and shutdown revoke mutations synchronously without waiting for external AX IPC. Work past its dispatch checkpoint may still have effects; subsequent units check the lease. Already-emitted mouse/key downs get cleanup releases only to the original live process generation. New-run work remains behind old in-flight work on the same lane. Cancellation is not rollback.

AX calls use a 0.5s messaging timeout; traversal has a 5s budget and returns partial evidence. Screenshots reuse the existing 6s capture bound. A socket wait can return `running` while admitted work settles. No whole-turn timeout was added. AX IPC never blocks the main actor; short workspace/clipboard operations use it.

## Observations and actions

The [bundled command reference](../Resources/ComputerSkills/companion-computer-use/references/commands.md) owns argument shapes. Mutations require a current-run snapshot. Discovery enumerates application AX windows and retains run-bound `windowRef` handles. No compositor surface is promoted to an AX window by matching its title or size. Numeric PID/window-ID targeting requires a unique exact mapping already discovered in the same run.

Snapshots contain process launch identity, native AX window bounds/title, separate capture bounds/alignment, independent AX/image times, bounded elements, explicit focus/selection even outside the traversed subtree, pointer, readable tree and canonical JSON files. Secure values are omitted. Query failures/limits produce partial evidence. At most 16 live snapshots and a 256 KiB editable-value budget per observation are retained. Live AX references plus role/frame/identifier/label fingerprints protect against sibling-index drift. Semantic validation checks current process generation, retained AX-window membership, title and geometry. It does not query Quartz. An optional private read bridge associates an AX window with its native CGWindowID for screenshot capture; unavailable mapping is explicit and leaves AX operations usable. Saved files do not recreate action authority after restart.

Action references expire after 30 seconds and revalidate identity, title and geometry. Window discovery retains at most 256 handles for the current run; a new run drops the previous registry. Discovery has a five-second budget and reports partial coverage. Rediscover after a title/geometry change. Direct edits also compare observed value/selection. Acquisition is not atomic; these checks do not prove every pixel is unchanged. Screenshots require aligned current AX/Quartz geometry and use `NativeWindowCapture`/`SceneArtifactStore`, including the existing 4096-pixel cap. Crops record source size, pixel origin and delivered size. Mapping is delivered top-left pixels → full source pixels → global Quartz points, including Retina scaling/negative monitor origins. A returned path must actually be loaded by the model's image-reading tool.

Generated run folders older than 24 hours are pruned opportunistically on new sessions, excluding the current run. No permanent archive or continuous recording exists.

The interfaces cover AX actions, exact menu paths, explicit value/selection/caret edits, reference/coordinate clicks, Unicode typing, key chords, plain/HTML paste and AX-page/event-pixel scrolling. Coverage remains app-dependent:

- AX text reads accept strings and attributed strings. A missing value remains unknown unless the public AX character-count attribute explicitly reports zero. AX edits require complete captured text and verify exact value readback when supported; verification includes a field reference, readback digest and timestamp. Other actions generally return dispatched/unverified and need a fresh observation of the intended postcondition.
- Coordinate `auto` can invoke an equivalent AX action; caret placement and double-clicks use events. A possibly dispatched AX action never falls through to another route.
- Background public events use `CGEvent.postToPid` and public window hints. Raw events require a current exact native window-ID mapping with equal AX/Quartz geometry. The app's AX keyboard window must match the pinned window; keyboard sequences retain the input receiver between units. OS dispatch is not receiver-consumption acknowledgment.
- Rich paste requires plain fallback text. Clipboard items/formats are preserved (up to 8 MiB) and restored only while both the change count and private ownership marker still match the controller's write. Newer user copies are preserved, including a copy arriving before change-count sampling. The public pasteboard has no atomic compare-and-swap, so a write between the final check and restore remains an OS-level race; native testing cannot establish a universal guarantee. Restoration state is returned, and failed writes/restores are retry-unsafe. Formatting and actual insertion require app-specific verification.
- General dragging, free pointer movement, browser DOM integration, separate desktops and app launching are deferred. A closed app must be opened by the user or a separately authorized application integration. Minimized/off-Space action coverage is unproven.

## Gates and acceptance

**Experimental window identity (limited native trial)** is independent of event delivery and defaults off (`ComputerControl.experimentalWindowIdentity`). It snapshots into the accepted request policy. The app optionally resolves `_AXUIElementGetWindow` using `dlsym`; a missing symbol or failed query leaves capture mapping unavailable. It verifies the exact ID's owner against the complete Quartz catalogue and never chooses a similar sibling. This is a private read API, not an Apple-supported identity contract. Temporary launch-argument overrides are used only for explicitly authorized native evaluation. Raw event geometry checks remain independent.

Exact capture validation first queries the requested ID and then checks the full catalogue if omitted. The same requested ID, owner, bounds and title must still match; no different window is substituted. This addresses the off-Space/minimized lookup discrepancy documented by Peekaboo's regression fixture without claiming native compatibility for every such window.

**Experimental background routing (unvalidated)** defaults off and snapshots into accepted policy. `route=experimental` lazily resolves SkyLight `SLEventPostToPid`; absent symbols return unsupported, never `fatalError`. It retains exact receiver checks and adds no private focus assist. Operation diagnostics record native app bundle identity, macOS version, route and dispatch outcome without field/clipboard contents. This is a narrow comparison route, not demonstrated additional coverage.

Raw screenshot-coordinate clicks are disabled until an acceptance report matches the current model and macOS version. AX-reference clicks remain available. This is a development acceptance gate, not cryptographic attestation. No model switch occurs automatically.

After a separately authorized native/model trial, record delivered PNGs and a manifest:

```json
{"model":"gpt-6-luna","cases":[{"id":"small-button","image":"window.png","targetBounds":[420,180,80,30]}]}
```

Record predictions from the actual App Server/image-reading path:

```json
{"model":"gpt-6-luna","cases":[{"id":"small-button","x":450,"y":190}]}
```

Run `python3 scripts/evaluate-control-grounding.py MANIFEST PREDICTIONS --output REPORT`. It makes no model/network calls; checks PNG dimensions, bounds, complete unique cases and finite points; hashes inputs; and scores each target. A reviewed all-pass report can be installed at `~/Library/Application Support/MacVoiceCompanion/Codex/control-grounding-acceptance.json`. Runtime checks the model/OS, counts, case results and input hash fields. A representative fixture set needs dense/small controls, text/canvas, crops, Retina and multi-display cases. Passing it is not proof of universal targeting.

| Boundary | Automated evidence | Native status |
|---|---|---|
| Authentication, deduplication, recovery, serial cancellation | Real local socket/CLI, controlled executor | Readiness, policy refusal, Stop and Notes/TextEdit edit effects passed; native mutation dedup trial returned identical recorded reply |
| Queued policy, skill/session wire | Coordinator + deterministic stdio process + installed 0.157.0 discovery | Real composer → App Server → bundled skill/CLI exercised |
| Crop/Retina/negative-origin mapping | Geometry tests | Notes thumbnail reproduced even with exact ID; final guard refuses transformed geometry. Chrome full image observed |
| Clipboard restore/concurrent copy | Injected pasteboard | Real rich paste pending |
| AX/events and application results | Source compiles; boundary fixtures | Notes/Chrome/TextEdit AX acquisition and Notes/TextEdit actions/edits verified; Settings partial AX. Event/paste routes remain unaccepted |
| Model targeting | Offline scorer and runtime gate | Recorded trial pending; gate off |
| Private event route | Conditional code; gate off | No compatibility evidence |

For signed acceptance use disposable content, recording exact receiver, intended result, foreground app, pointer and unrelated editing destination for each route. Include overlapping sibling windows, closed/relaunched targets, denied permissions, stale/partial evidence, cancellation before/after input and concurrent human activity. Repeat formatted Notes through **Companion**, not OpenAI's helper. Investigate the previously blank OpenAI-helper screenshot separately; it establishes nothing about this executor's pixels.

References: [Apple AX model](https://developer.apple.com/library/archive/documentation/Accessibility/Conceptual/AccessibilityMacOSX/OSXAXmodel.html), [Peekaboo routing](https://github.com/openclaw/Peekaboo/blob/36c67478b49262a77608b5e6660ba8581ec3adf3/docs/commands/click.md), [background event reference](https://github.com/actuallyepic/background-computer-use/blob/52116acfe0f2f57174f5e0166881abe944cb6eeb/Sources/BackgroundComputerUse/Actions/Click/NativeBackgroundClickTransport.swift), [vision limitations](https://developers.openai.com/api/docs/guides/images-vision). No upstream automation framework is vendored. Window identity references inspected for this correction: [AXorcist exact-ID resolver](https://github.com/openclaw/AXorcist/blob/aaae51abf908403bbffc24d33d0de6540b4bc4b7/Sources/AXorcist/Core/AXWindowResolver.swift), [Peekaboo exact catalogue regression](https://github.com/openclaw/Peekaboo/blob/e7cbe3a561b09d83cf2b22f3bcc783297f710fa0/Core/PeekabooAutomationKit/Tests/PeekabooAutomationKitTests/WindowIdentityExactWindowLookupTests.swift). Identity bridging does not establish full Stage Manager rendering; see also the [public Codex thumbnail failure report](https://github.com/openai/codex/issues/38348), which is an external report, not confirmation of our causal diagnosis.

## Validation evidence

- Controller increment: 246 automated integration tests passed, zero failures. The later paged-history correction passed 49 focused client/protocol tests; the final full run passed 255/256, with the previously recorded one-pixel panel discrepancy, documented in the acceptance report. Three offline scorer tests and bundled skill validation passed. The initial unsigned Release build includes the CLI and skill. On 16 October, the owner separately authorized signed rebuild/relaunch and native trials; see the linked acceptance report.
- Installed App Server 0.157.0 accepted `skills/extraRoots/set` and discovered exactly one bundled skill in an isolated temporary home, with no model call.
- One earlier integration run observed a one-pixel vertical frame mismatch in `NativePanelIntegrationTests.testSharedCompactContentStaysPinnedAndUsesStableWindow`. It passed on subsequent runs; the cause is unresolved and the assertion was not relaxed. This is separate from controller compatibility.

Debug builds accept `--show-conversation` to open the existing composer for authorized native acceptance. Release builds ignore this test entry point. AX-only observation failures retain their underlying error rather than suggesting permissions generically. Transformed capture geometry returns an explicit image error while AX remains available. Background AXRaise is refused before dispatch; app-wide menu actions also validate the selected keyboard window.
