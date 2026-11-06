# Screen context and Mac control — research

Research date: 12 October 2026. This is a source-grounded capability assessment and proposed direction, **not an implementation specification or a claim of tested Mac control**. No capture, input automation, permission change or model request was performed for this research. Public repository source was inspected at the revisions listed below.

## 1. Recommendation and current position

Build a hybrid: a window screenshot for visual understanding, an accessibility/browser snapshot for structure, explicit focus/selection/pointer evidence for references such as “this”, and fresh observations for actions. Keep one conversation and explicit New conversation. An application change changes the scene, not automatically the thread.

The screen the user referred to and the screen an action will affect are different observations. Preserve the first; revalidate the second. Historical screenshots help explain a request but cannot authorize clicking an old coordinate on today's screen.

Use public, target-specific accessibility actions and browser/application integrations for background work first. Investigate a tested background computer-use backend for the remaining pixel actions. Universal, invisible control of every Mac application is not established by the inspected projects.

Companion baseline at the time of this research, before [stage 1 implementation](SCENE_CAPTURE.md):

| Capability | Implemented status |
|---|---|
| One conversation, New conversation, queue, Stop | Implemented in the Codex foundation |
| App-owned Codex home and scratch | Implemented |
| Persistent JSON-RPC client and asynchronous dynamic handlers | Implemented; default app registers no native tools |
| Image input | Server supports it; Companion's `run` currently constructs only a text item |
| Screenshot, AX tree, focused external field, selection, scene lease | Not implemented |
| Native clicks/text input, browser bridge, drawing | Not implemented |
| Continuous capture/history | Not implemented |
| Aggressive compaction policy | Not implemented in Companion; existing runtime defaults remain |

Evidence: [CodexClient.swift](../Sources/Agent/CodexClient.swift), [CodexAppServer.swift](../Sources/Agent/CodexAppServer.swift), [AppCoordinator.swift](../Sources/AppCoordinator.swift). The scene manager in [ARCHITECTURE.md](ARCHITECTURE.md) is a conceptual boundary, not an existing service.

## 2. Each context type: capability, limitations and direction

| Context | What it contributes | How to obtain it | Limitation / proposed use |
|---|---|---|---|
| Window screenshot | Diagrams, photos, canvas content, layout and visual relationships | ScreenCaptureKit window filter and screenshot/stream API | Pixels alone do not establish control identity or current actionability. Attach a clean target-window image initially. |
| Display screenshot | Menus, popovers, overlapping windows and surrounding desktop | ScreenCaptureKit display capture, excluding Companion overlays | More unrelated content and smaller text. Obtain when the request or visual context crosses the window boundary. |
| AX snapshot | Roles, labels, values, hierarchy, bounds, supported actions | ApplicationServices AX APIs | Coverage depends on the app. Custom canvases may expose only a generic container; traversal can time out or be partial. |
| Browser snapshot | URL, DOM/ARIA controls, selected text, focused field, headings and links | Browser extension/connected automation, or our own webview | A webview we own is not the user's existing Chrome tab. External browser integration is separate work. |
| Focused element | Likely destination for “write here”; caret/selection information when exposed | AX focused-element attributes; DOM active element | App activation and internal text-field focus are different. Do not substitute the field under the mouse. |
| Selected text | Explicit text the user is referring to | AX selected text/range or browser selection | Missing is not empty. Some apps do not expose selection, and rich editors differ. Clipboard-copy fallback modifies user state. |
| Pointer position / hovered element | Helps interpret “this button” or a visual location | Pointer coordinates plus AX hit test and optional image crop | Pointer is weaker intent evidence than an explicit selection/mark. Freeze it at invocation; later movement must not rewrite the reference. |
| Drawing / circle / region | Explicit spatial intent for images, charts and unlabeled content | Native overlay recording strokes/rectangles against a captured image | Keep clean pixels, marks and coordinate transform separately. Marked pixels may hide the underlying content. |
| OCR | Searchable text from pixel-only surfaces | Apple Vision text recognition | OCR reads text; it does not provide a real button handle or prove that a region is editable. |
| Document / URL identity | Exact source file or page instead of re-reading tiny pixels | AX document metadata, browser URL, application integration | Often unavailable. Title alone is not a unique document or window identifier. |
| Temporal context | What was visible before the request; transitions and recently viewed sources | Timestamped frame/snapshot history | Historical evidence is not current action evidence. Capture gaps must be visible. |

Apple provides [single-frame capture](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager) and an [exact-window filter](https://developer.apple.com/documentation/screencapturekit/sccontentfilter/init(desktopindependentwindow:)). The fetched documentation places SCScreenshotManager at macOS 14.0 and the window filter at 12.3, compatible with our current macOS 14 deployment target. Availability of any additional capture method must be checked individually.

[AX hit-testing](https://developer.apple.com/documentation/applicationservices/1462077-axuielementcopyelementatposition) returns an element at a screen coordinate. [Hammerspoon's AX interface](https://www.hammerspoon.org/docs/hs.axuielement.html) documents the app-dependent attributes/actions and tree queries; its [selection interface](https://www.hammerspoon.org/docs/hs.uielement.html) explicitly documents incomplete web-view support. [Apple Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images) supplies OCR. These APIs are useful together; none provides all screen semantics by itself.

For remote desktops, games, video and many drawing surfaces, visual understanding may be the only useful content channel. We should still retain the hosting app/window identity, even when its internal controls are inaccessible.

## 3. Clicky: vision, accessibility, or both?

The examined original Clicky voice path captures displays, labels image dimensions, sends them to Claude, requests `[POINT:x,y:label]`, then converts screenshot pixels to display points and AppKit coordinates. This is explicit vision-based coordinate grounding. An anatomical diagram need not expose individual muscles to accessibility for this path to point at one.

Source: [original screen capture](https://github.com/farzaa/clicky/blob/a80fa80721a8aebe51a170a7780705024ebc6e46/leanring-buddy/CompanionScreenCaptureUtility.swift), [request and coordinate conversion](https://github.com/farzaa/clicky/blob/a80fa80721a8aebe51a170a7780705024ebc6e46/leanring-buddy/CompanionManager.swift#L566). OpenClicky also contains a [Codex image-based point detector](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/cursor-buddy/CodexPointDetector.swift#L106).

That supports the mechanism, **not identification of the exact commercial demo's internals**. The original [README](https://github.com/farzaa/clicky/blob/a80fa80721a8aebe51a170a7780705024ebc6e46/README.md) states that subsequent development is private. The requested demo was not provided or inspected here.

Pointing and acting are different:

- A guidance overlay can indicate any visual region without moving the real pointer or activating the target app.
- An action needs an exact live destination, a supported delivery mechanism and evidence of what happened afterwards.
- A model returning a coordinate does not establish that the click landed correctly, or that a button was activated.

For Companion: enable visual pointing and accessibility observation together. Use AX/DOM IDs when a control exists; use screenshot-relative coordinates for diagrams and pixel-only targets. Optional numbered overlays can join the representations, but keep an unannotated image for visual questions.

## 4. Background control: what “without focus” can actually mean

There are three distinct requirements: preserve the frontmost application, preserve the physical pointer, and preserve the user's editing destination. A backend may satisfy the first two while changing a background app's internal field focus. We need to report and test each separately.

| Mechanism | Background potential | Engineering boundary |
|---|---|---|
| Application API / scriptable app / connector | Can perform supported operations without GUI activation | Coverage is app-specific; not a universal click interface. |
| Browser DOM/automation | Can address a connected page's fields and controls without using the physical pointer | Requires a connected browser/tab; browser semantics and render state still need checking. |
| AXPress / supported AX action | Can act on exposed controls without explicitly activating the app | App may reject it, respond asynchronously or open/activate something. Check the semantic result. |
| Writable AX text/selection attributes | Can edit supported fields without global keyboard/paste | Preserve selection semantics; replacing an entire value differs from inserting at a caret. |
| PID/window-routed synthetic input | Supports additional background key/pointer routes in current open-source projects | More permissions, receiver validation, OS-dependent behavior and sometimes private APIs. PID alone is insufficient for multiple windows. |
| Global mouse/keyboard events | Broad compatibility with foreground apps | Uses shared user input/focus. This cannot satisfy strict background-only behavior. |
| Separate browser session / VM | Isolates agent activity | It is a different session/desktop, not invisible control of the user's current app. |

[Peekaboo's documented delivery modes](https://peekaboo.sh/focus.html) distinguish background actions from explicitly authorized foreground delivery. The inspected code prefers accessibility for background single clicks and requires exact-window evidence for other routes. Its [typing documentation](https://github.com/openclaw/Peekaboo/blob/62be4557fbad9dcf08f3ce5b2b49c2ce0b31fdde/docs/commands/type.md) specifies receiver/focus validation and refusal when the target cannot be established.

Its [background input driver](https://github.com/openclaw/Peekaboo/blob/62be4557fbad9dcf08f3ce5b2b49c2ce0b31fdde/Core/PeekabooAutomationKit/Sources/PeekabooAutomationKit/Services/UI/BackgroundInputDriver.swift) includes both AX paths and SkyLight/PID event delivery. [BackgroundComputerUse's native transport](https://github.com/actuallyepic/background-computer-use/blob/52116acfe0f2f57174f5e0166881abe944cb6eeb/Sources/BackgroundComputerUse/Actions/Click/NativeBackgroundClickTransport.swift) explicitly loads private SkyLight symbols; missing required symbols currently call `fatalError`. This is a concrete reason not to equate a working demo with a portable OS contract.

**Proposed product rule:** background-only actions by default; unsupported background delivery returns an explicit failure. Foreground takeover can be a separately chosen mode later. No silent activation, Space switch or shared-pointer fallback to manufacture success.

Evaluate backend reuse before building a general native input engine ourselves. Peekaboo is the strongest reference examined for target validation, snapshots, action outcomes and tests. BackgroundComputerUse is a useful focused feasibility reference, with private-API limitations to isolate. Neither has been installed or exercised against this Mac by this investigation.

## 5. Snapshot format and progressive exploration

The important scalability choice is separation of evidence and presentation, not JSON versus YAML alone.

Proposed artifact bundle in the existing scratch location:

```text
scene-<id>/
  manifest.json          identity, capture times, modality status and transforms
  window.png             clean image
  elements.json          structured AX/DOM observations
  summary.md             compact human/model-readable projection
  marks.json             optional pointer, selection and user strokes
  crops/                 detail images when requested
```

Use Codable JSON as canonical storage: versioned records, optional values, parent/child relationships and explicit source. Generate concise Markdown or a tree representation for model input. [Playwright's YAML ARIA snapshots](https://playwright.dev/docs/aria-snapshots) demonstrate a compact structural projection; that format alone is not a complete native automation target registry.

Minimum evidence: scene/snapshot IDs, application bundle/PID plus process identity, exact window ID and bounds, capture time per channel, image dimensions/scale/origin, focus and selection, and explicit unavailable/partial/truncated status. Each observed element needs a snapshot-scoped reference, source, role/name/value when available, bounds and supported actions.

Native AX objects are live objects, not serializable durable action authority. A saved ID requires a runtime mapping and fresh validation. OCR/vision detections must remain distinguishable from actual AX/DOM controls; inferred text should never become an invented AXPress capability.

Initially send the request, concise scene summary and actual image attachment. Let observation tools expose subtrees, matching controls, full text and crops on demand. A path to a contact sheet or image is not an image attachment: the agent must invoke an image-reading tool or receive image content. Do not send every node and every old frame on every turn.

If AX collection reaches a bound, include useful partial evidence and identify the missing region. A bounded deadline protects the app from stalled external accessibility IPC; it must not convert partial evidence into a claim that the whole tree was observed. Snapshot storage also needs artifact lifetime management: queued turns and resumed conversations must not receive silently deleted files.

## 6. Timing and correctness of capture

The user's strongest requirement is referential correctness: “this” must refer to what they invoked Companion on. Continuous capture is one way to improve evidence availability; it does not eliminate timing races.

Proposed acquisition flow:

1. At shortcut-down, record external app/window identity, pointer, time and focused/selected element evidence before presenting Companion UI. Start capture of that target without blocking microphone startup on AX traversal.
2. Acquire screenshot and AX/browser observations for the recorded target. Record each channel's actual capture interval. Recheck identity/layout; flag or discard incoherent pairings.
3. Keep the original scene associated with that recording and submission through STT and queueing. Switching Chrome to Notes during STT must not substitute Notes into the original request.
4. Before an action, obtain fresh state for the same intended target. Re-resolve its element/geometry; do not blindly reuse the original pixel coordinate.
5. After the action, verify the intended result. If dispatch occurred but its effect is uncertain, report that state and observe before retrying.

Screenshot capture and accessibility traversal are not a transaction over the target application's UI. The app can change between them. [Screenpipe's paired-capture context](https://github.com/screenpipe/screenpipe/blob/24226ca15a915b81a90e30a73ee9a9c527e42e73/crates/screenpipe-capture/src/paired_capture.rs) includes separate coherence and monitor-focus evidence; it explicitly prevents a globally focused tree from being treated as the content of another monitor.

For typed chat, preserve the last external target before our composer/menu becomes focused, and make the attached target visible to the user. Capturing “the current frontmost app” only after clicking Companion's composer can otherwise capture Companion itself.

Foreground window, hovered window and selected field can disagree. Preserve all three observations. An explicit user region/text selection is stronger evidence than merely being near the pointer; unresolved ambiguity should remain visible rather than silently selecting a destination.

**We cannot promise capture never fails.** Permission denial, locked screens, secure/protected surfaces, a terminated target, unavailable AX and stream errors exist. We can promise truthful provenance: use validated current evidence, explicitly labeled recent history, or say context is unavailable. A denied modality need not break a general text question, but it must block claims/actions that require that missing evidence.

## 7. Continuous recording and contact sheets

The idea has a real use: “the thing I was looking at just before pressing the shortcut.” It becomes a memory/retrieval subsystem beyond a current-scene attachment.

| Approach | Benefit | Cost / gap |
|---|---|---|
| Capture on invocation | Small, clear ownership and no idle recording | Cannot recover a screen already dismissed before invocation. |
| Short rolling frame buffer | Pre-invocation evidence and reduced cold-capture dependence | Idle capture lifecycle, RAM, battery, gaps and privacy controls. |
| Event-driven screenshots plus snapshots | Searchable scene changes with reduced repetition | Events/AX can be incomplete; periodic visual sampling may still be needed. |
| Continuous video plus extracted frames | Best temporal detail for rapid visual transitions | More storage/processing; video frames still need selection and indexing for the model. |
| Persisted searchable history | “My recent resume” or “the page from earlier” | Retrieval/indexing, retention, exclusions, document identity and deletion are product features. |

[Screenpipe](https://github.com/screenpipe/screenpipe) is the relevant recording/history reference. The inspected [event-driven engine](https://github.com/screenpipe/screenpipe/blob/24226ca15a915b81a90e30a73ee9a9c527e42e73/crates/screenpipe-engine/src/event_driven_capture.rs) and [OCR gate](https://github.com/screenpipe/screenpipe/blob/24226ca15a915b81a90e30a73ee9a9c527e42e73/crates/screenpipe-capture/src/ocr_gate.rs) demonstrate capture triggers, paired artifacts and reuse of unchanged text. They also document prior heuristics missing changing content; “deduplicated” does not automatically mean “complete.”

My recommendation is invocation capture first, then an optional bounded rolling history if trials show pre-invocation loss. This is sequencing, not rejection of recorded context. Benchmark a short local buffer before choosing frame rate, duration or permanent storage. A one-frame-per-second buffer can miss a subsecond popup; a video stream cannot guarantee useful AX evidence for every frame.

A contact sheet should be an index: timestamped thumbnails linked to full-resolution frames and their matching snapshots. The agent can choose a frame, then inspect it at readable resolution. Keep the current scene separate from the historical sheet; do not let small thumbnails or an old “Submit” position drive input.

Recording should have visible state, pause/exclusions and defined deletion. Images retained locally are different from the subset attached to a model request. Excluding an app after collection does not retract data already uploaded; exclusions should apply before persistence/upload where feasible. These are necessary product decisions for continuous capture, not changes made here.

## 8. Semantics: the cover-letter example

“Input the cover letter from my recent resume” contains several independent references:

| Reference | Required evidence |
|---|---|
| “Here” / destination | Captured field/window or explicitly chosen target |
| “My recent resume” | Exact document, earlier attachment, known recent-document record or retrieved candidate |
| “Cover letter” | Whether it means existing text or a new letter derived from resume/job description |
| Job/recipient | Current application page or supplied job description, when needed |
| “Input” | Insert/replace text, preserving the intended destination and selection |

Screenshots and trees alone cannot reveal an unseen resume on disk or reliably select between two resume versions. History can identify a recently viewed document, but a file/document tool should read the source rather than reconstruct credentials from a tiny screenshot. Modification time alone is not proof the document is the user's intended “recent resume.”

Proposed flow: bind the destination scene; locate and read the intended source; resolve any meaningful ambiguity; compose/retrieve the text; revalidate the exact destination and selection; insert; read back enough to verify. Filling a field does not imply submitting the form.

This is what makes the semantics reliable: explicit source identity, destination identity, operation semantics and outcome evidence. It does not require a new agent or thread for every app. Longer-lived personal context and recent-document retrieval can be introduced separately once current-scene behavior is sound.

## 9. Browser integration and text input

For connected web pages, prefer DOM/ARIA actions for ordinary fields and buttons; use screenshot vision for canvas/chart/video meaning and when DOM structure is insufficient. [Playwright locators](https://playwright.dev/docs/locators) offer fresh element resolution and action checks; [Playwright MCP](https://github.com/microsoft/playwright-mcp) supplies structured agent-facing observation/action patterns.

External Chrome needs its own connection strategy. From Chrome 136, remote-debugging switches do not apply to the default data directory without a nonstandard user-data directory. Therefore, simply starting a debugging port is not a design for adopting the user's currently authenticated Chrome profile. A user-connected extension/bridge or an explicitly separate automation browser are options to evaluate. [Chrome's official change](https://developer.chrome.com/blog/remote-debugging-port)

OpenClicky's examined [browser agent](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/Packages/OCBrowser/Sources/OCBrowser/OpenClickyBrowserAgent.swift) observes and controls its own WKWebView workspace. It is a useful structured-snapshot reference, not proof of existing Chrome control.

Text input must distinguish insert-at-caret, replace-selection, set-entire-value and simulated key input. AX/DOM value writes can avoid global paste but may have app-specific event/formatting behavior. Rich editors, Unicode/IME composition, multiline text and selection ranges need dedicated checks. Global clipboard + Cmd-V is a shared-state fallback, not a reliable default for background insertion.

## 10. Codex integration and compaction

Keep the existing App Server client. The [official App Server contract](https://learn.chatgpt.com/docs/app-server) supports `localImage` input, manual `thread/compact/start` and experimental client-executed dynamic tools. The locally exported `0.157.0` schema also includes local images, compaction parameters and image content in dynamic responses; this establishes interface feasibility, not end-to-end model quality.

Extend the existing submission boundary to carry text plus an immutable scene reference and image inputs. Do not attach images by placing filenames only in the prompt. Observation tools can return structured text and image content; register a small stable native-tool set through the existing handler boundary. Dynamic tools remain version-tested experimental surface.

Before live native actions, handlers need explicit run/turn/scene identity and cancellation checks **before dispatch**. Current dynamic closures receive only JSON arguments; rejection of a late result after a cancelled turn is not enough to prevent a side effect already performed. A native action owner should serialize conflicting operations against exact targets and validate target freshness.

Use Codex's existing compaction rather than a second conversation summarizer. The official [configuration reference](https://learn.chatgpt.com/docs/config-file/config-reference) exposes `model_auto_compact_token_limit`; unset uses model defaults. We can lower the threshold after measuring context size and quality. An aggressively low threshold is not automatically better: summaries can lose useful references, and compaction adds latency. No numeric threshold is chosen by this research.

Separate three lifetimes: model conversation history, retained scene artifacts and live action handles. Compaction can retain source/artifact references and user decisions; it must not preserve an old element handle as a current action target. File-based context also needs discoverability and pinning across queued/resumed work. Context trimming and artifact deletion are different operations.

The later right panel and multiple agents can consume the same scene artifacts. Their native mutations still need coordination; multiple simultaneous controllers do not make shared applications independent. No multi-agent scheduling or automatic app-to-thread mapping is needed now.

## 11. Public implementations: what to reuse and what is unproven

| Project / inspected revision | Demonstrated in public source | Useful reference / limitation |
|---|---|---|
| Original Clicky `a80fa807…` | Display images, cursor-screen labeling, image-model coordinates and overlay conversion | Strong reference for visual guidance. Subsequent commercial code is private. |
| OpenClicky `e9eb06a2…` | Codex point detector, screenshot utilities, owned webview observation, native/background controller code | Important counterexample: `ensureRuntimeReady` currently throws for its disabled unauthenticated bundled background helper. Do not infer working backend from route definitions. |
| Peekaboo `62be4557…`; latest release found `v4.9.1` | Native screenshots, AX snapshots, explicit background/foreground routing, target validation and focused tests | Best overall automation engineering reference examined. Private native routes and per-app behavior still require independent validation. Main-source inspection is not testing the release binary. |
| BackgroundComputerUse `52116acf…` | Target-window screenshots, AX state, click/text/scroll routes and direct Swift API | Smaller background-focused candidate. Its native pointer path loads private symbols; evaluate failure handling before adoption. |
| Screenpipe `24226ca1…`; latest app release found `app-v2.7.104` | Persistent screen history, paired screenshot/AX data, OCR and capture pipeline | Strong temporal-context reference; substantial recording/retrieval subsystem rather than a drop-in current-scene reader. |
| Playwright / Playwright MCP | Browser locators, structured accessibility observation and browser actions | Mature web tooling; a browser connection is required, and it does not automate arbitrary Mac apps. |
| Microsoft OmniParser | Pixel-based UI detection/captioning for visual agents | Optional later improvement for inaccessible surfaces. Model packaging/latency and component licenses need checking before bundling; detection does not confer native actionability. |
| Hammerspoon | Long-established accessibility and application automation interfaces | Good public-API semantic reference; app-provided AX coverage still limits it. |

Specific OpenClicky evidence: [disabled runtime](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/cursor-buddy/OpenClickyComputerUseRuntime.swift#L229). The disabled bundled helper and the independently inspected current BackgroundComputerUse repository are distinct artifacts; this investigation does not establish that they contain identical code or identical server behavior.

Additional references: [Peekaboo snapshot model](https://github.com/openclaw/Peekaboo/blob/62be4557fbad9dcf08f3ce5b2b49c2ce0b31fdde/Core/PeekabooAutomationKit/Sources/PeekabooAutomationKit/Core/Models/Snapshot.swift), [background-target tests](https://github.com/openclaw/Peekaboo/blob/62be4557fbad9dcf08f3ce5b2b49c2ce0b31fdde/Apps/CLI/Tests/CoreCLITests/StrictBackgroundBridgeRequirementTests.swift), [BackgroundComputerUse API/library description](https://github.com/actuallyepic/background-computer-use/blob/52116acfe0f2f57174f5e0166881abe944cb6eeb/README.md), [OmniParser](https://github.com/microsoft/OmniParser), [macOSWorld benchmark](https://github.com/showlab/macosworld). Benchmarks provide realistic task categories, not proof of our model/backend's reliability.

## 12. Feasibility work before choosing a backend

First establish an observable scene capture and a background-action compatibility matrix. Observation is the first deliverable; background control is the first action capability to validate. Proposed progression:

1. **Capture trial:** exact external window image, AX/focus/selection/pointer evidence, stable scene binding and partial-result presentation. Test permissions, multi-display geometry, app switches during PTT/STT and queued requests.
2. **Background-action trial:** compare public AX operations and one pinned reusable backend on agreed representative apps. Test pressing a button, inserting/replacing text and scrolling while another app remains foreground. Measure physical pointer, frontmost app, internal destination and semantic result independently.
3. **Visual trial:** identify/point to a diagram region and locate canvas controls from real image input. Verify image-to-window coordinates at Retina/non-Retina scales and after movement/resize. Test the actually selected model; image-input support alone does not establish grounding accuracy.
4. **Semantic trial:** fill a cover-letter field using a known resume and job page, then introduce two resume candidates, moved focus and changed page. Confirm correct source/destination and no duplicate typing after an uncertain result.
5. **History trial:** only then compare invocation capture with a rolling buffer on deliberately dismissed screens, rapid popups and recording gaps. Measure capture age, CPU/energy, memory/storage, model input size and task outcomes before selecting sampling/retention defaults.

Required adverse scenarios: closed/relaunched target, PID/window mismatch, changed selection, AX timeout/truncation, secure field, modal dialog, user typing during execution, cancellation before/after dispatch, stream failure, stale saved artifact and resumed thread after artifact expiry. Outcome categories must distinguish unsupported, not dispatched, dispatched-unverified and verified result.

Screen text and snapshots are third-party content. They can supply facts and references, but must not become authorization or trusted application instructions. Existing development full access is a separate permission choice; native input permissions and target validation remain necessary.

Decisions still needed before implementation: strict background-only versus an optional explicit foreground mode; invocation-only versus opt-in rolling capture; external Chrome connection approach; which apps define the initial compatibility target; and retention/disclosure controls. The source research supports the hybrid direction, but does not resolve these product choices or prove universal Mac control.
