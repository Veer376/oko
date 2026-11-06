# Conversation panel presence redesign

Implementation record: 29 October 2026. The approved interactive `companion-presence-refined` study defines the panel's visual direction. Native rendering uses system typography, SF Symbols and AppKit material; native screenshots are the acceptance evidence, not the browser study.

## Current interface

- One resizable panel, retaining its native window, editor, draft, media leases and reading position. Settings occupies that panel's content plane. Back restores the conversation and editor focus. Hiding the panel does not stop work or speech.
- Three independent floating glass action groups: workspace; history/new conversation; Settings/hide. Settings replaces workspace/history/new with Back and keeps its gear visibly selected. There is no toolbar divider, chat brand footer or Access footer.
- Opaque white/graphite reading surface, cobalt interaction emphasis, 14-point conversation/editor text, 12-point supporting text, 21-point Settings headings. The response mark sits above the content at its left edge. User messages align right, with Copy in the context menu; response Copy/Speak actions reveal on hover or keyboard focus.
- Shared 30-point capsule components identify attachments, context, skills and allowed apps. Opening previews and removal are separate targets. Captured context, expired artifacts, refresh and permission recovery retain their original meanings; details live in previews/context menus.
- The composer starts as a 34-point editor/control row with 8-point internal padding and a 17-point radius. It grows for wrapped text and draft capsules. The inward gradient and restrained focus border use the same portable palette. Slash commands retain native keyboard/IME navigation and appear above the composer.
- Settings has General, Voice, Access and Diagnostics navigation, bindings to existing preferences/actions, truthful local/cloud descriptions, actual permission status, native app identity icons and execution grants. Granted checks are green; errors/destructive actions are red. Unsupported sign-out/model provisioning was not invented.

Portable color/geometry/motion values are in `Design/tokens.json`; `scripts/generate-design-tokens.py` generates native constants and CSS variables deterministically. System/Light/Dark appearance selection remains owned by the coordinator.

## Recording and action ownership

The composer microphone starts dictation bound to that draft generation. The waveform runs only while the microphone is actually capturing, using the current input level; finalization shows a progress indicator. Provisional transcription appears in the native editor, without overwriting its base draft. Clicking the capsule finishes capture and commits final text/context into the same draft, preserving attachments and pending imports. It does not submit to the agent. Cancellation, silence and failure retain the base draft; stale/duplicate results cannot fall through into submission.

Command–Option and the existing manual-recording flow retain their original submission policy. Their immutable recording destination is captured at invocation. Clicking the waveform during an already active shortcut/manual recording finishes that existing route; presentation changes cannot reclassify it. With Settings open, shortcut voice still submits separately and preserves the hidden draft.

The composer has one primary action: Stop with no draft input during work; Send/Steer with draft input; Force Stop while stopping. Input awaiting attachment/context preparation keeps a disabled Send rather than changing meaning to Stop. Enter continues to submit only sendable input; empty Enter never cancels work. Explicit Stop still uses the existing cancellation owners.

## Verification

Native fixture images and a manifest are retained under `docs/evidence/panel-presence-2026-10-29/`. Fixture inputs do not capture screen/microphone, play audio, contact an agent or change system permissions. Named high-contrast appearances do not prove the actual macOS Increase Contrast preference is enabled. Real Reduce Motion/Reduce Transparency and signed-app/hardware acceptance are recorded separately.

Verification completed on 29 October 2026:

| Check | Result |
| --- | --- |
| Focused composer/recording/editor/Settings checks | 78 XCTest cases, zero failures before final optical polish |
| `scripts/test-integration.sh automated` | 585 XCTest cases and 14 Python cases, zero failures |
| Full Debug app suite | 635 cases executed, 13 explicit opt-in skips, zero failures |
| Package tests | MVCIsland 13, DynamicNotchKit 5, AudioDucking 29; zero failures |
| Native views | 95 primary PNG fixtures at 360/440/640 points, both appearances, plus named accessibility appearances and short-height cases; supplemental existing native fixtures retained separately |
| Builds | Debug/test host and optimized Release passed; final signed candidate uses the existing designated requirement |
| Review | Independent source and actual-image review; corrected native menu sizing, editor reflow, hidden-editor focus, Settings navigation/field alignment and direct current-command presentation |

The full suite includes the production coordinator's draft-only completion, immutable destination, cancellation and late-callback tests; native tests preserve window/editor/scroll identity through repeated Settings/hide cycles, remeasure text on resize and keep the hidden editor out of keyboard focus. Long workspace/attachment identities have native containment assertions. The subsequent small workspace-width correction is verified by a focused native rerun rather than repeating unrelated service tests.

The main checkout's 35 imported baseline files were hash-verified unchanged. The deferred notch-composer stash is retained. This worktree carries that latest working baseline plus the panel implementation; unrelated baseline changes have not been represented as new work from this redesign.

After explicit “Install and relaunch” authorization, the signed candidate was installed at `/Applications/Companion.app` with a recoverable prior bundle and its existing designated requirement. Its empty draft, retained History, inline Settings/Back, native focus restoration, slash menu and Shift–Enter were observed in the installed app. The temporary validation draft was cleared without submission. Actual microphone dictation, physical global shortcuts, IME, Spaces/full-screen, additional displays and enabled system accessibility modes remain pending. The signed candidate and exact test/build identity are recorded in `docs/evidence/panel-presence-2026-10-29/candidate.json` and `verification.json`.

The visual study uses browser typography and simulated content; the native implementation keeps the agreed 14-point text and actual provider/permission/diagnostic controls. It is not a claim of pixel identity across rendering engines or of hardware acceptance.


### First-open follow-up

The installed empty conversation was once blank while the app heartbeat remained live. A bounded numeric layout observation recorded the native zero-size first layout and later real viewport. Empty-state mounting now depends on conversation/loading data rather than a transient height threshold; geometry is read at the outer GeometryReader boundary. First-open, history-to-empty and loading-only native fixtures inspect rendered foreground content. An attempted in-process accessibility traversal did not reach SwiftUI virtual text and was discarded as invalid test evidence. Actual installed accessibility and screenshots subsequently exposed the greeting. The earlier UI bridge timeout is not evidence of an application freeze; the sampled main thread was in its native event loop. Numeric layout diagnostics exclude content and skip the XCTest host.


Final installation state: after the user unlocked the Mac, the final signed empty-state correction was installed and relaunched at `/Applications/Companion.app`. The installed executable matches `build/PanelPresence/Companion.app` and passed deep/strict signature verification. Native accessibility confirmed the named greeting, empty draft, selected Settings action and Back/focus behavior; the panel was left open. Prior bundles remain recoverable. Physical microphone, global-shortcut, IME, Spaces/display and enabled accessibility-mode trials remain separate pending acceptance.

## Panel refinement — 29 October 2026

Workspace uses the SF Symbols folder; copy actions use square.on.square consistently. Settings navigation is an icon-only Back action. User bubbles fit their content within the existing maximum reading width and omit foreground-control metadata (the underlying policy is unchanged). The composer retains its native editor above a separate bottom action row, including attachments, voice and the adaptive primary action.

Activity appears only within Working, expanded when work begins and collapsed when it settles; explicit collapse during a turn survives streaming updates. Each command opens one bounded detail container with arguments, output, file diffs and a single copy action. File and attachment previews remain available. Owner-reported errors are deduplicated in the response region, never in the composer.

Refinement verification: 66 focused tests passed, including native fixtures at 360/440/640 points in both appearances. Signed Release built, verified and installed with an unchanged designated requirement and recoverable prior bundle. Installed folder, removed foreground metadata, text/action ordering and icon-only Settings Back/focus restoration were observed. Live command detail interaction and physical voice trials were not rerun. See `docs/evidence/panel-refinement-2026-10-29/verification.json`.

Response chrome: the activity disclosure above the answer is the sole Working/Worked duration label. Responses have no signal mark or duplicate duration footer; copy and speech actions remain available on hover/focus. The empty-state signature is unchanged.

Header pills overlay the conversation scroll viewport. A scrollable top content inset keeps the first item readable at rest; subsequent content travels behind the individual glass pills rather than clipping at a separate toolbar boundary. Settings retain an internal top inset for their navigation.

## Follow-up chronology and delivery

Activity is grouped into consecutive segments within a turn. User messages, assistant messages and turn changes break groups; segment identity comes from the first activity item, so streaming updates and preceding-history insertion retain disclosure identity. An existing tool completion stays where that tool started. Only the latest segment inherits ongoing turn state; preceding segments derive status from their members. Total turn duration appears once, on the final response or otherwise the latest activity segment.

Live follow-ups show Sending while awaiting steering acknowledgement, Delivered after the RPC succeeds, and Ingested only after an exact `clientId` user-item echo. An early echo cannot regress on a late acknowledgement. These badges describe transport/recording, not whether the model followed the instruction. Uncertain/rejected delivery retains the existing recovery notice without automatic replay. History does not synthesize delivery badges.

## Composer commands, clipboard and activity disclosure

Slash commands use the token at the native editor's caret, after whitespace or at the start of the draft. They work in the middle of a sentence or after a newline, preserve surrounding text and restore the caret at the removed command. URLs and path fragments do not trigger command search. Escape, modifier keys and marked IME text retain their native behavior.

The accessory app's composer handles Cmd-V through its first-responder text view, routing PNG/TIFF clipboard images and file URLs into existing generation-fenced staging. Plain text retains the NSTextView paste path; hidden/read-only editors cannot consume image paste.

Activity and tool rows have one disclosure/status icon slot. Hover or expansion shows the chevron; collapsed rows otherwise show outcome status. Tool titles truncate on one line with a full-title tooltip. Failed command output stays in expandable details instead of repeating unbounded raw error banners below collapsed activity. The Failed heading remains visible; sandbox denials are not suppressed or bypassed.
