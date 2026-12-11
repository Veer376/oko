# Notch and floating panel study

Open `/notch/` on the [design preview](../README.md). This folder owns the notch and floating conversation panel together: composed states, conversation layout, requests, attachments, the composer, commands, and surface material. Icon artwork and feedback live in the independent [icon study](../icons/); eye behavior and tuning live in the independent [eyes study](../eyes/).

## Ownership and workflow

Prototype new notch or floating panel behavior here first. Add the relevant scenarios to `scenes.js`, implement the behavior in its existing surface or shared component, and inspect both surfaces before porting it to the native app. Keep state changes, cancellation, failures, keyboard interaction, motion preferences and product-size layout reviewable. Browser fixtures are simulations; [the native notch/panel contract](../../docs/ui/NOTCH_PANEL.md) and `Sources/` establish production behavior.

| Owner | Responsibility |
| --- | --- |
| `scenes.js` | Scenario content and product states shared by both surfaces. |
| `island.js` | Notch shoulders, expansion, retained reader, composer, and command viewport. |
| `panel.js` | Floating panel transcript, toolbar groups, composer, and command presentation. |
| `bursts.js` | Shared burst row, icon fallback, and comparison gallery. |
| `blocks.js` | Shared messages, activity rows, permission cards, questions, draft results, and response actions. |
| `attachments.js`, `attachments.css`, `fixtures/` | Attachment rows, one click-open preview, and synthetic preview content. |
| `styles.css`, `glass.html`, `glass.css`, `glass.js` | Surface layout and the notch material study. |
| `main.js` | Scenario selection, turn playback, shared attachment ownership, and composition of the two surfaces. |
| `handoff.html`, `handoff.css`, `handoff.js` | Who holds the notch: setup's hand-offs and the hover rules, played against the island's live state. |
| `handoff-core.js`, `handoff-core.test.mjs` | The pure rules that study plays, ported from `IslandReducer` and `NotchOnboarding`, with their tests. |

## Notch and floating panel

The notch preview keeps its shoulders, expanded conversation, and composer in one surface. Hover or click to expand; `/` switches the conversation viewport to commands. The panel preview keeps the full transcript, floating toolbar groups, response actions, and its own composer. The same scenario drives both, so requests and state changes can be compared directly.

Use the scenario map to inspect ordinary conversation, active work, voice, access requests, questions, interruption, failure, attachments and commands. “Play a turn” sequences a simulated interaction. Preserve stable message elements and shared content owners as the scenarios change. Eye and icon implementations are imported from their own folders.

## Event bursts

Open [Event bursts](./#event-bursts) to compare insertion outcomes, requests, replies, interruptions, and failures. Each sample opens the corresponding scene in the interactive notch. Both shoulders expand equally around the camera. The left shows only the eyes; the right holds a one-line status and a fixed icon slot. Hover or expand for context. The “Inserted” examples compare an illustrative Notes icon with the down-arrow fallback. Amber “Check insertion” asks for verification; failed insertion keeps the draft available to copy in both previews.

The study holds the samples open for inspection. Native bursts expire after two seconds. The study uses synthetic app artwork and conversation data.

## Single-act access cards

Open [Read the clipboard](./?scene=clipboard#product) and [Open a website](./?scene=open-site#product) to see the card the `clipboard` and `open` tools show before a read or an unnamed site. It asks the act as a question ("Read your clipboard?", "Open youtube.com?"), says what will happen, and offers **Not now**, **Always** and **Allow once** (solid). A site keeps its full address behind "Show the address". This chat is left out: a read or an open is a single act. `blocks.js` takes `ask`, `durations: 'once'` and `address` on any access card. Native: `InteractionRequestCard`; the rule for when it appears is in [host actions](../../docs/host-actions/README.md#asking-first).

## Attachments

Open [Attachments](./?scene=context#product) to try the shared attachment row. Each explicit file, image, or screenshot has a stable signature icon, filename, and always-visible ×. Hovering or focusing the preview target moves the icon's acting parts. Clicking the icon or name opens a preview; clicking × removes the attachment from both surfaces and preserves the draft. `/screenshot` adds a sample explicit screenshot. Background context has no row entry, thumbnail, metadata, or preview.

`attachments.js` and `attachments.css` own the reusable row and click-open sample preview; `main.js` owns the attachment list and one preview instance shared by notch and panel. The [icon study](../icons/attachments.html) shows file, image, and screenshot hover poses. `ActionIcon` is retained separately. `fixtures/` holds synthetic preview artwork; the page never captures the user's desktop.

Native `ConversationDraftAttachments` reads the existing `ComposerModel` in both surfaces. `ConversationAttachmentPill` supplies the separate preview/remove targets; notch clicks open the existing panel preview. Background context is excluded from the row. Removing an explicit attachment does not alter automatic context capture or its settings. Submitted attachments cannot be retracted. The voice shortcut keeps its existing submission flow. Source and fixture checks are separate from signed-app acceptance.

## Listening glow

Open [`/notch/listening-glow.html`](listening-glow.html) to compare four ways light can spill out from under the notch while the microphone captures: Bloom (a soft pool), Horizon (a lit lower edge), Cast (the listening bars thrown down as beams) and Frost (a frosted glass ledge). Each runs at true size on a dark and a light desktop crop, driven by one clock: rest, mic opening, listening, sending. The voice is the synthetic phrase from the [listening bars study](../icons/listen/), so the shoulder bars, the eyes and the light move together.

`listening-glow.js` owns the turn, the meter, presence springs and the per-screen palettes; it writes shared values (`--p`, `--lv`, `--b`, and per-beam `--p0…3`, `--l0…3`) on the grid each frame. `listening-glow.css` turns them into each option's shape. Controls cover Loop or Hold to talk (letting go before the mic opens never shows light), Talking, Silent and Loud input, Citrus Tide, Ink and Aurora colour, slow motion, and Reduce Motion.

Bloom is the chosen option. Its source sits behind the shell's lower edge, so the light hangs under the notch; beside the notch it rises from nothing at the top of the screen to full at the shell's bottom, so the top corners never show an edge. `BloomGlowCanvas` in `Packages/Island/Sources/IslandUI/Notch/IslandListeningGlow.swift` ports this shape and its numbers; change them here first.

## Who holds the notch

Open [`/notch/handoff.html`](handoff.html) to play setup's hand-offs and the everyday hover rules while the island's state, timers and inputs update beside it. Setup sends you to the browser to sign in and to System Settings to switch things on. Each is a wait with the voice download's rules: the card explains itself for 2.6 seconds, folds into the notch with amber eyes and the pointer glyph, and opens again when setup needs an answer. Closing the notch no longer resets `hovered`, so it cannot reopen under a pointer that has not moved. A press without the pointer keeps the card open until it is put away. The card's cross, or ⌃Space, puts a question away: it folds with amber eyes and “Finish setup”, peeks on hover, and comes back on a click or ⌃Space (since 11 December 2026; quitting lives in the menu bar). Compare › Before plays the rules the app ran until 10 December 2026.

`handoff-core.js` holds the rules as pure functions, ported from `IslandReducer.swift` and `NotchOnboarding`. Run `node --test Design/notch/handoff-core.test.mjs`; its cases become the XCTest cases of the port. `handoff.js` plays the controller (pointer checks against the measured frame, timers, keys) and the setup host around them, and reuses the stand-ins and notch look of the [first-run study](../onboarding/). The app runs these rules since 10 December 2026; the shipping contract is [the setup contract](../../docs/ui/NOTCH_ONBOARDING.md). Change them here first.

Open `/notch/glass.html` to compare surface materials over sample windows. See the [native notch contract](../../docs/ui/NOTCH_PANEL.md) for production behavior.
