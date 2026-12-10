# Notch, conversation panel and settings

Current source contract: the native signature notch (11 November 2026). The visual reference and state map are in [Design/SIGNATURE.md](../../Design/SIGNATURE.md); see the [native renders, motion preview and checks](../../evaluations/evidence/notch-signature-2026-11-11/README.md). The panel keeps its existing layout. October installation, geometry and interaction records below apply to those candidates; they are not signed acceptance of this revision.

## One conversation surface

### Shared transition timing

`Design/tokens.json` owns `animationDurationScale`, currently `0.4`: visual transitions use a shared duration multiplier. Generated native/CSS feedback and expansion tokens, compact shape/text/glyph transitions, reader expansion and panel hover feedback use this scale. Independent motion tokens set shoulder shape to 400 ms, shell transitions to 400 ms, and reader expansion to 350 ms (base values 1.0, 1.0, and 0.875 seconds × scale 0.4). Reduce Motion still disables transition motion.

The local DynamicNotchKit transition configuration scales its 400 ms base transitions to the shell-transition token; hover motion, native opacity fades and hide sequencing follow that shell scale. This local dependency change preserves the library's default scale of `1` for other callers and retains cancellation/generation checks; the reopen-during-close regression covers default and shortened transitions. The existing CompactWingMotion shape function owns both shoulder-width and reveal animation timing.

The initial 65 ms rendered-frame staging, 70 ms tool-glyph coalescing, hover-intent/grace timing, notification lifetimes and ongoing activity animation cadence remain independent. Capture/transcription timing and the current microphone preparation/listening projection are unchanged by this visual timing change. Signed-app perceived latency still requires interactive verification.

`SidePanelController` owns one resizable conversation panel. Settings occupies that panel; media previews remain sheets over it. The expanded notch reads the same conversation and edits the same draft. Hover alone never takes keyboard focus. Clicking in the editor, selectable reader or a request field enables the nonactivating panel's existing key-window path; leaving releases it.

| Surface | Content and input |
| --- | --- |
| Idle physical notch | No added marker or shoulders. The measured physical-notch region remains available for hover. Idle and diagnostic capture alone add no constant notch chrome. |
| Shared event band | Equal shoulders around the physical camera: eyes only on the left; short status and one icon on the right. The expanded band keeps the eyes at the same left inset when the right slot is empty. Eyes lit red signal failure, eyes lit amber signal a request or warning. The same cue appears in the expanded band and on notchless displays. Resolving a request removes its cue immediately. |
| Compact live activity | Two 24-point shoulders: eyes, then Citrus Tide audio bars, a current tool or preparation. The four bars stay short during capture and animate during actual playback. Tool artwork and motion match the signature page. Unresolved requests remain amber until resolved. |
| Answer line | The compact notch grows one 28-point band downward and shows the first line of the current answer: 13-point Geist Medium, one line, an ellipsis when it does not fit. The shoulders widen only as far as the line needs, up to the cue limit of 148 points. A display without a notch shows the same line under its floating mark. Shown only while the conversation panel is hidden; never in the expanded reader, which already holds the whole answer. |
| Brief events | Access, Question, failures, interruption, and insertion outcomes use bounded notifications. Expiry never resolves an input request, discards an answer, expands the notch or takes focus. |
| Hover expansion | The conversation's human/assistant messages and notices, with one current tool, request card or decision receipt. Speech uses its invocation ID through submission. A user bubble never folds; selectable Markdown stays with its original turn. One cancellable animation follows the moving bottom during streaming; the first upward movement detaches it. Unchanged layout passes never rewrite its clip origin. Vertical scroll gestures over nested Markdown blocks route to the reader; horizontal gestures remain with the block. A down arrow appears during manual scrolling above the bottom and fades after 850 ms of stillness, remaining available while hovered. Clicking restores following; Reduce Motion follows immediately. |
| Reader and composer | 448-point content width; one retained reader, 144–360 points (also bounded by screen height). While hovered or active the viewport can grow; spare space remains below the top-aligned thread. A slash token at the caret overlays the shared command list in exactly that clipped viewport, including skills, model/thinking choices and nested history search. Short result lists sit above the composer in standard order; keyboard scrolling stays inside the reader. `/copy` and `/speak` target the last answer. The native editor grows from 28 to 132 points plus 12 points of padding and supplies Send/Steer/Stop/Force Stop when applicable. Its background stays at 8% ink on hover. There are no header or under-answer buttons. |
| Conversation panel | Complete transcript, tools, context, attachments, recovery, history, skills, native composer and gear. |
| Settings | General, Voice, Access and Diagnostics in the same panel, with Back and the retained draft/editor/reading position. |

Command–Option remains the single push-to-talk registration. Control–Space remains the single conversation toggle registration. A notch Open action opens/focuses the panel without toggling it closed. Voice invocation does not open or focus it. The menu retains Conversation, Settings, manual recording, Stop/Force Stop, active diagnostic-capture controls and Quit.

Command–Option starts capture after 40 ms confirmation and silences playback immediately without cancelling the agent. Holding 250 ms or longer and releasing both keys submits to steer or start a turn; tapping and releasing within 250 ms while Oko is working discards the short recording and stops the whole interaction via `stopAnswer()`. Both modifiers must return to neutral before rearming. Shift, Control, or a non-modifier key joining the chord cancels capture without sending or stopping the agent. Control–Option has been removed; the Stop button and tapping Command–Option while working share the same stop path. The 15 ms polling can miss transitions entirely between samples. Manual recording ignores Command–Option. Terminal voice phases, reset/sleep and monitor restart clear the recording gesture. Final transcripts still steer the active agent without replaying prior speech. See [shortcut behavior](../voice/COMMAND_OPTION_SHORTCUT.md).

26 October speech-only shortcut verification: 50 focused speech/policy/steering/instruction/voice-integration tests and the automated integration checks (418 XCTest cases and 11 Python tests) passed with zero failures. Injected modifier samples exercise the production callback with simulated agent, speech and voice owners. Coverage includes active/idle taps, hold-to-steer, silence and obsolete transcripts, pending handoff, turn completion during capture, exact/missing/duplicate/late echoes, old-item fragments/revised finals, final-only messages, commentary and explicit Stop. A separate isolated pinned-runtime Responses fixture confirms that steering acknowledgement precedes the user-item echo/new model request. Existing visual fixture bytes were backed up, restored and verified. The installed signed app was not replaced or restarted; physical shortcut, audible interruption, continued real-tool work and playback acceptance remain pending.

The panel starts at **440 × 620 points**, with width **360–640** and height **360–900** subject to the current display's available space. Native limits and remembered frame are owned by the controller. Position and size persist per runtime display identifier; the previous width preference is reused. Display removal/scaling and screen changes re-clamp the frame. Only the header initiates dragging; text selection retains native behavior.

Both response readers apply the same [local math projection](MARKDOWN_MATH.md) before MarkdownUI parsing. Complete inline/display equations render with SwiftMath; long standalone equations scroll horizontally, unsupported formulas show source, and message Copy/history retain the original Markdown. This does not change speech formatting or the panel's window sizing owner.

Native content is hosted inside an AppKit content container. A directly installed `NSHostingView` was observed resetting window limits on later layout passes; disabling hosting sizing alone did not preserve them. The container keeps native size limits independent of content. Native tests assert frame/limits after layout, real Settings presentation and eight hide/show cycles. The transcript remains mounted when hidden, preserving the actual scroll view and reading position.

## Notch body material

The body is drawn by `NotchBody` in the kit's `NotchView`. `DynamicNotch.glassDepth` is nil by default (solid black); `NotchSurface` sets it from `IslandDesignTokens.notchGlassDepth`. With a depth, the expanded notch keeps a solid camera band and draws one behind-window `NSVisualEffectView` (HUD material, dark, always active) under a black gradient that eases to that opacity at the bottom edge. A solid cover lifts and returns in the same animation as the shape, so compact, resting and hidden states are always solid. The blur view is mounted only while expanded and for a short settle time after collapse. Reduce Transparency and Increase Contrast keep the body solid. The reader's top and bottom scroll fades are a mask on the reader, not black overlays, so they do not assume a surface colour. Compiled and unit-tested only: the material has not been observed on a physical notch.

## Listening glow

While the microphone captures in a compact notch, `IslandListeningGlowView` draws the Bloom glow behind the shell through the kit's `backdropOverlay`. It is a soft Citrus Tide pool whose source sits behind the shell's lower edge: it hangs under the notch, reaches further down as the voice rises, and breathes in silence. Beside the notch it rises from nothing at the top of the screen to full strength at the shell's bottom, so the top corners never show an edge. Cancelling before capture starts shows no light; once capture ends the glow pulls back into the notch within about 0.7 s. Reduce Motion uses a short linear fade and a fixed level. The shape and numbers come from the [listening glow study](../../Design/notch/listening-glow.html); `IslandListeningGlowTests` checks rest, timing and the corner fade on rendered pixels, not on a physical notch.

## Shared visual signature

The eyes use the same rig as the website ([states, tool gestures and one-shot acts](../../Design/SIGNATURE.md#4-motion)). A signal is a moving gradient inside the eyes, not a flat colour. The native notch uses local Geist and Geist Mono, an ink foreground (`#F4F3EE`) on black, amber (`#F2B25C`) for user input and red (`#FF6A6A`) for failure. The panel's light canvas is paper (`#FBFAF7`), its dark canvas black. Appearance and Increase Contrast preferences keep their existing owners.

[Design/tokens.json](../../Design/tokens.json) generates the native tokens and CSS. The native icon paths are generated from `Design/icons/icons.js`; automated integration checks both generators for drift. Each active tool animates its acting part. New rows rise six points. Control presses and entrances use the page's spring curve. Reduce Motion keeps the controls and eye expressions readable without these animations. The fixed native backing window and its measured hit regions retain the existing shell transition behavior. See [the signature contract](../../Design/SIGNATURE.md) for state, timing, and the limits of playback-level evidence.

## Ownership and truthful activity

- `AppCoordinator`, the existing voice controllers, `CodexAgentCoordinator`, `SpeechCoordinator`, composer and context/attachment leases retain their service/data responsibilities.
- `IslandConversationProjection` reads the canonical timeline. It projects the conversation rows, current action and a response with its original request/message IDs. Accepted steering exposes an exact input ID; prompt text is never used as identity. A previous response is projected only for terminal recovery, without a second retained conversation store.
- `IslandActivitySource` is a projection/event adapter. Immutable snapshots retain internal phases, submitted request text, bounded incidental summaries, actual capture/playback flags and readable message provenance. Both editors preview active recognition from the same voice and draft owners. A standalone shortcut previews only its own words, preserving any unsent draft; the composer microphone appends to the draft. A conversation row represents a submitted input. Finalization and cancellation retain their existing owners. See the [reuse audit](../history/ui/NOTCH_PANEL_REUSE_AUDIT.md).
- `IslandCore` derives persistent activity from the canonical snapshot and owns the selected transient header cue, notification ordering/expiry, bounded replay protection and hover deadlines. Persistent activity has no presentation expiry timer. One header projection supplies both native presentations. Old revisions, interactions and timer generations cannot regain presentation authority. Navigation and response actions are validated against current capabilities and message identity.
- `IslandController` owns presentation tasks, pointer monitors, display observation, native surfaces and timers. The controller holds the reader height; the reader owns native scrolling and measures the mounted content. The shared composer model owns draft editing, import leases and submission. The shared `SlashCommandMenu` resolves Copy/Speak against the current canonical timeline; nested choices preserve surrounding text and retain failed selections for correction. `SidePanelPresentation` owns delivery-status deadlines separately from canonical transport state, so reopening does not replay old delivery badges. Speak retains the existing completed-message policy; no new speech lifecycle exists here.
- The reader's document is paged so a long thread costs what a viewport costs. Rows are split into five-row pages counted from the start of the thread, each in its own hosting view; a page renders again only when its rows change, so a streamed word re-lays out one page, not the history. Opening creates the newest pages until about three viewports are filled; scrolling back creates earlier pages two viewports ahead, shifting the offset by their height so the rows on screen stay put. Only pages within one viewport of what is visible stay in the window; the rest keep their measured height and their rows' state (an expanded activity block stays expanded). Pages join and leave the window in the same pass that moves the viewport, so no frame commits with rows missing; creating an earlier page waits for the next pass. While a return to the newest row is still more than two viewports away, only the pages on screen join the window, since each frame of that glide lands on different rows. Restored history appears in place instead of animating in. A page above the viewport that changes height moves the offset with it. `contentHeight` in the reader's layout diagnostics is the height of the created pages, not the whole thread. Measured on a 200-turn fixture (37,800 points, Debug) on 10 December 2026: opening went from 628 ms to 22 ms of main-thread time, a stream update from 43 ms to 3 ms, a morph relayout frame from 29 ms to 2 ms, and a scroll step from 11 ms to 1 ms (median); creating a history page while scrolling still costs 10–30 ms, and a return to the newest row from the top of the thread has a few frames of 19–26 ms. The benchmark also counts frames that commit with an on-screen page outside the window; it should stay at zero. The opt-in benchmark is `IslandLongThreadBenchmarkTests` (`TEST_RUNNER_OKO_RUN_NOTCH_BENCHMARK=1`).
- Reader following resumes when the canonical snapshot adds a new user-message ID or the down arrow is clicked. Stream and status updates preserve manual reading. AppKit clip-origin adjustments during viewport resizing do not detach following; the scroll target uses the destination viewport height during expansion. Zero-delta wheel events and momentum left over from the previous gesture do not cancel an explicit return to the bottom. A new upward gesture still interrupts it.
- The existing execution/narration observer and timeline observer remain in place. The adapter uses existing callbacks rather than replacing either observer.

Voice capture uses its invocation UUID. Agent activity uses the immutable **currently running** submission identity (voice retains its invocation UUID through handoff). Steering another input does not replace the immutable execution identity. Each accepted input keeps its own local row, media and origin; server clientId echoes reconcile to that row. Agent display identity is assigned at actual `start`, retained through terminal display and cleared with ordinary conversation replacement.

| Phase | Authoritative source |
| --- | --- |
| Preparing | Voice startup or pending bound-context/submission preparation. |
| Listening | Voice capture phase; microphone flag and level remain actual capture outputs. |
| Internal finalization | Final recognition after microphone release; never a visible Transcribing presentation. Full provisional text remains readable until authoritative submission. |
| Connecting / Working | Current agent display; only one real current tool/action is rendered when available. No invented progress content. |
| Preparing speech | Speech is busy and playback has not started; active reasoning still takes precedence. |
| Speaking | `SpeechCoordinator.isPlaying`, not a text delta or synthesis request. |
| Stopping | Agent stopping state; Force Stop remains available. |
| Waiting | Legacy held-state compatibility; new follow-ups steer the active turn. |
| Completed / Interrupted / Failed | Actual terminal service state; failures retain appropriate category guidance. |

An answer shows its first line under the compact notch (decided 16 November 2026; this replaces the earlier rule that voice completion returned with no text, and the “Answer ready” cue for a silent composer answer). The agent is asked to make that line the answer itself; `IslandAnswerLine` reads it from the answer text after blocks are removed, strips Markdown marks and never reads a progress message. The host publishes the line only when it can no longer change: a line break has followed it, or the agent has finished. `IslandCore` owns its lifetime: it stays through the response and its speech, then for 4 seconds, and is shown once. Only a turn seen at work shows a line, so history at launch and replaying an old answer aloud show none. A new recording or question, a request, Stop, an interruption or a failure takes the shell back at once, and an answer already read in the open panel is not shown when the panel closes. Hover opens the reader as before. A speech failure emits Couldn’t speak and preserves text; full error/recovery details remain in the panel. Manual playback retains the selected answer's original request. Code/image-specific bursts and playback-timed cues are deferred; complete original Markdown renders in the reader.

The notification determines the eyes' signal light independently of underlying work, and names what just happened: “Inserted” makes the eyes look down, “Interrupted” plays the interrupted act, and a completed turn plays done once. An “Inserted” cue waits for the compact wing to reveal and its glance can finish through ordinary work, completion and playback transitions. Standing turn outcomes do not replay when the eyes first appear. A request left unanswered for 45 seconds makes the eyes doze, still amber. Both shoulders use the same 84–148 point width, sized for the short label and 20-point icon slot. Longer context stays in tooltips, accessibility values, and the conversation. Confirmed insertion says “Inserted”; it shows a down arrow while AppKit looks up the captured target’s icon. Unconfirmed insertion says “Check insertion” in amber without creating a pending request. The draft and Copy remain in both conversation surfaces. While working, the eyes hold each selected tool gesture for at least 600 ms across rapid changes and gaps. The live glyph still follows tool activity: identities coalesce for 70 ms; the incoming signature glyph moves 14 points over 220 ms and the outgoing glyph over 150 ms, inside a fixed 20-point box. Capture and request changes bypass tool coalescing. The compact shape and measured input region remain anchored around the physical camera. [Earlier burst correction](../../evaluations/evidence/notch-burst-motion-2026-10-29/README.md) and [October live activity evidence](../../evaluations/evidence/notch-live-activity-2026-10-29/README.md) record the underlying window behavior.

Events carry stable IDs and matching interaction identity. The reducer rejects old revisions, wrong-interaction notifications and stale timer tokens. Failure preempts lower-priority attention; progress coalesces and pending events are bounded to eight. A new interaction clears prior bursts. A fresh stream replays the latest snapshot after stop/start, without replaying past notifications.

## Hover, display and native lifecycle

Hover dwell is **150 ms** and exit grace **220 ms**. Hit regions use the native surface's measured visible frame; expanded content includes an eight-point approach/exit corridor. A wider burst's measured entry region remains reachable until the pointer enters the narrower card, preventing expansion/collapse loops at its outer shoulders. Streaming updates retain hover state. Expired attention cannot collapse expanded content beneath the pointer. Re-entry invalidates an old exit timer. Closing with Esc, ⌃Space or a click keeps the pointer's hover: a pointer resting on the notch has not arrived again, so the notch opens by hover only after the pointer leaves and returns. A surface that closes to hidden releases it.

The built-in physical notch is preferred. If none exists, live work/audio/pending requests and event cues are stationary at the selected display's top center. The compact live capsule is 96 × 36 points; events use the wider cue presentation. Internal finalization and idle hide without another activity. Terminal bursts expire. There is no cursor-follow fallback. Display reconciliation disposes the obsolete surface before rendering the replacement.

The versioned DynamicNotchKit implementation retains a fixed, top-centered backing window (half-screen width; 72% screen height for this host, with the library default remaining 50%) and uses measured visible shape bounds for input (transparent backing ignores mouse events), nonactivating/non-key panels at status-bar level, synchronous state commits, explicit screen selection and immediate dismissal. `IslandController` fences source/render/timer/display callbacks by lifecycle generation and cancels obsolete work. Stop removes pointer monitors and display observation, cancels tasks/timers and disposes native hosts. Both physical-notch and notchless dismissal break hosted-view retention before closing windows.

Vendored provenance:

- IslandCore/UI: local `mvc-island` revision `a29b5f6cad31024345b45c270f775425677b11be`; [origin record](../../Packages/Island/ORIGIN.md). The source had no separate license file. Demo panel/hotkey ownership, approval simulation, preview executables and animation assets are excluded.
- DynamicNotchKit: revision `cd0b3e52d537db115ad3a9d89601f20e0bee8d27`; [origin](../../Packages/DynamicNotchKit/ORIGIN.md), [MIT license](../../Packages/DynamicNotchKit/LICENSE). Documentation movie assets and preview code are excluded. Host-managed input/lifecycle adaptations live in this versioned copy.
- Both packages are repo-local through `project.yml`; MarkdownUI/Moonshine versions and existing provider lifecycles are unchanged.

## Draft, Stop and settings flows

The notch and panel share `ConversationDraftAttachments` and `ConversationAttachmentPill`. Explicit files/images and the Add screenshot action show a 16-point signature icon and filename with a separate, always-visible 24-point remove target. Preview hover/focus animates acting parts without replacing the identity glyph. Screenshot artwork and motion are generated from `Design/icons/`; Reduce Motion keeps the drawing still. A notch preview click uses `SidePanelController.showPreview` and the existing panel sheet. Hover never opens a preview. Closing/hiding the panel or changing conversation clears it without consuming the draft.

Automatic invocation-context bundles remain in the attachment leases and model input, but do not create pills, thumbnails, source labels or notch attachment summaries. Explicit screenshots retain their screenshot pill and preview. The visible row is a read-only projection; removal uses the original composer methods, so it cannot retarget capture or delete unrelated inputs. Missing screenshot/permission failures remain visible and removable.

At shortcut press, the external source is frozen before asynchronous capture. If the panel's composer is visible and Settings is closed, that draft is bound then. With Settings open, voice submits separately and the hidden draft stays intact. Later showing/hiding/settings changes cannot retarget a recording. Empty/cancelled/failed transcription preserves the base draft; accepted-input leases transfer only once. Imports and capture still use their original draft/recording generations.

Closing/hiding the panel or hovering away changes presentation only. Explicit Stop cancels voice capture/finalization through its existing owner, cancels pending voice submission, releases recording-bound context, preserves the base draft, cancels playback and requests agent interruption. While agent stopping is pending, the same action uses the existing Force Stop path. Voice-origin inputs retain automatic narration and typed inputs remain silent. A voice direction restarts narration only after its exact server user-item echo, not merely RPC acknowledgement. The coordinator excludes every preceding item ID from streaming and final narration; complete-only messages and missing suffixes retain item order. Commentary stays separate. Missing echoes leave speech muted; late old-item output cannot restart it. Full text/history remain intact.

Settings bind directly to existing preferences/actions:

| Section | Content |
| --- | --- |
| General | Explicit preferred name, System/Light/Dark, reasoning model/catalog, existing Codex sign-in, shortcut health/manual fallback. |
| Voice | Transcription provider, speech provider and existing voice selection. Changes are blocked during active work/playback/held input. Local/cloud behavior is stated explicitly. |
| Access | Voice-context capture, existing macOS permission entry points, helper state, selected apps and reconnect. Broad file/shell development access remains explicitly described. |
| Diagnostics | Existing capture, trace/log reveal, exports, content deletion and runtime reset. Active capture stays visible in the notch, panel and menu. |

This redesign adds neither approvals/enforced project access nor automatic model installation. The selected-app list does not sandbox arbitrary file/shell operations.

## Recorded flow checks

Checked means deterministic/native-fixture evidence, not hardware acceptance. Initial commands/counts are in [verification.json](../../evaluations/evidence/notch-panel/verification.json); current restoration, final-polish and signed-install results are in [restoration-acceptance.json](../../evaluations/evidence/notch-panel/restoration-acceptance.json).

- [x] Voice/text handoff, rapid repress, cancellation and late capture/transcription/agent callbacks: existing real controller/agent integration suites, with transport/capture doubles.
- [x] Bound draft/context/attachments, delayed preparation, silence/failure recovery and immutable queue origins: composer, panel-submission, scene/context and voice-to-agent suites.
- [x] Actual playback distinct from synthesis/text generation; typed/manual versus voice/automatic policy; late speech/cancel behavior: activity projection and existing speech/policy suites.
- [x] Active submission identity remains stable when another request queues; voice identity survives agent handoff: agent coordinator and companion projection tests.
- [x] Stop during preparing/listening/finalizing reaches the real injected voice owner; existing Stop/Force Stop and queue cleanup checks remain.
- [x] No completion burst for history/manual speech; repeated updates do not restart attention; fresh subscriptions replay snapshots without stale notifications.
- [x] Burst priority/expiry, dwell/exit/re-entry, streaming during hover, stale revisions/timers and bounded event queue: package reducer/geometry tests.
- [x] One retained native window, root, editor and transcript scroll view; preserved draft and reading offset across real Settings and eight hide/reopen cycles.
- [x] Remembered/clamped frame, native min/max limits after layout/settings and detached-display geometry; error content cannot resize the window.
- [x] Enter/Shift–Enter/marked-text decisions, actual native slash navigation/selection/copy and large catalog fixtures. Signed IME behavior remains a separate item.
- [x] Native fixture gallery: empty, conversation/code/tools, context, long answer and queue/error at 360/440/640 in both appearances; minimum-height voice/slash; all Settings sections; both named accessibility appearances (normalization noted below); every notch activity phase and horizontal burst.
- [x] Measured dependency bounds, nonactivating panel safeguards, cancelled transition dismissal, controller source restart/timer cleanup and notchless host release.
- [x] Focused checks, both package suites, automated integration, full suite, token consistency and unsigned Debug/Release builds.

The files named `high-contrast.png` and `light-high-contrast.png` request named accessibility appearances. On this Mac, AppKit normalizes those names to standard Aqua/Dark Aqua while Increase Contrast is off; these are **not** evidence that the OS contrast mode ran. Actual system preference testing remains unchecked below.

Visual inspection covers native content only: text baselines/wrapping, 20-point margins, code/attachment boundaries, control targets, warning wrapping, short-height scrolling and sheet layout. Fixtures contain synthetic content/images and never capture the user's desktop. [Gallery index](../../evaluations/evidence/notch-panel/README.md).

## Historical signed-app acceptance — October candidate

The user authorized signed installation/relaunch. The candidate is installed with the existing designated requirement, its prior bundle retained as a backup, and its current unsent draft restored through the native editor. Settings and the labeled notch click preserve the conversation/draft. No TCC grants, credentials, signing configuration or system accessibility preferences were changed. CLIProxyAPI is now supervised by a per-user launchd service; live inference and termination recovery passed. See [signed acceptance](../../evaluations/evidence/notch-panel/SIGNED_ACCEPTANCE.md). Remaining hardware checks are **unverified**, not implied by fixture passes:

- [x] Consistently signed candidate installed/relaunched after specific approval; existing conversation/preferences retained and current unsent draft restored and verified.
- [x] Actual installed Settings open/close and labeled notch click reopen the same conversation with its draft.
- [x] Recorded initial physical hover expansion/collapse: previous detached thin-bar/leftward pre-shift reproduced before and absent in inspected signed after sequence. This does not complete every approach/input/display check below.
- [ ] Physical notch approach from all directions, rapid hover re-entry, click during animation, menu collisions and pointer/button behavior.
- [ ] Global Command–Option / Control–Space once each, external focus preservation, native IME/keyboard navigation and text selection/dragging.
- [ ] Spaces, full-screen, lock/sleep/wake and display removal/scaling on real hardware.
- [ ] Notchless Mac and additional display hardware; unavailable hardware must remain recorded as a coverage gap.
- [ ] Actual Reduce Motion, Reduce Transparency, Increase Contrast and VoiceOver operation. Named high-contrast fixture appearances do not prove OS preference handling.
- [ ] Live microphone/transcription/playback interruption, speech quality, real service failures, queue Stop/Force Stop and fresh-request recovery in the signed app.
- [ ] Installed helper Reconnect/Force Stop and existing-Chrome profile acceptance remain separate existing acceptance work.

A fixture pass is not an installed-app focus/permission/device result. No performance or release-readiness claim follows from this redesign.


### Hover flicker correction — 23 October 2026

A physical recording showed the reported thin-bar flicker and leftward motion before expansion. The shapes/curves matched the pinned mvc-island source; the adapted native window code did not. SwiftUI shape-size callbacks were resizing/recentering NSPanel while the shape itself animated. A controlled native regression failed before the correction (48 of96 samples changed window frame, including origin482 to392 points at expansion). The fix restores the original fixed top-centered host, with an AppKit root container preventing later NSHostingView intrinsic constraints from resizing it. Measured visible CGRect, including asymmetric offsets, controls hover and transparent mouse pass-through separately. After the fix, all96 samples retained the same native frame and center; safe-area top remained zero. Generation/cancellation and host service/state ownership are preserved.

Source comparison, recordings, signed identity, checks and remaining presentation-time input limits: [NOTCH_HOVER_FLICKER.md](../../evaluations/evidence/notch-panel/NOTCH_HOVER_FLICKER.md).

## Event layout correction — 23 October 2026

The event-only signed candidate is installed and relaunched; its binary hash matches the candidate and its existing designated requirement is preserved. The previous app bundle is retained. The draft was empty before relaunch and remains empty afterward. The running notch exposes the updated activity label/value. Package, native fixture and independent visual review results are recorded in [event-layout-acceptance.json](../../evaluations/evidence/notch-panel/event-layout-acceptance.json). This changes horizontal event content/layout; the broader proposed content/state design remains pending. Physical animation acceptance is not inferred from static fixtures.

## Historical content and steering revision — 23 October 2026

The reader uses the existing MarkdownUI parser and bounded image loaders, including headings, lists, code, tables, quotations, links and images. It begins at an 82-point response viewport. First downward scroll over the response grows it; an icon provides a keyboard/accessibility alternative. The same scroll view remains mounted. Height is capped within the existing half-screen native backing envelope; streaming never resizes the native window. Image/reference paths use the selected workspace. Full tool history and media sheets remain in the conversation panel. Remote Markdown images use the existing loader behavior; no extra model preprocessing or cue inference is added.

Live command rows use real selected-turn tool arguments, bounded to two rows. Best-effort credential redaction and environment-value suppression apply before incidental-hover display; unrestricted stdout is excluded. Once tools finish, plain Worked text replaces the rows, using authoritative turn duration when known. It is not expandable.

New and Settings occupy the camera-safe top band, with measured camera width and ViewThatFits fallback when clearance is insufficient. New uses the existing host navigation guard and preserves old drafts/history. Settings opens the existing sheet. Each control has its own action and no enclosing Open tap gesture. Preferred name is explicit user preference; email/account names are never inferred. Routine shortcut/composer tutorial labels are removed while shortcut health remains in Settings.

Active input uses the pinned CLI0.157.0 turn/steer protocol with expectedTurnId and clientUserMessageId. Pending input waits only for its original turn acknowledgement; no second turn/start or automatic replay occurs. Exact server echo or RPC acknowledgement confirms that input. Rejection/uncertainty leaves a recoverable history row and its input, without overwriting a fresh draft or stopping the original turn. Stop cancels undispatched preparation and fences in-flight replies. Original execution generation, process and computer-control policy remain authoritative. Potentially consumed media stays pinned through terminal processing/owned process teardown. Matching late acknowledgements update only the corresponding old input, never a new run.

The previous queue-specific tests were replaced by steering tests for order, pending-start acknowledgement, expected-turn rejection, Stop, echo-before-timeout, late acknowledgement, fresh-run races, input metadata, media ownership, one turn clock and voice origin. Legacy queue APIs remain only for compatibility; the app no longer enqueues new follow-ups or displays a queue control.

Current verification is recorded in full-design-acceptance.json. Historical acceptance records above identify earlier candidates and do not imply physical acceptance of this revision.

## Interactive request ownership — 28 October 2026, retained

The newest permission or question announces itself through the existing two-second horizontal event burst. Arrival never expands the form automatically. The existing hover dwell opens the shared request card; hover exit collapses it using the normal grace interval and releases any request-editor keyboard focus. Burst expiry does not resolve the request or discard its draft. All native questions wait for explicit submission or skip and use the same event/hover presentation as permissions. Older requests retain their drafts and reappear as newer requests finish; the card shows the pending count.

The app injects one shared `InteractionRequestCard` through the island's host-content slot. It offers permission decisions or question options and supported free-text/secure input. The side panel uses the same component and draft owner. An explicit editor click can opt the nonactivating notch or floating panel into keyboard focus; request arrival and normal island presentation never request key status. Resolution or replacement releases that capability. Actual installed-app keyboard/IME, focus return and appearance acceptance remain pending.

The shared `FloatingActionPill` supplies panel toolbar groups and notch response actions, with opaque accessibility fallbacks. Human bubbles remain on the right; their text and wrapped attachment rows use their original leading alignment. Composer focus preserves its neutral border; actual capture retains its existing state treatment.

Tool details have no redundant Details heading. Arguments and results remain one selectable scroll viewport with a floating glass Copy control, tokenized top/bottom fades and protected end padding. Short output fits its content. Panel header and Jump to latest pills float above the transcript edge fades. The fade layers ignore input and accessibility and never own scroll or request state.

The panel fade immediately above the composer uses a dedicated 12-point token, 16 points of protected transcript end padding and a 4-point composer top gap. The larger action fade remains for the floating Jump to latest control. This places ordinary fading closer to the composer without changing tool/notch edge profiles.

Submitted notch request text uses intrinsic width up to the 80-percent maximum, anchored at the right edge. When it wraps, paragraph lines share a leading edge; long requests fold to two lines. The [October request growth evidence](../../evaluations/evidence/notch-request-growth-2026-10-30/README.md) predates the move of live recognition into the composer.


## Activity and error correction — 30 October 2026

The activity section follows its owning turn, rather than promoting a failed child tool into a failed turn. Only the latest chronological activity segment follows the active turn; earlier segments are Worked. Individual tool statuses remain intact, including declined commands. The notch selects only explicitly in-progress tools, so denied/finished calls cannot appear to run.

Notices remain outside tool disclosures. Failed notices use the shared error icon and suppress identical owner-error banners; terminal turns without tool activity suppress a redundant bare Failed/Interrupted label when a terminal notice already exists. History reload uses the same rendering path. Oko's local validation reports its own cause. Only a failed response or turn from Codex gets the “Codex failed” prefix.

Active tools use the shared signature icons: terminal caret blink, lens sweep followed by handle movement, pointer click followed by brief stem movement, folded-page reading lines, and a rocking wrench for generic tools. Hover poses and live sequences have separate meanings. The revised paths, pivots and motion sequences are generated from the website sources. Non-tool work retains its subdued preparation/activity treatment. Variants return to the same origin without changing shoulder geometry; Reduce Motion uses static glyphs. See [the icon contract](../../Design/SIGNATURE.md#7-icons).

### Shortcut capture readiness

An accepted voice invocation publishes the compact microphone-preparing activity
through the standard island event/render path. Capture entry
uses the shared 400 ms Bouncy shoulder opening, with initial host staging and native fade.
Shoulder collapse and width changes while open retain the smooth spring.
The right-hand loading ring becomes Listening when the first nonempty converted
microphone buffer has been retained, including silence. Model/transport readiness
never gates that cue; ongoing audio delivery keeps its existing cadence.

Listening and Speaking use the same [Citrus Tide glyph](../../Design/icons/listen/README.md).
Listening holds the quiet pose until microphone metering is added. Speaking
keeps the playback animation, with a still pose under Reduce Motion.
Settings → General → Gradient audio bars is on by default. Turning it off
uses solid ink for the same bars in the notch and composer.

Microphone preparation has its own projected phase; post-recording submission
preparation does not show this loader. Capture activity keeps the same shoulder
width and bypasses tool-glyph coalescing; readiness changes never restart expansion. Existing hover/reader motion remains
unchanged. An already-open reader retains its presentation and exposes the capture
indicator in its header. Readiness callbacks use the recording/worker generation
fences; stopped or superseded recordings cannot restore Listening.

`microphoneCaptureReady` is a new capture-readiness timing marker. Existing first
health-batch markers retain their earlier meaning. Source/model state updates are not measurements of physical display-frame timing or hardware startup.

First-run setup shares both surfaces; see [Native Oko setup](NOTCH_ONBOARDING.md) for the steps, permission checks, and resume behavior.

The panel uses the signature study’s floating toolbar, Geist transcript, composer, command menu, and inline request form. The request form shares its state with the notch.

Both windows use the shared `WindowGlass` material, with the same tint gradient and a solid fallback for reduced transparency or increased contrast. Scroll edges fade the content itself so they do not paint a solid strip over the glass.
