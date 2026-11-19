# Historical voice-first notch proposal — 23 October 2026

Since 16 November 2026 the compact notch also shows the first line of the current answer. That reverses this proposal's position that ordinary spoken success adds nothing visual beyond the live signal; see “Answer line” in [NOTCH_PANEL.md](../../ui/NOTCH_PANEL.md).

The 29 October request-context implementation supersedes this proposal's visible states, content hierarchy, actions and reader layout. Current behavior and ownership are described in [NOTCH_PANEL.md](../../ui/NOTCH_PANEL.md). The accepted design has no persistent live-activity chrome, no visible finalization state, an 80%-width right-aligned request, one shared compact/expanded cue band and a message-bound reader. Earlier reasoning below remains historical context.

Status: implemented content/reading/steering revision, 23 October 2026. The latest user instruction supersedes output-specific visual cues: render complete Markdown now; defer code/media event bursts and playback-timed spoken pointers. This document retains design reasoning; `NOTCH_PANEL.md` and full-design acceptance evidence define current behavior and coverage.

## Problem and ground truths

The primary interaction is spoken: press the voice shortcut, say a request, release it, hear an answer, continue working. The notch earns space by confirming capture, explaining otherwise unexplained silence, enabling interruption, and exposing useful material that audio cannot convey. Routine actions are icon-only with tooltips and accessibility names; status and answer content remain text.

Voice-origin requests automatically stream speech. Typed requests remain silent unless Speak is chosen. This is verified in `ConversationSpeechPolicy`; this design preserves it. Speech may begin before generation ends. Generation completion, synthesis completion and actual playback completion are different events. `SpeechCoordinator.complete` can also terminate with no speakable phrases, such as an entirely code answer. A generic “completed” notification cannot model these differences.

The irreducible user questions are:

1. Is the microphone actually capturing me?
2. Was the request accepted, and is work still happening while I hear nothing?
3. Is the app speaking, and can I stop it?
4. Did something prevent the intended interaction, and what can I do?
5. Is there something useful to inspect visually?

Backend phases remain explicit for correctness. They do not each require a different icon, headline or burst.

## Assumptions discarded

| Previous assumption | Revised decision |
|---|---|
| Every completed request deserves a result announcement | Ordinary successful spoken delivery has no completion burst or success badge. Hearing the answer already provides that feedback. |
| Both shoulders need a symbol | Left owns the current interaction. Right is blank unless it carries independent capture information. Corrections steer the active turn; no queued-request badge is proposed. Never duplicate failure icons. |
| Every service phase should have a visible identity | Collapse preparation, transcription, connection and audio preparation into a restrained processing signal while silent; show exact useful explanation on deliberate hover. |
| The expanded card needs a repeated status heading | Show current request/activity while waiting, actual answer while speaking, specific cause on failure. Avoid Ready/Done/Speaking banners above content that already explains the moment. |
| Success is a green check and failure an amber variation | Normal completion returns quietly. Real failure uses one red symbol; ordinary warnings such as a speech-length limit remain subdued notes. |
| A result string is enough to design code/media/audio behavior | Project output intent, actual speech delivery outcome and real content kinds before choosing event/rendering behavior. |

## One visual grammar

Preserve the black mvc-island shell, pinned camera exclusion, fixed native backing coordinates, anchored horizontal reveal and proven expansion. No new shadow/animation redesign.

- Left shoulder: one semantic signal. Actual capture uses input-level bars. Actual playback uses a playback signal. Silent in-flight work uses a restrained processing indicator. A current blocking error uses one red symbol. No idle animation.
- Right shoulder: explicit diagnostic-capture indicator when active; otherwise blank. No decorative dotted symbol, queue badge or second status/error icon.
- Color: red (`#FF6069` in the study) marks actual failure. Do not turn the entire surface red. Recoverable text/audio output and warnings retain readable neutral content. Meaning also has an accessible name and specific words on expansion; color alone is insufficient.
- Width: compare current26pt wing content with22pt. Preserve16pt symbols and existing camera clearance. Keep stable geometry across activity changes. A blank right slot need not contain a fake symbol; investigate removing unnecessary black width only with native geometry/motion fixtures.
- No routine shortcut hints, repeated state labels, instructional composer footer, generic success badges or artificial progress percentages.

## User moments mapped to surfaces

| User moment | Collapsed | Event | Deliberate expansion |
|---|---|---|---|
| Nothing active | Quiet static presence; no busy/success indicator | None | Current conversation or last answer. New conversation greets: Hi {preferred_name}, how can I help you? Omit the name when unavailable. |
| I am speaking | Actual microphone-level signal | None | Listening; bound source app if useful; actual recognized request only when supplied by transcription. Stop. Never previous answer. |
| I released the shortcut | Processing signal once capture ended | None | Current recognized request or truthful current activity. Stop. Preparation/transcription/connection remain distinct internally. |
| Work continues without audio | Processing signal | No per-tool/delta notices | Current real tool/activity and command, safely rendered. Then answer content as it arrives. Stop icon. Finished tools become Worked · elapsed, a non-expandable summary; full tool history stays in Conversation. |
| I am hearing the answer | Actual playback signal, even when generation continues | No ordinary completion notice | Readable current answer excerpt and Stop. No second Speaking/Response-ready headline. No word-highlighting claim without alignment data. |
| Audio ends but work continues | Processing signal | None | Current work/answer remains; do not say done. |
| Generation and audio both end normally | Quiet presence | None | Retain actual answer for inspection; no success heading/checkmark. |
| Input/transcription/reasoning fails | One red signal for relevant current failure | Short specific cause, once; e.g. Couldn’t connect · Local proxy offline | Specific cause, preserved draft/partial material, correct recovery destination. No invented Retry/resubmit action. |
| Intended speech delivery fails | One red audio-failure signal, subject to active microphone safety priority | Couldn’t speak · Read answer when usable text exists; otherwise Open conversation | Usable text stays primary, audio failure secondary. Partial text is labeled partial when relevant. Reasoning is not declared failed. |
| Speech is shortened by a budget | Preserve actual activity | No terminal-failure event | Subdued note that full text is available. Current `speechWarning` includes this case; do not color every warning red. |
| Code/image/file requires visual inspection | Quiet/active signal as appropriate | Output-specific cue only when there is unseen useful material: Code to review · Layout.swift, or actual image count | Bounded type-aware preview. Open the associated item in the existing panel. No generic readiness announcement. |
| Typed request completes silently | Quiet presence | Optional actual result title/excerpt when panel hidden; suppressed if already viewed | Answer text and Open. No automatic speech change. |
| I correct an active request | Preserve current activity signal | No queued event | Steering pending until acknowledged; then updated direction in the same turn. No delayed-request promise or queue badge. |
| I press Stop | Stopping until real owners settle, then quiet unless work remains | No announcement of my own Stop action | Force Stop while stopping; retained partial output afterward. |
| Diagnostic capture active | Explicit capture indicator, independent of transient speech/agent state | No generic routine event | Existing capture-stop access; truthful text/audio capture description in Settings. |

A burst temporarily replaces collapsed presentation; it is not a second simultaneous notch. In each visible error surface, show the failure symbol once. Expanded error text states the cause without adding a duplicate icon beside the same cause. During recording, actual microphone capture visibility cannot be hidden by an unrelated older failure.

## When a horizontal burst is justified

An event must communicate new information the user would otherwise miss. Backend completion alone is insufficient. Ordinary spoken success, playback start/end, every tool step and the user's own Stop are silent visually beyond the live signal.

Eligible cases: actionable failure; relevant unviewed visual-only output; silent typed result while Conversation is hidden; a failed steering attempt requiring attention; exceptional capture/privacy state if not already explicit. A proposed event is rejected when it merely repeats audible or currently visible feedback.

Keep the existing outward reveal and approximately2s lifetime. Left text is left/outer-edge justified and right context right/outer-edge justified; reduce extra outer padding to roughly6pt in fixtures, preserving the physical camera exclusion. Do not center short event strings within large reserved wings. Critical unresolved failures remain represented after the burst expires. Hover presents cause/action, not a replay of event chrome. During expansion, fold the event into current content rather than run an additional horizontal animation. No focus stealing, marquee, raw provider errors/paths, extra cloud-generated summaries, or automatic downward expansion. Deduplicate per interaction across expiry; reject stale callbacks after new input/history selection.

A mixed answer may include spoken prose plus a real visual deliverable. Do not announce every code fence during speech. A targeted cue is justified only for actual useful material needing inspection; aggregate by known output identity/count. The first iteration should be conservative when this distinction is unavailable, rather than fabricate “visual output”.

## Expanded content has one purpose at each moment

Waiting: actual request and current tool/command. Speaking: answer content and any concurrent real work only when needed. Afterward: retained answer. Failure: cause and recovery, with surviving content preserved. Empty/new conversation: Hi {preferred_name}, how can I help you?, with the open-panel icon. No previous-thread output or shortcut tutorial. Use an explicit preferred display name, never infer one from email/local account or expose identifiers. Fallback: Hi, how can I help you?

- Prose/Markdown: compact excerpt initially, with access to the complete answer through reading expansion; inline emphasis/code when safe. Parse existing Markdown; do not display raw fences, image syntax or table separators. No repeated success/status heading.
- Code: language and a few useful monospace lines; long lines fall back to a code/file summary. Full selection/copy and tool logs remain available in Conversation; the expanded reading area may show complete code blocks when its renderer safely supports them. Content-bearing preview does not imply speech occurred.
- Images: one real local thumbnail with stable dimensions and known +n count; Open reaches existing panel preview. No automatic remote fetch or invented image attached to a text answer.
- Files/tables: known filename/type/count and meaningful excerpt if present. No microscopic tables or arbitrary file inspection. Reading expansion can scroll the response; structured table/file inspection still opens Conversation.
- Input context/screenshots: bound app/type/count, not captured field text or automatic screenshot exposure on incidental hover.
- Streaming: bounded partial text with stable preview budget; safe fallback for incomplete Markdown. No token-driven height changes or fake karaoke. Source labels must not imply speech/text alignment. User reading position wins over streaming auto-scroll; background deltas cannot shrink/collapse the reader.
- Failure: neutral preserved content plus specific error words; one red signal in the upper band. No raw provider stack, misleading permissions advice or automatically replayed request.

New Conversation and Settings use32pt targets in the upper right only if actual camera clearance permits. New uses existing navigation guard; it preserves old drafts/attachments and clears old result identity. Recording/preparation/active agent prevent switching; while the current implementation still contains a held queue, its existing navigation guard also applies until the steering migration explicitly retires it. Speech-only playback may stop through its owner before switching, as currently implemented. Settings opens the sole panel's sheet and preserves draft/reading state; voice invoked there stays bound under existing policy. Child actions must not trigger a parent Open gesture. Closing presentation never cancels work/audio.

## Required implementation boundary

The current phase-only snapshot and raw `responsePreview` cannot support this contract truthfully. Extend the existing immutable projection; do not create a parallel session owner:

- Accepted input origin and interaction/conversation identity (already authoritative in submission identity).
- Output intent for that accepted interaction: automatic speech for voice, silent text for typed, manual playback with separate message identity.
- Actual delivery information from existing speech owner: preparing, real playback, drained/finished, intentionally no speakable content, cancellation, real failure, nonfatal limitation. Record why a turn ended at its owner; do not infer this from text phase or wall-clock delay.
- Real preview content kind/references from existing timeline/artifact models. Do not infer a generated image from Markdown syntax alone.
- Independent concurrent facts: capture, active agent work, audio, steering acknowledgement, diagnostic capture, failure relevance and whether this item is currently visible in the panel. Existing queue state remains a legacy implementation fact until the steering change removes/replaces it.

These are display facts, not duplicated mutable lifecycle flags. Existing generation/cancellation and actor isolation stay intact. Manual speech of older content cannot relabel current work or create a completion event. A new request invalidates earlier speech events. Current `speechWarning:String` combines terminal audio failure with nonfatal length limitation; the projection needs typed severity/outcome from the existing speech boundary before red-error behavior is implemented.

Current completion notification follows projected `.completed` after sawWork; because projected phase prioritizes playback, its timing can also vary with speech. Replace eligibility with the delivery-aware rule rather than renaming that notification.

## Self-check before implementation

Normal voice: capture → silent work → playback → quiet; zero completion bursts. Speaking overlaps generation: playback signal, no false completion. Code-only output: no invented speech success; real visual cue if useful. Typed request: stays silent, cue only when hidden/unviewed. Speech fails mid-generation: audio failure, surviving text, work still accurate. Speech budget limit: subdued note, not red failure. New recording during playback: old audio stops through existing owner and cannot update new interaction. Error state: one red symbol, other side blank or genuinely independent information. New/Settings/draft guards unchanged. No obsolete response after thread change. No duplicate event while hovering/reading. No change to native window animation ownership.

## Scope

This is one revised behavior contract, not another choice among arbitrary themes. The three earlier alternatives are superseded. No application implementation or relaunch occurred during this revision. Native fixtures and signed flow evidence are still required before deployment of these content changes.


## Reading and completed tool activity — accepted design revision

While a tool runs, show its current action and actual safely rendered command, such as Running tests and a monospace command line. Commands in the study are illustrative; production labels come from the timeline/tool owner, never generated guesses. Bound simultaneous live activity to a small list/count, and avoid rendering secrets, raw environment variables or unrestricted stdout in the notch.

When tool work ends, replace its rows with plain `Worked · 12s` (actual measured time in production). It is not a button or dropdown; no chevron, hidden tool log or expandable terminal below it. The answer follows. Full tool history remains in the existing Conversation panel. Aggregate durations truthfully across parallel spans rather than summing overlapping wall times; unknown timing omits the number.

The compact hover starts with a short answer. A downward scroll gesture over the answer expands its reading area once, anchored at the screen top. Only subsequent scrolling moves through the full answer. An icon-only expand/reduce control provides a discoverable keyboard/AX alternative. Cap height to available display space and stable backing geometry; at the cap, scroll content. Keep action targets fixed, preserve reading offset, and do not shrink due to streaming or pointer movement inside. Collapse on deliberate reduce or leaving the surface under the existing grace rules. No composer or tool-history dropdown is introduced.

This requires native animation/input testing; the browser study demonstrates intent, not native focus or hardware acceptance. Do not reintroduce NSPanel recentering/resizing per SwiftUI animation sample. The host's stable envelope must accommodate the reading cap from creation/display reconciliation.

## Steering — behavior change, not a rename

Verified current code: `CodexAppServer` appends a Submission to its serial queue while active; `CodexClient` has turn/start and turn/interrupt paths and no turn/steer call. Desired behavior is to steer the active turn with a correction.

Implement and verify the pinned runtime's actual steering capability before presenting this as functional. The active turn identity stays authoritative; new input and attachments retain their own submission/context identity and transfer only on acknowledgement. Pending is not applied. Rejection preserves the draft/context and shows truthful failure; no silent conversion into a queued future request. Handle turn completion racing with steering explicitly: do not replay as a new request without an appropriate accepted-input contract. Stop/new recording/runtime retirement must invalidate late acknowledgement and audio. Until this work lands, the installed app continues its existing queue behavior; this proposal does not falsely relabel it.

## Spoken pointers to visual content — staged recommendation

Existing `SpeechTextSegmenter` skips fenced code; it does not currently create a spoken reference tied to a visual block. Preserve complete original Markdown/code in the answer. Only the speech projection may replace the skipped block with a short phrase such as I’ve included the code.

Design a semantic reference now: interaction ID + block ID + speech phrase ID + actual content kind. Handle split/unclosed fences, multiple blocks, entirely code output and cancellation. Avoid repeating a generic phrase for every small block or inventing language/filenames. Images/tables/files need their real content references, not a string heuristic.

Implement cue timing as a separate speech step after the notch activity/reading model and steering boundary are stable. A cue must be driven by playback of the reference phrase, not by finding words in generated text or enqueueing synthesis. Current speech exposes playing/finished state, not reliable word alignment, so exact phrase-time activation requires an explicit playback marker/callback. Without it, use a conservative content-based cue when appropriate and do not claim synchronisation. No extra LLM pass or rewritten source answer is required.

## Next implementation order

1. Land the activity/response rendering, icon controls, edge-justified events, greeting and native reading behavior with current ownership preserved.
2. Implement and verify active-turn steering before replacing queue-related UI in a shipped candidate; include late/failed acknowledgements and attachment/draft preservation.
3. Connect delivery-aware event eligibility and typed content references.
4. Add spoken content pointers and playback-timed visual cues as an independently verified speech change.

These are planning decisions; no application source or installed runtime was changed in this pass.
