# Signature contract

Status: 11 November 2026. The native notch now implements the conversation thread, retained reading height, shared composer, slash commands, selectable text, coloured cue eyes, request cards and decision receipts. Geist and the animated signature icons are bundled. Eyes, icon artwork and tokens share the website's sources or parity checks. The conversation panel retains its existing layout and controls. Native-fixture verification is separate from acceptance in the installed, signed app. Voice light is designed and parked. "Companion" is a placeholder name.

Review the reference with the `website` configuration in `.claude/launch.json`: `python3 -m http.server 4173 --bind 127.0.0.1 --directory Website`, then open `http://localhost:4173`.

## 1. The idea

**The notch is the face.** The product already lives in the MacBook notch, so the notch's black is the product's body and the eyes are the only light on it. Everything else follows from that.

Three words decide close calls: **quiet, alive, sharp**. Never loud, cute or busy.

One rule protects it: a signature element only counts if it works at product size. Every element is judged at hero size, in a true-size notch, at 16 px and at 64 px, on the same page at the same instant.

## 2. Materials

| Material | Rule | Token |
| --- | --- | --- |
| Black | The body. The notch, the island and the site's ground. | `signature.colors.ground` `#000000` |
| Ink | One warm white for the eyes, text and icons. Lower emphasis is the same ink at 56%, 30%, 10% and 8%. | `signature.colors.ink` `#F4F3EE`, `signature.opacity.*` |
| Signals | The only hues. Red means a real failure, amber means the user is needed. In the notch the eyes themselves take the colour and nothing sits beside them; elsewhere it is one small tilted pill. | `failure` `#FF6A6A`, `attention` `#F2B25C` |
| Glass | Only for what floats above content: the panel's action groups and command menu, the state dock and the Tune panel on the page. Never a card background. The open notch is the one large glass surface: see Notch material. | `signature.notch` |
| Colour | None yet. Voice light (warm inside the eyes while listening, cool outside while speaking) is designed and parked in git stash "Voice light (signature step 03…)". | — |

There is no brand hue. The old cobalt accent is retired: `accent` is now the ink itself. System switches and pickers use `controlTint` (graphite) so their own knobs stay visible.

The app keeps its Light and Dark setting. Dark is the signature (black canvas, ink text). Light is its paper inverse (`#FBFAF7` canvas, `#0B0B0C` ink). The notch and island are always dark: black at rest, smoked glass below the band when open.

## 3. The mark

Two tall rounded eyes, tilted outward at the top, each with a slanted upper lid. No body, no outline, no second colour. Drawn from parameters, not from a fixed path.

| Parameter | Value | Meaning |
| --- | --- | --- |
| `ratio` | 0.43 | eye width ÷ height |
| `gap` | 0.92 | centre-to-centre distance, in eye heights |
| `tilt` | 3° | each eye leans outward at the top |
| `brow` | 0 | resting lid cut, share of eye height. Zero since 11 November 2026: at rest the eyes are whole |
| `slant` | 30° | the lid descends toward the centre |
| `round` | 1 | 1 is a pill, lower is a rounded rectangle |

- **Small sizes.** Under about 20 pt per eye the mark is drawn 20% heavier, with calmer lids, a smaller gaze range and no motion smear. The view picks this on its own.
- **Lids are gestures, not a resting feature.** The slanted lid no longer sits on the eyes by default; it blurred at small sizes and read as a permanent frown. Working keeps its narrowed look as a state. To try other values: the Lids controls on the brand page, or the tuning panel on the signature page (key T).
- **Agent and name.** Decided 11 November 2026; the name is Oko. The eyes alone are the agent: the notch, the floating capsule, the app icon, the tab icon, onboarding, and any demo where Oko shows or does something. They never carry letters. The wordmark is the name: the same two eyes, parted and widened into the letter o, with a k between them (shown on the brand page). It goes where the product is named: site header and footer, titles, share cards, the installer, the About window, legal pages. It never appears inside the notch, and the wordmark and the eyes never sit side by side. This replaces the earlier "eyes, then the name" lockup.
- **Between them.** The eyes part and widen, the k rises last and leaves first, and one blink marks the change. Use it once per place: first launch, the top of the site. Wordmark geometry: `ratio` 0.74, `gap` 1.9, `tilt` 3°, `round` 1; the k is drawn in `Website/brand/shapes.js`.
- **Hello moment.** The one time Oko introduces itself: dark, closed eyes appear, they open slowly, look left and right, find you, then spell the name, and the line settles under it. Full cut 3.9 s for the top of the site and first launch; short cut 1.4 s (wake, name, settle) for onboarding steps and after an update. Never each time the notch opens. Built on the brand page only (`Website/brand/hello.js` directs the web rig); the app has no hello yet.
- **Small marks.** Notch and no-notch capsule use the small drawing at about 15 pt. The tab icon is the app icon at 16 px. A pasted link (1200 × 630) carries the wordmark, the line and the address on black. The installer window shows the icon, an arrow and the Applications folder, nothing else. Mock-ups on the brand page; no exported files yet.
- **Voice.** The line is "Your Mac, awake." Say what happened; name the thing as the person sees it; "I" only for something Oko did, no pronoun in notch status; one question at a time with the answers as buttons; a failure says what failed and what is still safe; no exclamation marks, emoji or hype. Out loud: one or two sentences, the result and not the steps. "Oko" with a capital in sentences, lowercase only as the drawn wordmark, said "OH-ko", referred to as "it". Examples on the brand page.
- **Never** freeze it as a static logo where it can be alive, recolour it, give it a face or body, or use it as decoration. It is an instrument: it shows state.

## 4. Motion

The eyes are the state interface. They say what is actually happening, taken from the capture and playback owners, not from a label.

| State | App phases | What the eyes do |
| --- | --- | --- |
| Idle | idle, completed, interrupted, waiting | Fierce resting tilt, whole eyes with no lid, slow breath, uneven blinks (2.6–6.2 s), small glances, follows the pointer. Lids only visit, then the eyes open fully again: both lower to focus or one lowers in doubt (0.8–1.5 s, every 4–8 s), and both dip during a glance. |
| Loading | preparing, preparing microphone, transcribing, connecting, preparing speech, stopping | Shrink to dots and trade places once per beat, standing back up into eyes between swaps. |
| Working | working | Narrowed, reading. Every 3.4–5.4 s one short gesture: turn, sweep, think, double-take, type, compare, dive, crunch. The running tool picks it: terminal → type, search → sweep, pointer → dive. |
| Listening | microphone capturing | The voice never stretches these eyes. Either wide and still, or turned to offer an ear, chosen at random each time. Leans in while you talk, nods on your pauses. |
| Speaking | playback | Each syllable is a volume-preserving stretch; the right eye trails by 18 ms. |
| Asking | awaiting input | Upright and open, head tipped like a question. Every 3.4–5.2 s it glances at what it is asking about, then straight back at you. |
| Failing | failed | Flinch, shake, the left eye drops first, a sad droop at 62% brightness, one look back up. Recovers after 4 s. |

Rules:

- States only move spring targets, so any interruption continues from the current pose.
- Lids close faster than they open. Expression changes hide behind a blink.
- Listening and failing are truthful on the first frame: no blink, no waiting.
- Every state change gets a small acknowledging pop.
- Reduce Motion keeps every state readable with no bounce, no blinks and no gestures.

## 5. The island

It follows [the notch contract](../docs/NOTCH_PANEL.md); this section only says how the signature sits on it.

- **Rest:** the bare notch. No mark, no shoulders.
- **Live:** two 24 pt shoulders. Left: the eyes. Right: one fact (real input level, playback, or the current tool).
- **Cue:** wider shoulders, up to 148 pt each. Left: the eyes and the cause in words. Right: context. The eyes take the signal colour (amber: it needs you; red: it failed). No icon or pill sits beside them.
- **Expanded** (150 ms hover dwell, 220 ms exit grace): the conversation and a growing native composer.

The expansion follows four rules:

1. **It shows the conversation, not the current turn.** What it last said stays on screen while you answer it. Newest at the bottom; older messages scroll under a fade, inside a 144–360 pt reader, bounded by the screen. The content width is 448 pt. User/assistant messages have 14 pt between them; a new user turn begins after 26 pt. The reader ends with 24 pt of breathing room above the composer.
2. **It is steady.** A message is the same element, in the same place, at the same size, from the first word you say to the answer under it. Nothing folds, shrinks or re-enters when the state changes. The height may grow at any time; it gives height back only when the pointer has left and no turn is running, and spare room stays below the top-aligned thread. New conversations retain the engaged height with the greeting near the top.
3. **It has a composer.** The field grows from 28 to 132 pt, then scrolls internally, with one primary button with the same meanings as the panel's (nothing, Send, Stop, Steer, Force Stop). Stop lives here, not floating over the answer. The field keeps its 8% ink background on hover and shows no border or ring on focus; the caret is enough.
4. **A slash swaps the thread for the commands, in the room the thread already had.** The notch does not grow. Results keep their usual top-to-bottom order; short lists sit against the composer. Long lists scroll inside an explicitly clipped viewport, including keyboard selection and entrance motion. The notch and panel share the command catalog, caret-token parser and action execution: conversation actions, context, files/images, skills, model/thinking selection and refresh, panel and settings. Commands work at any whitespace-delimited caret token. `/history` and `/model` keep their searchable second level in the same viewport. Type to filter (the command's own word ranks first), arrows and Return to run, Escape to go back. Skills use their own sparkle icon. There are no header or under-answer action buttons.

The reader smoothly follows the moving bottom during streaming; a new delta updates the target without restarting the easing. Any upward movement detaches it. A simple down arrow appears during manual scrolling above the bottom, then fades after 850 ms of stillness. It remains available while hovered; its arrowhead separates from the stem and moves down on hover. Clicking restores following, and manual scrolling cancels that animation. Reduce Motion follows immediately. Vertical gestures over code, tables and equations belong to the conversation, while horizontal gestures remain with the block. Delivered/Ingested badges disappear three seconds after their state changes; Sending remains until acknowledged.

**Text is text.** Every message can be selected and copied. In the notch an answer is only its words: Copy and Speak are the commands `/copy` and `/speak`, acting on the last answer. In the panel each answer keeps Copy and Speak beneath it.

Radii: island and panel 22, cards 12, routine controls 9, composer 17, compact notch 10.

### Every state

One map drives the eyes, the notch and the panel together (`Website/island/scenes.js`). It mirrors the app's phases, cues and requests.

| State | Eyes | Notch, compact | Notch, expanded | Panel |
| --- | --- | --- | --- | --- |
| New conversation | idle | bare | greeting, composer | mark, greeting, empty draft |
| Rest | idle | bare | the conversation so far, composer | the conversation so far |
| Mic opening | loading | eyes + spinner | empty live bubble | composer in voice mode |
| Listening | listening | eyes + input level | words as recognised | words arrive in the draft |
| Sending | loading | eyes + spinner | the request | request, "Working" |
| Working | working | eyes + tool mark | the request | request, "Working · 3s" |
| Using a tool | working + gesture | eyes + the tool's icon, live | request, current tool and target | request, the full list of steps |
| Speaking | speaking | eyes + playback level | answer under the request; the composer's button is Stop | "Worked · 12s", answer, actions shown |
| Done | idle | bare | request, answer | answer; actions on hover |
| Access request | asking | cue, amber: "Access requested" | Allow access to X? Not now / Always / **This chat** | the same card, inline |
| Question | asking | cue, amber: "Input needed" | options, answer field with Send at its right, quiet Skip | the same card, inline |
| New direction | working | eyes + tool mark | both messages, "Updating direction…" | follow-up with Sending / Delivered / Ingested |
| Stopping | loading | eyes + spinner | "Stopping…"; the composer's button is Force Stop | primary button becomes Force Stop |
| Interrupted | idle | cue, neutral: "Interrupted" | partial answer | partial answer, labelled |
| Request failed | failing | cue, red, cause | request, cause in words | "Failed", cause, the right recovery |
| Voice unavailable | failing | cue, red: "Voice unavailable" | cause | notice; typing still works |
| Couldn't speak | failing | cue, red: "Couldn't speak" | answer kept | answer kept, small notice |
| Text answer | idle | cue, neutral: title · "Text answer" | request, answer | hidden (that is why the notch says so) |
| Draft | idle | bare | draft in the notch composer; Send appears | Send appears with the first character |
| Attachments | idle | bare | — | capsules; Send disabled while context prepares |
| Commands | idle | bare | the thread's room becomes the command list | glass menu above the composer |
| Dictating | listening | eyes + input level | words | waveform; writes to the draft, does not send |

Rules that hold across the map:

- **Requests.** Work pauses and the amber stays until you answer; it never times out into a yes. The narrowest grant ("This chat") is the solid button; "Always" is secondary; "Not now" is quiet text. Each choice explains itself on hover. An explicit decision becomes a one-line receipt while that execution remains current. Cancelled, expired or failed grants never show an approval receipt; question receipts do not retain answer contents.
- **One primary button in the composer.** Nothing with an empty draft; Send with a draft; Stop during work; Steer during work with a draft; Force Stop while stopping.
- **Success is silent.** No "Done", no check. The one exception is a typed answer that finished while the panel was hidden.
- **Failure is one red signal** plus the cause in words, with the request and any partial answer kept. An interruption is not a failure and is never red.
- **Same pieces on both surfaces.** The request bubble, tool row, answer and request cards are built once (`Website/island/blocks.js`) and drawn in the notch and the panel.

Not designed yet: Settings (General, Voice, Access, Diagnostics), conversation history, media previews and tool-detail output.

## 6. Type

Decided: **Geist** for everything read, **Geist Mono** for machine facts (commands, paths, labels). Neutral on purpose: the eyes are the only character on the page. Both are open-licence.

Sizes: 12 status and tools, 13 request, 13.5 answer, 19 greeting, 10.5 uppercase mono labels. A message keeps its size from the first spoken word to the sent bubble.

The notch bundles Geist Regular/Medium/Semibold and Geist Mono Regular with their SIL Open Font License in `MVCIslandUI/Resources`. The conversation panel and Settings retain their existing system typography. On the page the fonts load from Google Fonts and should be self-hosted before the site ships.

## 7. Icons

A 16 px grid with rounded 1.5 px outlines. Each icon's acting parts can move independently:

| Icon | Acting part | Its motion |
| --- | --- | --- |
| Pointer | arrow and attached stem | moves down and clicks, then briefly flicks its stem; hover tilts the pointer |
| Terminal | the caret | slides; blinks while a command runs |
| Search | glass reflection and handle | sweeps the lens, then tilts the handle through different angles; hover lifts the handle |
| File | two lines inside a folded page | reads the lines in sequence; hover changes their lengths |
| Tool | open-ended wrench | rocks around its grip; hover lifts it |
| Skill | sparkle | turns slightly on hover |
| Scroll to latest | arrowhead | separates from its stationary stem on hover |
| Lock | the bolt | turns |
| Microphone, speaker | the capsule | swells with level |
| Copy, compose, send | the sheet line, the pen, the shaft | moves the way the action does |
| Settings | the two knobs | slide apart |

Hover poses acknowledge the control; live sequences run while the action is happening in the notch shoulder or current tool row. Pure marks (check, chevron, close) are line only. Twenty-seven icons exist in `Website/island/icons.js`. The revised search, pointer, file, tool, skill and scroll motions live in `Website/island/icon-motion.json`; `scripts/generate-signature-icons.py` emits their native paths, poses and CSS keyframes. The notch uses `SignatureIcon` and `SignatureButtonStyle`. The panel and Settings retain SF Symbols.

Radios and signals use the eye's own shape: a small tilted pill, outlined until chosen, amber when it needs you, red when it failed.

## 8. Feedback

Every control answers: a wash on hover (ink at 8%), a spring back from 90–95% scale on press, a 1.5 px ink focus ring. Solid buttons are ink on black with a soft ring on hover. Controls appear when they are needed (the send button springs in when there is text; variation chips arrive with their state).

## 9. Where it lives

| What | Where |
| --- | --- |
| Token source | `Design/tokens.json` → `python3 scripts/generate-design-tokens.py` |
| Generated | `Packages/MVCIsland/Sources/MVCIslandUI/IslandDesignTokens.swift`, `Design/companion.css`, `Website/signature.css` |
| Eye rig, web (where motion is designed) | `Website/eyes/engine.js` |
| Eye rig, app (a line-for-line port) | `Packages/MVCIsland/Sources/MVCIslandUI/Signature/` |
| Parity guard | `node Website/eyes/export-parity.mjs` regenerates the fixture; `SignatureEyesParityTests` replays it |
| State map, island, panel, requests, icons | `Website/island/` (`scenes.js`, `island.js`, `panel.js`, `blocks.js`, `icons.js`), `Website/signature/styles.css` |
| Native notch thread, commands and height | `Packages/MVCIsland/Sources/MVCIslandUI/Interaction/`, `MVCIslandController.swift` |
| Native shared draft and requests | `Sources/Presentation/CompanionNotchComposer.swift`, `InteractionRequestCard.swift`, `InteractionRequestStore.swift` |
| Native icon artwork guard | `python3 scripts/generate-signature-icons.py --check` (also runs in automated integration) |
| Kit for other platforms | `Design/kit/` (porting guide, neutral fixture, marks, icons); `node scripts/export-signature-kit.mjs --check` guards it, `--bundle <dir>` hands it over |

Change eye behaviour in `engine.js` first, re-export the fixture, then port. The parity test fails if the two drift. To bring the signature to another app or platform, start at [kit/README.md](kit/README.md).

## 10. Open

- **Name in the product.** The name is Oko, but "Companion" is still what the app, the signature page and the permission wording say.
- **App icon.** Five options on the brand page (Eyes, Name, Paper, Notch, Glance); none chosen, no icon file in the project.
- **First run.** Proposed 2026-11-12, as a playable study: `Website/signature/onboarding.html`. It happens in the notch, never in the panel: two of the three permissions are granted in System Settings, which buries a window, and the notch stays above it and can answer the moment the switch is turned on. The story is that Oko wakes up one sense at a time: Think (ChatGPT sign-in), Speak (the voice download, which continues as a line along the bottom lip while the next steps go on), Hear (microphone), See (Screen Recording, including the quit and reopen), Touch (Accessibility), then the two keys with one real question, then "Your Mac, awake." Sign-in is first so a plan that cannot run Oko is found before any permission is asked. Each grant is followed by a small true proof (the words heard, the name of the front window, the selection read), and Oko says "I" only then. Five lids at the foot of the card are the progress: a line is a sense not yet given, an open pill is one given, a ring is one skipped. One sentence, at most one more, answers as buttons. Designed answers exist for: denied, skipped, sign-in closed, plan cannot run, download stopped, quit halfway, Intel Mac, and a Mac without a notch. Not in the app. The 770 MB figure and the "asks again the first time it needs one" promise are not verified.
- **The site.** `Website/index.html` with `Website/site/`. The page is a light desktop and the notch is the only black thing on it: it opens the page as a full black curtain playing the hello moment, shrinks into a notch that stays at the top, acts out three demonstrations on the page's windows, takes the visitor where they ask, and lowers the curtain again at the end, where the eyes spell the name. The demonstrations are simulations and are labelled so. The lab is `Website/signature/`.
- **Notch material.** Decided 2026-11-12. The band that joins the hardware is always solid black, and so is the notch at rest. When the notch opens over content, the part below the band is smoked glass: one blur for the whole shell under a black tint that eases to 55% at the bottom edge. No rim, no sheen, no grain. Inner surfaces are tints, never a second blur. Reduce Transparency and Increase Contrast keep it solid. Tokens: `signature.notch.blur` (25 px) and `signature.notch.depth` (0.55). On the site (`Website/site/site.css`) both are used exactly. In the app (`NotchBody` in the notch kit) the depth is used, but the blur is the system's own (`NSVisualEffectView`, HUD material, dark): macOS has no public way to set a blur radius, and the system material adds its own darkening, so the app will read darker than the site. Built and compiled, not yet seen on a real notch. The floating capsule for Macs without a notch stays solid. Study with controls: `Website/signature/glass.html`.
- **Brand in the app.** The brand page (`Website/brand/`) is a design page. The wordmark, the hello moment, the small marks and the voice wording are not in the app, and no assets are exported.
- **Type beyond the notch.** Apply the bundled typefaces when porting the panel and Settings.
- **Voice light.** Parked; restore from the stash when colour is taken up again.
- **Speaking level.** The app does not expose a playback level, so speaking eyes use the simulated voice. Listening uses the real input level.
- **Panel in the app.** The page's panel layout, typography, icons and inline request styling remain to be ported. The native notch uses the new approval/question styling and the existing shared request owner.
- **Not verified on hardware.** The app changes are built and unit-tested; nobody has looked at them in the running, signed app.
