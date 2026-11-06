# Notch, conversation panel and settings

Current source contract: the 29 October request-context and compact live-activity revision, developed in the managed `notch-panel-redesign` worktree from `edf88b3`. Earlier implementation and acceptance records below are historical where superseded. Installation/merge evidence records the exact committed candidate and rollout status; unrelated main-checkout changes are preserved. Website work, character animation assets and provider provisioning remain separate.

## One conversation surface

`SidePanelController` owns **one resizable conversation panel**. There is no small/large chat mode, cursor pill, compact conversation, follow timer or duplicate composer. Settings occupies the same panel content plane; media previews remain sheets over that panel. The notch's hover expansion shows the current turn and a bounded Markdown reader. It has no composer or tool-history disclosure; its Settings action opens Settings in the sole panel.

| Surface | Content and input |
| --- | --- |
| Idle physical notch | No added marker or shoulders. The measured physical-notch region remains available for hover. Idle and diagnostic capture alone add no constant notch chrome. |
| Shared event band | One icon/signal and event title on the left, optional factual context on the right. The exact same cue occupies compact wings or the expanded top band. A cue removes the normal company mark, New and Settings controls; expiry restores the latest normal header without changing the reader. |
| Compact live activity | Fixed 24-point content shoulders show the company mark on the left and one activity glyph on the right. Actual microphone capture, stopping, pending input, native playback, a current tool and generic running work have explicit priority in that order. Listening follows actual input level; Speaking follows playback. Unresolved requests remain amber until the host clears them. Final recognition stays internal, with no Transcribing or Thinking label. |
| Brief events | Access/input arrival, failures, interruption and eligible silent-answer completion use bounded, coalesced notifications. Tool changes update live activity without creating a burst or expiry timer. Expiry never resolves an input request or removes a partial answer. Events do not automatically expand the notch or take focus. |
| Hover expansion | Right-positioned human request block within 80% of the content width, with leading-aligned paragraph lines; submitted requests fold to two lines and expand on click. Live recognized speech wraps in the same typography. Expanded body side insets are 10 points and bottom inset 6 points; the shell’s three content insets are 7.5 points, half their previous values. Response actions use the shared floating glass pill; one tokenized edge-fade component supplies top/bottom fades in the notch, panel transcript and tool details. One current muted tool identity has its icon beside the text. Original Markdown follows its original request; a later unanswered request remains separate after a failure. No Worked, generic progress paragraph, error page or interruption page. |
| Reader actions | Copy/Speak at lower left target the displayed message ID. Stop/Force Stop targets the current interaction. The company mark opens the full panel. No separate Open arrow, request/chat button or expand arrow. Scrolling grows the same reader smoothly; measured overflow supplies the bottom fade. |
| Conversation panel | Complete transcript, tools, context, attachments, recovery, history, skills, native composer and gear. |
| Settings | General, Voice, Access and Diagnostics in the same panel, with Back and the retained draft/editor/reading position. |

Command–Option remains the single push-to-talk registration. Control–Space remains the single conversation toggle registration. A notch Open action opens/focuses the panel without toggling it closed. Voice invocation does not open or focus it. The menu retains Conversation, Settings, manual recording, Stop/Force Stop, active diagnostic-capture controls and Quit.

Command–Option starts capture and silences playback immediately without cancelling the agent. Release within 250 ms to latch listening on; hold longer and release to send. A second press while latched sends immediately and cannot become another hold/tap on release. Both modifiers must return to neutral before rearming. Shift/Control joining the talk chord cancels its capture without sending; exact Control–Option stops the whole interaction. Talk presses during finalization/handoff do not replace pending input. The existing 25 ms polling can miss transitions entirely between samples. Manual recording ignores Command–Option, but Control–Option and the Stop button cancel capture, pending handoff, speech and agent work. The single recording-gesture state owns provisional, held, latched and manual capture; terminal voice phases, reset/sleep, monitor restart and the existing 120-second limit clear it. Final transcripts still steer the active agent without replaying prior speech. See [shortcut behavior](COMMAND_OPTION_SHORTCUT.md).

26 October speech-only shortcut verification: 50 focused speech/policy/steering/instruction/voice-integration tests and the automated integration checks (418 XCTest cases and 11 Python tests) passed with zero failures. Injected modifier samples exercise the production callback with simulated agent, speech and voice owners. Coverage includes active/idle taps, hold-to-steer, silence and obsolete transcripts, pending handoff, turn completion during capture, exact/missing/duplicate/late echoes, old-item fragments/revised finals, final-only messages, commentary and explicit Stop. A separate isolated pinned-runtime Responses fixture confirms that steering acknowledgement precedes the user-item echo/new model request. Existing visual fixture bytes were backed up, restored and verified. The installed signed app was not replaced or restarted; physical shortcut, audible interruption, continued real-tool work and playback acceptance remain pending.

The panel starts at **440 × 620 points**, with width **360–640** and height **360–900** subject to the current display's available space. Native limits and remembered frame are owned by the controller. Position and size persist per runtime display identifier; the previous width preference is reused. Display removal/scaling and screen changes re-clamp the frame. Only the header initiates dragging; text selection retains native behavior.

Both response readers apply the same [local math projection](MARKDOWN_MATH.md) before MarkdownUI parsing. Complete inline/display equations render with SwiftMath; long standalone equations scroll horizontally, unsupported formulas show source, and message Copy/history retain the original Markdown. This does not change speech formatting or the panel's window sizing owner.

Native content is hosted inside an AppKit content container. A directly installed `NSHostingView` was observed resetting window limits on later layout passes; disabling hosting sizing alone did not preserve them. The container keeps native size limits independent of content. Native tests assert frame/limits after layout, real Settings presentation and eight hide/show cycles. The transcript remains mounted when hidden, preserving the actual scroll view and reading position.

## Shared visual signature

[Design/tokens.json](../Design/tokens.json) is the portable source. `python3 scripts/generate-design-tokens.py` deterministically emits [native constants](../Packages/MVCIsland/Sources/MVCIslandUI/IslandDesignTokens.swift) and [CSS variables](../Design/companion.css). `--check` fails on stale output and runs in the automated/full integration scripts.

| Role | Light | Dark |
| --- | --- | --- |
| Canvas | `#F7F8FA` | `#111216` |
| Surface | `#FFFFFF` | `#191B21` |
| Text | `#1B1D23` | `#ECEEF4` |
| Secondary | `#626979` | `#A7ACBA` |
| Accent | `#5B5CEB` | `#A5A7FF` |

The signature is neutral space, system sans text and a small four-bar signal. Periwinkle emphasizes selected/interactive state. Warning colors remain separate. Conversation content is opaque; no glass or character assets are required for legibility. A native window shadow supplies depth, with restrained borders and feedback on routine controls.

The panel now follows the approved presence study: crisp white/graphite and cobalt, independent glass toolbar groups, a compact gradient composer, shared attachment capsules, and inline Settings. Typography is 14-point conversation/composer, 12-point support and 21-point Settings headings; panel radius is 22, composer 17, capsules 15 and routine controls 9. Insets adapt to the panel width. The notch retains its own existing layout and motion. See [the panel contract](PANEL_PRESENCE.md) for exact behavior and evidence.

Appearance defaults to System; Light/Dark choices persist. Generated adaptive colors select high-contrast boundaries/text using the actual macOS Increase Contrast preference. AppKit was observed normalizing named accessibility appearances to standard Aqua while that preference is off. The panel uses brief feedback (~160 ms), with Reduce Motion/Reduce Transparency fallbacks. Composer dictation finishes into the draft; the global shortcut continues to submit on completion. The notch preserves mvc-island’s original geometry, anchored wings, mint styling, shadow and motion foundation: 400 ms opening/conversion, 480 ms horizontal wing morph and the original delayed text reveal. Phase-specific symbols and the four-bar capture/playback signal adapt that foundation to Companion. Reduce Motion disables these custom animations; there is no idle animation. The original fixed, top-centered native backing window provides shadow space. An AppKit root container owns its bounds; shape CGRect measurements are converted to screen coordinates for hover and mouse pass-through without resizing the native window during animation. Listening reflects actual capture input level; speaking animation follows actual playback. Opaque content also supplies the Reduce Transparency fallback. These choices follow [Apple's motion guidance](https://developer.apple.com/design/human-interface-guidelines/motion); actual OS accessibility-mode acceptance remains separate from high-contrast fixture rendering.

## Ownership and truthful activity

- `AppCoordinator`, the existing voice controllers, `CodexAgentCoordinator`, `SpeechCoordinator`, composer and context/attachment leases retain their service/data responsibilities.
- `CompanionNotchContent` reads the canonical timeline. It projects the current action and a response with its original request/message IDs. Accepted steering exposes an exact input ID; prompt text is never used as identity. A previous response is projected only for terminal recovery, without a second retained conversation store.
- `CompanionIslandModel` is a projection/event adapter. Immutable snapshots retain internal phases, full request text, bounded incidental summaries, actual capture/playback flags and readable message provenance. Active recognition never borrows an old response or pending form. Finalization and cancellation retain their existing owners.
- `MVCIslandCore` derives persistent activity from the canonical snapshot and owns the selected transient header cue, notification ordering/expiry, bounded replay protection and hover deadlines. Persistent activity has no presentation expiry timer. One header projection supplies both native presentations. Old revisions, interactions and timer generations cannot regain presentation authority. Hidden New/Settings actions and response actions for a different message ID are rejected.
- `MVCIslandController` owns presentation tasks, pointer monitors, display observation, native surfaces and timers. The reader owns only native scrolling and folded-request presentation. Host Copy/Speak actions revalidate the current canonical message. Speak retains the existing completed-message policy; no new speech lifecycle exists here.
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

Ordinary voice completion returns quietly after playback/work ends; it does not announce Response ready. A silent composer answer can emit a bounded content excerpt when the panel is hidden. A speech failure emits Couldn’t speak and preserves text; full error/recovery details remain in the panel. Manual playback retains the selected answer's original request. Code/image-specific bursts and playback-timed cues are deferred; complete original Markdown renders in the reader.

The event icon and color follow the notification's retained severity independently of live activity. A failure event uses one red leading symbol; the trailing wing shows only context while attention is visible. Compact cue shoulders fit the wider of the title/signal and optional detail, bounded to 84–148 points per side. Persistent work, tools, attention and audio use 24-point content shoulders (plus the existing shell insets). Tool glyphs slide in from the right and out to the left within a fixed 20-point clipping box over 340 ms; cancellable 70 ms visual coalescing retains the latest rapid change. Attention bypasses coalescing and stays static amber. Working uses a restrained active-only spinner; terminal work has an active-only cursor blink and a restrained 1.5-degree rock. Search adds a slow highlight masked to the SF Symbol. Generic tools use a gear icon. Reduce Motion makes these static. Repeated instances of the same visible symbol do not restart a slide. Matching shoulder widths keep the physical camera centered. Compact hosts stay mounted through rest: one 480 ms transition animates explicit widths and insets between rest, narrow activity and wider cue. Live glyphs reveal through this width clip; only transient cue text uses the shorter delayed fade. Real container views retain each wing, so idle gaps cannot leave brand/audio compositor layers faded out. Measured-layout callbacks do not start a second animation. Shell curves, event expiry and fixed native backing geometry remain unchanged. The [earlier burst correction](evidence/notch-burst-motion-2026-10-29/README.md) records the original mounting regression; [live activity evidence](evidence/notch-live-activity-2026-10-29/README.md) supersedes its audio widths.

Events carry stable IDs and matching interaction identity. The reducer rejects old revisions, wrong-interaction notifications and stale timer tokens. Failure preempts lower-priority attention; progress coalesces and pending events are bounded to eight. A new interaction clears prior bursts. A fresh stream replays the latest snapshot after stop/start, without replaying past notifications.

## Hover, display and native lifecycle

Hover dwell is **150 ms** and exit grace **220 ms**. Hit regions use the native surface's measured visible frame; expanded content includes an eight-point approach/exit corridor. A wider burst's measured entry region remains reachable until the pointer enters the narrower card, preventing expansion/collapse loops at its outer shoulders. Streaming updates retain hover state. Expired attention cannot collapse expanded content beneath the pointer. Re-entry invalidates an old exit timer.

The built-in physical notch is preferred. If none exists, live work/audio/pending requests and event cues are stationary at the selected display's top center. The compact live capsule is 96 × 36 points; events use the wider cue presentation. Internal finalization and idle hide without another activity. Terminal bursts expire. There is no cursor-follow fallback. Display reconciliation disposes the obsolete surface before rendering the replacement.

The versioned DynamicNotchKit implementation retains the upstream half-screen backing coordinates and uses measured visible shape bounds for input (transparent backing ignores mouse events), nonactivating/non-key panels at status-bar level, synchronous state commits, explicit screen selection and immediate dismissal. `MVCIslandController` fences source/render/timer/display callbacks by lifecycle generation and cancels obsolete work. Stop removes pointer monitors and display observation, cancels tasks/timers and disposes native hosts. Both physical-notch and notchless dismissal break hosted-view retention before closing windows.

Vendored provenance:

- MVCIslandCore/UI: local `mvc-island` revision `a29b5f6cad31024345b45c270f775425677b11be`; [origin record](../Packages/MVCIsland/ORIGIN.md). The source had no separate license file. Demo panel/hotkey ownership, approval simulation, preview executables and animation assets are excluded.
- DynamicNotchKit: revision `cd0b3e52d537db115ad3a9d89601f20e0bee8d27`; [origin](../Packages/DynamicNotchKit/ORIGIN.md), [MIT license](../Packages/DynamicNotchKit/LICENSE). Documentation movie assets and preview code are excluded. Host-managed input/lifecycle adaptations live in this versioned copy.
- Both packages are repo-local through `project.yml`; MarkdownUI/Moonshine versions and existing provider lifecycles are unchanged.

## Draft, Stop and settings flows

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

Checked means deterministic/native-fixture evidence, not hardware acceptance. Initial commands/counts are in [verification.json](evidence/notch-panel/verification.json); current restoration, final-polish and signed-install results are in [restoration-acceptance.json](evidence/notch-panel/restoration-acceptance.json).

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

Visual inspection covers native content only: text baselines/wrapping, 20-point margins, code/attachment boundaries, control targets, warning wrapping, short-height scrolling and sheet layout. Fixtures contain synthetic content/images and never capture the user's desktop. [Gallery index](evidence/notch-panel/README.md).

## Signed-app acceptance — installed; hardware checks pending

The user authorized signed installation/relaunch. The candidate is installed with the existing designated requirement, its prior bundle retained as a backup, and its current unsent draft restored through the native editor. Settings and the labeled notch click preserve the conversation/draft. No TCC grants, credentials, signing configuration or system accessibility preferences were changed. CLIProxyAPI is now supervised by a per-user launchd service; live inference and termination recovery passed. See [signed acceptance](evidence/notch-panel/SIGNED_ACCEPTANCE.md). Remaining hardware checks are **unverified**, not implied by fixture passes:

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

Source comparison, recordings, signed identity, checks and remaining presentation-time input limits: [NOTCH_HOVER_FLICKER.md](evidence/notch-panel/NOTCH_HOVER_FLICKER.md).

## Event layout correction — 23 October 2026

The event-only signed candidate is installed and relaunched; its binary hash matches the candidate and its existing designated requirement is preserved. The previous app bundle is retained. The draft was empty before relaunch and remains empty afterward. The running notch exposes the updated activity label/value. Package, native fixture and independent visual review results are recorded in [event-layout-acceptance.json](evidence/notch-panel/event-layout-acceptance.json). This changes horizontal event content/layout; the broader proposed content/state design remains pending. Physical animation acceptance is not inferred from static fixtures.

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

Notch request text uses intrinsic width up to the 80-percent maximum, anchored at the right edge. Short live recognition grows leftward as words arrive; it does not start at the left edge of an empty reserved column. Once it wraps, paragraph lines share a leading edge. Submission keeps the same geometry and folds to two lines. Native raster assertions and examples are retained in [request growth evidence](evidence/notch-request-growth-2026-10-30/README.md).


## Activity and error correction — 30 October 2026

The activity section follows its owning turn, rather than promoting a failed child tool into a failed turn. Only the latest chronological activity segment follows the active turn; earlier segments are Worked. Individual tool statuses remain intact, including declined commands. The notch selects only explicitly in-progress tools, so denied/finished calls cannot appear to run.

Notices remain outside tool disclosures. Failed notices use the response error treatment and suppress identical owner-error banners; terminal turns without tool activity suppress a redundant bare Failed/Interrupted label when a terminal notice already exists. History reload uses the same rendering path.

The compact command glyph is a borderless chevron/cursor with a 240 ms blink half-period. Search reflects across both its rim and lens on a 1.05-second cycle. Non-tool work uses a subdued three-dot pulse; connection/preparation/stop use a smaller dim spinner. Generic tools use a softly pulsing layered-tile glyph. CUA tools (current cua_repl names and legacy companion_js names) use an approved tailless pointer with bounded movement, click ripple and rotation gestures. Variants return to the same origin; they never animate shoulder geometry. All periodic effects exist only for active presentation and fall back to static glyphs for Reduce Motion. No synthetic thinking event or random tool identity is introduced.
