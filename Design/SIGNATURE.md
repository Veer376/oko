# Signature contract

Status: 12 November 2026. The notch and conversation panel use the Oko signature. The panel keeps the native editor and reader, with floating action groups, Geist, shared icons, inline requests, and the composer and command menu from the state study. Native fixtures and signed desktop acceptance are recorded separately.

See the [design index](README.md) for the standalone studies and how to run them.

## 1. The idea

**The notch is the face.** The product already lives in the MacBook notch, so the notch's black is the product's body and the eyes are the only light on it. Everything else follows from that.

Three words decide close calls: **quiet, alive, sharp**. Never loud, cute or busy.

One rule protects it: a signature element only counts if it works at product size. Every element is judged at hero size, in a true-size notch, at 16 px and at 64 px, on the same page at the same instant.

## 2. Materials

| Material | Rule | Token |
| --- | --- | --- |
| Black | The body. The notch, the island and the site's ground. | `signature.colors.ground` `#000000` |
| Ink | One warm white for the eyes, text and icons. Lower emphasis is the same ink at 56%, 30%, 10% and 8%. | `signature.colors.ink` `#F4F3EE`, `signature.opacity.*` |
| Signals | Red means a real failure, amber means the user is needed. In normal interaction the notch eyes carry it as light, not as a flat fill: one slow gradient fixed to the notch and seen through both eyes, amber rising from below for a request or warning, red sinking from above for a failure (`TONES` in `Design/eyes/engine.js`). Elsewhere it is one small tilted pill. | `failure` `#FF6A6A`, `attention` `#F2B25C` |
| Glass | Only for what floats above content: the panel's action groups and command menu, the state dock, the Tune panel on the page, and canvases. Cards use a tint. The expanded notch and panel share one behind-window glass material: see Notch material. | `signature.notch` |
| Setup light | The voice setup download uses one straight 3 pt warm-to-cool line flush to the bottom edge, visible tucked or open. Fill starts at a visible 10%. Paused is muted ink; failure is red. | `signature.colors.downloadWarm`, `downloadRose`, `downloadViolet`, `downloadCool` |

**Canvases** (decided 2026-11-24) come in three styles, a user setting:
- **Glass**, the default: light glass over the user's work, with the eyes before the title and the setup light's warm-to-cool colours as one 1.5 pt hairline along the top edge.
- **Paper:** a flat sheet. Hairlines and type do the work, with no glass, no hairline and no eyes.
- **Glass + Paper:** a glass shell and title around a paper sheet for reading.

Each style follows Light and Dark. Inner surfaces are tints or hairlines, never a second blur. Reduce Transparency and Increase Contrast make every style solid. They're defined in `Design/present/canvas/canvas.css`, and compared on recorded answers in `Design/present/canvas/studies/styles/`.

**What canvases hold** (decided 2026-11-24) follows one rule: ink at rest, light for what the voice is on now, the way the pen draws with light and settles into ink.
- **Ink** for words, lines and edges. **Fills** for areas are three solid greys, the ink mixed 8%, 16% and 30% into the style's surface. They're solid because models treat a colour as solid and fade it themselves.
- **Focus** is Oko's light: the pen's blue, on the thing being talked about now.
- **Kinds** take four data colours stepped from the light, always in this order: blue, pink, violet, teal. The order passed a colour-vision check in both appearances, on glass and on paper. Under protanopia the closest neighbours sit 12.9 apart in Light and 14.0 in Dark (OKLab ΔE; 8 is the target), and the first three stay apart even when any two meet. Charts start with ink, then follow the order. Words in a data colour are mixed 72% with the ink, which keeps them above 5:1.
- **Meaning** keeps green for done, and amber and red for the notch's signals: needs you, and failed. They're never a series and always come with words. Warm hues are kept for signals, so the data colours are cool, plus pink.
- **Type:** labels on charts and lines 11–11.5, small 12, tables and diagrams 13, body 14 (14.5 on paper), headings 14.5, 15.5 and 17, one figure that carries the answer 26, mono 12.5.
- **Space:** parts 10 points apart, items in a row or column 8, a row 10 above what follows. Cards pad 9 × 12. Boxes and cards take their corner radius from the canvas style.
- **Building blocks** for html parts: card, pill, box (a cell or tile), big (the figure), row, col, cols (equal columns), and a class for each colour. An html card is drawn exactly like a `card()`.

The data colours live in `Design/tokens.json`. Html parts get theirs from `Design/present/canvas/html-base.js`, and cards, charts and diagrams from `canvas.css`. The specimens page (`Design/present/canvas/`) shows them all.

There is no brand hue: the data colours are for content, never for Oko's own chrome. The old cobalt accent is retired: `accent` is now the ink itself. System switches and pickers use `controlTint` (graphite) so their own knobs stay visible.

The app keeps its Light and Dark setting. Dark is the signature (black canvas, ink text). Light is its paper inverse (`#FBFAF7` canvas, `#0B0B0C` ink). The notch and island are always dark: black at rest, smoked glass below the band when open.

## 3. The mark

Two tall rounded eyes, tilted outward at the top. No body, no outline, no second colour. Each eye is one thick curve drawn from parameters, not a fixed path, so it can become a pill, a round, a slit, a dot, an arc or a chevron and still be the same eye.

| Parameter | Value | Meaning |
| --- | --- | --- |
| `ratio` | 0.62 | eye width ÷ height |
| `gap` | 1.1 | centre-to-centre distance, in eye heights |
| `tilt` | 0° | upright capsule eyes |
| `slant` | 28° | a lid, when one visits, descends toward the centre |

- **Small sizes.** Under about 20 pt per eye the mark is drawn 20% heavier, with calmer lids and a slightly smaller gaze range. The view picks this on its own.
- **On a ball.** The eyes sit on a sphere. A glance turns it: the near eye thins at the rim, the far eye fattens, and a look down flattens both against the bottom edge. The curvature is fixed (80% of a full ball) and is not a control.
- **Whole at rest.** No lid sits on the eyes by default. Expressions are shapes (neutral, wide, round, dot, slit, closed, happy, wince, sad, fierce, sleepy, pause) and states choose them; idle only visits a few (focus, doubt, a look around, a stretch, a tilt). The brand page plays each one.
- **Agent and name.** Decided 11 November 2026; the name is Oko. The eyes alone are the agent: the notch, the floating capsule, the app icon, the tab icon, onboarding, and any demo where Oko shows or does something. They never carry letters. The wordmark is the name: the same two eyes, parted and widened into the letter o, with a k between them (shown on the brand page). It goes where the product is named: site header and footer, titles, share cards, the installer, the About window, legal pages. It never appears inside the notch, and the wordmark and the eyes never sit side by side. This replaces the earlier "eyes, then the name" lockup.
- **Between them.** The eyes part and widen, the k rises last and leaves first, and one blink marks the change. Use it once per place: first launch, the top of the site. Wordmark geometry: `ratio` 0.74, `gap` 1.9, `tilt` 3°; the k is drawn in `Design/brand/shapes.js`. As a name the eyes stay letters: no idle bits, and glances reach 22% as far.
- **Hello moment.** The one time Oko introduces itself: dark, closed eyes appear, they try to open and fall back, then they are suddenly here: wide, a double blink, a look left and right, they find you, then spell the name, and the line settles under it. The waking is the rig's own `wake` act. Full cut 4.7 s for the top of the site and first launch; short cut 1.4 s (open, name, settle) for onboarding steps and after an update. Never each time the notch opens. Built on the brand page (`Design/brand/mark.js` directs the web rig); native setup plays the wake alone, and the app has no full hello yet.
- **Small marks.** Notch and no-notch capsule use the small drawing at about 15 pt. The tab icon is the app icon at 16 px. A pasted link (1200 × 630) carries the wordmark, the line and the address on black. The installer window shows the icon, the way to the Applications folder and the folder, nothing else, on pure black: a dotted curve in the pen's Glacier light that ends in the pen's hand loop around the folder (decided 10 December 2026; built in [installer/](installer/README.md), whose window replaces the brand page's straight-arrow mock-up). Other mock-ups on the brand page; no exported files yet.
- **Voice.** The line is "Your Mac, awake." Say what happened; name the thing as the person sees it; "I" only for something Oko did, no pronoun in notch status; one question at a time with the answers as buttons; a failure says what failed and what is still safe; no exclamation marks, emoji or hype. Out loud: one or two sentences, the result and not the steps. "Oko" with a capital in sentences, lowercase only as the drawn wordmark, said "OH-ko", referred to as "it". Examples on the brand page.
- **Never** freeze it as a static logo where it can be alive, recolour it, give it a face or body, or use it as decoration. It is an instrument: it shows state.

## 4. Motion

The eyes are the state interface. They say what is actually happening, taken from the capture and playback owners, not from a label.

| State | App phases | What the eyes do |
| --- | --- | --- |
| Idle | idle, completed, interrupted, waiting | Whole eyes, slow breath, uneven blinks (2.6–6.2 s), glances, follows the pointer, and one small bit every several seconds. |
| Asleep | none yet (setup, before the notch wakes) | Two lines, low and dim, breathing. |
| Mic opening | preparing microphone | The eyes close to a point and open like an aperture; listening is the same motion, finished. |
| Listening | microphone capturing | Round means receiving. The rounds open with the voice, lean in, and nod on pauses. |
| Transcribing | transcribing | Two dots hop in turn. |
| Loading | preparing, connecting, preparing speech | Two dots trade places once per beat. |
| Working | working | A gesture that loops until the tool changes, each with its own silhouette. No tool: thinking, up and away. Terminal: the eyes become a prompt and a cursor. Search: one eye shut, the other a lens. Pointer: goes to a place and presses it. Files: tilted like a pen, drawing loops. Any other tool: winds up and goes round. The rig also has reading and comparing, which no app tool selects yet. |
| Speaking | playback | Every syllable is a stretch, the right eye a beat behind. |
| Access | awaiting input, an access request | It jumps to get you, then one thing on repeat: down at what it wants, back up at you. Amber rises through the eyes. |
| Question | awaiting input, a question | The same jump, then a tilted head with one eye larger; it changes sides while it waits. The same amber. |
| Waited too long | a request unanswered for 45 s | Like someone asleep on a bus: heavy lids, the head slides down, a z or two, a jolt awake, a look both ways, and again. The amber stays. |
| Stopping | stopping | Two upright bars, pulsing. |
| Failing | failed | A flinch, a wince, the drop, one look back up. Red falls in from above. Recovers after 4.4 s. |

Things that happen once are acts. They play over the state and leave it as it was, or leave idle behind.

| Act | When | What the eyes do |
| --- | --- | --- |
| Wake | setup, the hello moment | A failed try, then wide open, a double blink, a look each way. |
| Done | a turn completes | A crouch, a jump, and the eyes smile on the way up. |
| Interrupted | you stopped it | Two upright bars, dead still, then back to you. Never red. |
| Look down | "Inserted" | Leans over the edge of the notch and looks down at what it just placed. Free for anything else that lands on the Mac. |
| Allowed, Not now, New direction, Found it | not sent by the app yet | Two nods; a small shake; a double-take; one bright wide moment. |

Rules:

- States only move spring targets, so any interruption continues from the current pose.
- Lids close faster than they open. Expression changes hide behind a blink.
- Listening and failing are truthful on the first frame: no blink, no waiting.
- Every state change gets a small acknowledging pop.
- An act plays once, where it can be seen. Eyes that appear after a turn has finished do not celebrate it again.
- The host can light a calm state: a warning beside finished work is amber eyes at rest, not an invented state.
- Reduce Motion keeps every state readable with no bounce, no blinks, no gestures and no acts; the light does not travel.

**Canvases** (decided 2026-11-24) move only when the voice gives them something to do, in five moves:
- **Arrive:** rise 6 points as they fade in, over 320 ms. Things that arrive on the same beat come 60 ms apart. A canvas also grows from 98.5%. A text that changes fades in again, the way an expression change hides behind a blink.
- **Change:** position and size move on a gentle spring over 520 ms, landing 2% past and settling. Colour and opacity fade over 240 ms.
- **Emphasise:** what the voice is on takes the focus blue with a soft halo, and what it has passed dims to 35%. Nothing bounces, shakes or pulses.
- **Leave:** fade and sink over 200 ms, faster than arriving, as lids close faster than they open. What stood around it glides into the space.
- **Draw:** a line on a canvas draws itself over 460 ms, and its head lands as it arrives.

Reduce Motion keeps only short fades: nothing travels, springs or draws. The timings are tokens in `Design/present/canvas/canvas.css`; arrivals and exits of elements are played from `motion.js`. `Design/present/canvas/studies/motion/` plays them on a scripted answer and on recorded answers.

## 5. The island

It follows [the notch contract](../docs/ui/NOTCH_PANEL.md); this section only says how the signature sits on it.

- **Rest:** the bare notch. No mark, no shoulders.
- **Live:** two 24 pt shoulders. Left: the eyes. Right: one fact (real input level, playback, or the current tool).
- **Cue:** equal shoulders, 84–148 pt each. Left: eyes only. Right: a short status and one icon at the outer edge. The eyes carry the signal as light (amber: request or warning; red: failure). More context is available on hover, to VoiceOver, and in the conversation.
- **Expanded** (150 ms hover dwell, 220 ms exit grace): the conversation and a growing native composer.

The [event burst gallery](notch/#event-bursts) compares every cue, including the destination app icon and down-arrow fallback for “Inserted.”

The expansion follows four rules:

1. **It shows the conversation, not the current turn.** What it last said stays on screen while you answer it. Newest at the bottom; older messages scroll under a fade, inside a 144–360 pt reader, bounded by the screen. The content width is 448 pt. User/assistant messages have 14 pt between them; a new user turn begins after 26 pt. The reader ends with 24 pt of breathing room above the composer.
2. **It is steady.** A message is the same element, in the same place, at the same size, from the first word you say to the answer under it. Nothing folds, shrinks or re-enters when the state changes. The height may grow at any time; it gives height back only when the pointer has left and no turn is running, and spare room stays below the top-aligned thread. New conversations retain the engaged height with the greeting near the top.
3. **It has a composer.** The field grows from 28 to 132 pt, then scrolls internally, with one primary button with the same meanings as the panel's (nothing, Send, Stop, Steer, Force Stop). Stop lives here, not floating over the answer. The field keeps its 8% ink background on hover and shows no border or ring on focus; the caret is enough.
4. **A slash swaps the thread for the commands, in the room the thread already had.** The notch does not grow. Results keep their usual top-to-bottom order; short lists sit against the composer. Long lists scroll inside an explicitly clipped viewport, including keyboard selection and entrance motion. The notch and panel share the command catalog, caret-token parser and action execution: conversation actions, context, files/images, skills, model/thinking selection and refresh, panel and settings. Commands work at any whitespace-delimited caret token. `/history` and `/model` keep their searchable second level in the same viewport. Type to filter (the command's own word ranks first), arrows and Return to run, Escape to go back. Skills use their own sparkle icon. There are no header or under-answer action buttons.

The reader smoothly follows the moving bottom during streaming; a new delta updates the target without restarting the easing. Any upward movement detaches it. A simple down arrow appears during manual scrolling above the bottom, then fades after 850 ms of stillness. It remains available while hovered; its arrowhead separates from the stem and moves down on hover. Clicking restores following, and manual scrolling cancels that animation. Reduce Motion follows immediately. Vertical gestures over code, tables and equations belong to the conversation, while horizontal gestures remain with the block. Delivered/Ingested badges disappear three seconds after their state changes; Sending remains until acknowledged.

**Text is text.** Every message can be selected and copied. In the notch an answer is only its words: Copy and Speak are the commands `/copy` and `/speak`, acting on the last answer. In the panel each answer keeps Copy and Speak beneath it.

Radii: island and panel 22, cards 12, routine controls 9, composer 17, compact notch 10.

### Every state

One map drives the eyes, the notch and the panel together (`Design/notch/scenes.js`). It mirrors the app's phases, cues and requests.

| State | Eyes | Notch, compact | Notch, expanded | Panel |
| --- | --- | --- | --- | --- |
| New conversation | idle | bare | greeting, composer | mark, greeting, empty draft |
| Rest | idle | bare | the conversation so far, composer | the conversation so far |
| Mic opening | mic opening | eyes + spinner | composer in voice mode | composer in voice mode |
| Listening | listening | eyes + input level | live words in the composer | live words in the composer |
| Sending | loading | eyes + spinner | the request | request, "Working" |
| Working | working | eyes + tool mark | the request | request, "Working · 3s" |
| Using a tool | working, the tool's gesture | eyes + the tool's icon, live | request, current tool and target | request, the full list of steps |
| Speaking | speaking | eyes + playback level | answer under the request; the composer's button is Stop | "Worked · 12s", answer, actions shown |
| Done | idle, after the done act | bare | request, answer | answer; actions on hover |
| Access request | access | amber: "Access" + lock | Allow access to X? Not now / Always / **This chat** | the same card, inline |
| Question | question | amber: "Question" + question bubble | options, answer field with Send at its right, quiet Skip | the same card, inline |
| New direction | working (the new-direction act in the study) | eyes + tool mark | both messages, "Updating direction…" | follow-up with Sending / Delivered / Ingested |
| Stopping | stopping | eyes + spinner | "Stopping…"; the composer's button is Force Stop | primary button becomes Force Stop |
| Interrupted | idle, after the interrupted act | neutral: "Interrupted" + stop square | partial answer | partial answer, labelled |
| Request failed | failing | red: "Request failed" + error icon | request and error row | "Failed", cause, the right recovery |
| Voice unavailable | failing | red: "Voice unavailable" + muted mic | cause | notice; typing still works |
| Couldn't speak | failing | red: "Couldn’t speak" + muted speaker | answer kept | answer kept, small notice |
| Text answer | idle, after the done act | neutral: "Answer ready" + message bubble | request, answer | hidden |
| Inserted | current activity, plus the look-down act | neutral: "Inserted" + app icon or down arrow | draft, destination, Copy | same draft card |
| Unconfirmed insert | current activity, lit amber | amber: "Check insertion" + warning | draft, verification note, Copy | same draft card |
| Failed insert | failing | red: "Couldn’t insert" + error icon | draft, failure status, Copy | same draft card |
| Draft | idle | bare | draft in the notch composer; Send appears | Send appears with the first character |
| Attachments | idle | bare | icon + name previews; visible × removes | same pills and draft owner; Send waits for input preparation |
| Commands | idle | bare | the thread's room becomes the command list | glass menu above the composer |
| Dictating | listening | eyes + input level | words in the composer | waveform; writes to the draft, does not send |
| Preparing voice at setup | idle | eyes left, speech icon right, progress along the bottom | setup card, same bottom progress | — |

Rules that hold across the map:

- **Requests.** Work pauses and the amber stays until you answer; it never times out into a yes. After 45 s unanswered the eyes doze beside it, still amber. The narrowest grant ("This chat") is the solid button; "Always" is secondary; "Not now" is quiet text. Each choice explains itself on hover. An explicit decision becomes a one-line receipt while that execution remains current. Cancelled, expired or failed grants never show an approval receipt; question receipts do not retain answer contents.
- **One primary button in the composer.** Nothing with an empty draft; Send with a draft; Stop during work; Steer during work with a draft; Force Stop while stopping.
- **Ordinary completion is silent.** A typed answer completed while the panel was hidden and an explicit text insertion have their own cues.
- **Failure is one red signal** plus the cause in words, with the request and any partial answer kept. An interruption is not a failure and is never red.
- **Same pieces on both surfaces.** The request bubble, tool row, answer and request cards are built once (`Design/notch/blocks.js`) and drawn in the notch and the panel.

Not designed yet: Settings (General, Voice, Access, Diagnostics), conversation history, media previews and tool-detail output.

## 6. Type

Decided: **Geist** for everything read, **Geist Mono** for machine facts (commands, paths, labels). Neutral on purpose: the eyes are the only character on the page. Both are open-licence.

Sizes: 12 status and tools, 13 request, 13.5 answer, 19 greeting, 10.5 uppercase mono labels. A message keeps its size from the first spoken word to the sent bubble.

The notch bundles Geist Regular/Medium/Semibold and Geist Mono Regular with their SIL Open Font License in `IslandUI/Resources`. The conversation panel uses the same fonts; Settings retains native system typography. On the page the fonts load from Google Fonts and should be self-hosted before the site ships.

## 7. Icons

A 16 px grid with rounded 1.5 px outlines. Each icon's acting parts can move independently:

| Icon | Acting part | Its motion |
| --- | --- | --- |
| Pointer | arrow and attached stem | moves down and clicks, then briefly flicks its stem; hover tilts the pointer |
| Terminal | the caret | slides; blinks while a command runs |
| Search | light through the glass, then the whole magnifier | a diagonal reflection crosses the lens; the lens and handle look around together and return before the next shine. Hover or focus plays just one reflection |
| File | two lines inside a folded page | reads the lines in sequence; hover changes their lengths |
| Tool | open-ended wrench | rocks around its grip; hover lifts it |
| Skill | sparkle | turns slightly on hover |
| Scroll to latest | arrowhead | separates from its stationary stem on hover |
| Lock | the bolt | turns |
| Microphone, speaker | the capsule | swells with level |
| Copy | rear sheet cap | moves 1.2 px up and left on hover or focus; front sheet stays fixed |
| Compose, send | the pen, the shaft | moves the way the action does |
| Settings | the two knobs | slide apart |

Hover poses acknowledge the control; live sequences run while the action is happening in the notch shoulder or current tool row. Pure marks (check, chevron, close) are line only. Artwork lives in `Design/icons/icons.js`. The revised search, pointer, file, tool, skill, scroll, copy and screenshot motions live in `Design/icons/icon-motion.json`; `scripts/generate-signature-icons.py` emits their native paths, poses and CSS keyframes. The notch uses `SignatureIcon` and `SignatureButtonStyle`. The panel shares the signature icons for its chrome, composer, commands and response actions. Settings uses the shared Copy control and retains SF Symbols for its other actions.

Radios and signals use the eye's own shape: a small tilted pill, outlined until chosen, amber when it needs you, red when it failed.

Attachment pills: [the reusable study](icons/attachments.html) and native `ConversationAttachmentPill` keep a file, image, or screenshot glyph beside the filename, with an always-visible ×. Hover moves the glyph's acting parts without changing its meaning. Icon + name previews; × removes. The separate `ActionIcon` / `SignatureActionIcon` identity/action class remains available, but is not used to hide removal in an attachment's type icon.

## 8. Feedback

Every control answers: a wash on hover (ink at 8%), a spring back from 90–95% scale on press, a 1.5 px ink focus ring. Solid buttons are ink on black with a soft ring on hover. Controls appear when they are needed (the send button springs in when there is text; variation chips arrive with their state).

**Feedback and state compose.** Hover and focus acknowledge an available action; an explicit action result selects its state glyph. `StateIcon` / `SignatureStateIcon` owns the fixed-slot crossfade, while `CopyButton` / `SignatureCopyButton` owns the copy result and its single deadline. Copy's rear cap lifts on hover, the button presses to 94%, and only a successful clipboard write changes the glyph to a checkmark for 1.5 seconds. Failure retains Copy in red with a truthful tooltip and accessibility value. Repeated copying renews confirmation; payload changes and removal clear it. Reduce Motion preserves the result without movement. See the [reusable pattern and example](icons/README.md#state-icons-and-copy). Copy menu items and commands retain their native presentation.

## 9. Where it lives

| What | Where |
| --- | --- |
| Token source | `Design/tokens.json` → `python3 scripts/generate-design-tokens.py` |
| Generated | `Packages/Island/Sources/IslandUI/IslandDesignTokens.swift`, `Design/oko.css`, `Design/signature.css` |
| Eye study and rig, web | `Design/eyes/` (`index.html`, `study.js`, `study.css`, `engine.js`) |
| Eye rig, app (a line-for-line port) | `Packages/Island/Sources/IslandUI/Signature/` |
| Parity guard | `node Design/eyes/export-parity.mjs` regenerates the fixture; `SignatureEyesParityTests` replays it |
| Notch and floating panel study, states and requests | `Design/notch/` (`index.html`, `scenes.js`, `island.js`, `panel.js`, `blocks.js`, `styles.css`) |
| Icon study, artwork and feedback | `Design/icons/` (`index.html`, `study.js`, `icons.js`, `icons.css`, `icon-motion.json`) |
| Native notch thread, commands and height | `Packages/Island/Sources/IslandUI/Interaction/`, `IslandController.swift` |
| Native shared draft and requests | `Sources/Presentation/IslandComposer.swift`, `InteractionRequestCard.swift`, `InteractionRequestStore.swift` |
| Native icon artwork guard | `python3 scripts/generate-signature-icons.py --check` (also runs in automated integration) |
| Kit for other platforms | `Design/kit/` (porting guide, neutral fixture, marks, icons); `node scripts/export-signature-kit.mjs --check` guards it, `--bundle <dir>` hands it over |

Change eye behaviour in `engine.js` first, re-export the fixture, then port. The parity test fails if the two drift. To bring the signature to another app or platform, start at [kit/README.md](kit/README.md).

## 10. Open

- **App icon.** Five options on the brand page (Eyes, Name, Paper, Notch, Glance); none chosen, no icon file in the project.
- **First run.** The [onboarding study](onboarding/README.md) demonstrates waking each sense in the notch, including a simulated background download. See [native setup](../docs/ui/NOTCH_ONBOARDING.md) for required steps, resume behavior, and visual evidence. The study also retains exploratory branches such as skipping; they are not supported by the native setup gate.
- **The site.** `Website/index.html` with `Website/site/`. The page is a light desktop and the notch is the only black thing on it: it opens the page as a full black curtain playing the hello moment, shrinks into a notch that stays at the top, acts out three demonstrations on the page's windows, takes the visitor where they ask, and lowers the curtain again at the end, where the eyes spell the name. The demonstrations are simulations and are labelled so. The lab is `Design/notch/`.
- **Notch material.** Decided 2026-11-12. The band that joins the hardware is always solid black, and so is the notch at rest. When the notch opens over content, the part below the band is smoked glass: one blur for the whole shell under a black tint that eases to 55% at the bottom edge. No rim, no sheen, no grain. Inner surfaces are tints, never a second blur. Reduce Transparency and Increase Contrast keep it solid. Tokens: `signature.notch.blur` (25 px) and `signature.notch.depth` (0.55). On the site (`Website/site/site.css`) both are used exactly. In the app (`NotchBody` in the notch kit) the depth is used, but the blur is the system's own (`NSVisualEffectView`, HUD material, dark): macOS has no public way to set a blur radius, and the system material adds its own darkening, so the app will read darker than the site. Built and compiled, not yet seen on a real notch. The floating capsule for Macs without a notch stays solid. Study with controls: `Design/notch/glass.html`.
- **Brand in the app.** The brand page (`Design/brand/`) is a design page. The wordmark, the hello moment, the small marks and the voice wording are not in the app, and no assets are exported.
- **Type beyond the notch.** Apply the bundled typefaces when porting the panel and Settings.
- **Voice light.** Parked; restore from the stash when colour is taken up again.
- **Speaking level.** The app does not expose a playback level, so speaking eyes use the simulated voice. Listening uses the real input level.
- **Acts the app cannot send yet.** Allowed, Not now, New direction and Found it exist in the rig and the studies, but the app has no event for them: a decision is only a text receipt, and steering and search results carry no signal to the notch. Asleep has no app phase either.
- **Not verified on hardware.** The app changes are built and unit-tested; nobody has looked at them in the running, signed app.
