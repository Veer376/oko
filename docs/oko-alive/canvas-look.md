# Canvas look: colour, drawing in, sound

A design spec from 25 November 2026, not built yet. It widens the canvas colours, gives each canvas its own light, draws pictures in as they arrive, and gives Oko a small set of sounds. What the agent writes is in [Canvas](canvas.md); this page is what Oko does with it.

The engineering brief is [canvas-look-engineering-prompt.md](canvas-look-engineering-prompt.md). Design owns the values, timings, sound recipes and wording here. Engineering builds them as written and reports anything that doesn't work under "For design" rather than changing them.

## Why

- **Every answer looks alike.** There are four hues, used in a fixed order (blue, then pink), and the light is always blue.
- **Pictures appear rather than being drawn.** A shape inside an SVG only fades in.
- **Diagrams have no colour at all.** `diagram.js` strips `:::class` and `classDef`, so every node is grey and nothing can be lit as the voice moves.
- **Oko has no sounds of its own.** The only sounds are three macOS system sounds for the shortcut.

## 1. Colour

### Eight hues, five shades each

Blue, violet, pink and teal keep their current values as shade 3. Orange, green, amber and red are new, made to match. Each mode has its own steps; dark mode isn't an automatic flip.

| light | 1 | 2 | 3 (bare name) | 4 | 5 |
| --- | --- | --- | --- | --- | --- |
| `blue` | `#ECF5FE` | `#C9E3FF` | `#1E8FEE` | `#0068B4` | `#01467C` |
| `orange` | `#FEF0E9` | `#FED6C1` | `#DF6E1B` | `#A94E01` | `#773501` |
| `violet` | `#F3F2FE` | `#E0DAFF` | `#6E4FC1` | `#4B2B90` | `#2B0E5E` |
| `green` | `#EAF8EC` | `#C3ECCA` | `#319751` | `#006E30` | `#02481E` |
| `pink` | `#FEEFF5` | `#FED1E3` | `#D65997` | `#A5366F` | `#741F4C` |
| `amber` | `#FCF2E4` | `#FADAAE` | `#D99507` | `#A67107` | `#7A5100` |
| `teal` | `#E4F9F6` | `#BFEAE5` | `#058D85` | `#01635D` | `#013F3B` |
| `red` | `#FEF0EE` | `#FED4CF` | `#D1433F` | `#9E1C1F` | `#6C020A` |

| dark | 1 | 2 | 3 (bare name) | 4 | 5 |
| --- | --- | --- | --- | --- | --- |
| `blue` | `#112438` | `#13385B` | `#2C99F8` | `#75BAFF` | `#AED5FF` |
| `orange` | `#341C0E` | `#54290D` | `#DF7125` | `#F7975F` | `#FEC09D` |
| `violet` | `#231F37` | `#382E5A` | `#7152C4` | `#8C76D8` | `#A699E0` |
| `green` | `#102918` | `#104123` | `#38AD64` | `#6FCA8A` | `#A3E1B3` |
| `pink` | `#331925` | `#53243B` | `#E062A0` | `#F98BBE` | `#FFB9D7` |
| `amber` | `#2E200A` | `#4A3103` | `#BF8307` | `#D9A555` | `#EBC590` |
| `teal` | `#0E2826` | `#0B3F3C` | `#01978F` | `#56B4AC` | `#8ECBC5` |
| `red` | `#361A18` | `#572522` | `#E55551` | `#FD8079` | `#FEB0A9` |

**What each shade is for.** The roles are the same in both modes: 1 is closest to the surface and 5 is farthest from it.

| Shade | Use |
| --- | --- |
| 1 | Behind things: a region, a lane, the background of a group |
| 2 | Soft fills: a chip, a box's background |
| 3 | Marks and lines (the bare name, `--teal` = `--teal-3`) |
| 4 | Borders on light areas, coloured words |
| 5 | The deepest: strong words and outlines |

Amounts go from shade 3 to 5. Shades 1 and 2 are too close to the surface to carry data alone.

**High contrast:** each bare name becomes its shade 4, as Oko's four hues already do (`contrastLight`/`contrastDark` in `Design/tokens.json`).

**Checked by computation, not by eye.** I ran the categorical checker from the chart guidance against the canvas ground (`#FAF9F6` light, `#1A1A1C` dark), using shade 3 in this order:
- **Light:** passes the lightness band, chroma, colourblind separation (worst neighbours ΔE 8.4) and normal vision (worst 22.8).
- **Dark:** passes the band, chroma and normal vision (worst 20.6). Colourblind separation is in the 6–8 floor band for neighbours 5 and 6 (pink and green, ΔE 7.2).
- **The first four (blue, orange, violet, green) are separated by ΔE ≥ 24** in both modes.
- **Light amber is 2.4:1 against the surface.** So amber always comes with words or a label beside it, and it never carries the light (see Accent).

### The order for telling kinds apart

`blue`, `orange`, `violet`, `green`, `pink`, `amber`, `teal`, `red`.

The order comes from a search over every order with blue first and red last. It puts the most distinct colours first, so two or three kinds are always easy to tell apart, also for colourblind readers. Red is last because it reads as "wrong".

### Accent: each canvas has its own colour

`canvas(…, accent: "teal")` picks the canvas's hue. Default `blue`. The accent sets:
- `--focus` (and the `focus` class);
- `--lit` (the halo around the lit thing);
- the lit node in a diagram;
- the default colour of rings and arrows that point into that canvas;
- a soft wash from the top of the canvas, and Oko's eyes in the title bar;
- a chart's first series, with a soft area under a line that stands alone;
- the tint of a lit card.

**`--focus` is the accent's shade 3**, except amber in light mode, which uses shade 4 (`#A67107`, 4:1) so the light stays visible.

A chart's later series take the 8 hues in order; the one that would have matched the accent takes ink. Cards at rest and text stay ink, and the meaning colours (red for down, green for good) are untouched.

Until 2 December 2026 the accent was only the light: charts with one series, the eyes and the ground stayed ink. The first full run of the canvas v2 tasks showed what that cost: the model asked for a colour and nothing on the canvas had it ([canvas v2](canvas-v2.md#the-grey-look-2-dec)).

### Meaning colours don't change

`--success`, `--warning` and `--danger` keep their values and their rule: only with words that say it. They sit close to green-4, amber-4 and red-4, so they belong to the same family.

### Real things

There are no tokens named after objects. The skill tells the model that real things keep their own hue: the sun amber, water blue, leaves green.

### Glow: the one gradient

Oko's signature gradient, the stops in `--canvas-light` (`#FFB07A` → `#FF7CA6` → `#A283FF` → `#6CC4FF`), is available for the one element that is the point:
- **in HTML,** the `glow` class gives a 1.5 px gradient border and a soft wash of the same gradient at 10%;
- **in SVG,** `fill="url(#glow)"` or `stroke="url(#glow)"`. Oko adds the `<linearGradient id="glow">` to every `<svg>` in a part.

At most one per canvas. The checker reports a second one as a layout issue.

### Charts

- Series take ink first, then the hues in the kinds order: 9 series at most, with no repeating.
- More than 9 series is a checker issue that says to fold the rest into "Other".
- The `oko-series-*` classes stop cycling `k % 4`.

### Diagrams

`diagram.js` keeps stripping `style`, `classDef`, `linkStyle` and `%%{init}`, but it now keeps Oko's own class names:
- **`A[Cache]:::teal`, or a `class A,B teal` line, colours a node:** shade 1 fill, shade 3 border, ink text. This works for the 8 hues.
- **A `class A focus` line, in the opening source or a later `add()`, lights that node:** accent border, `--lit` halo. Only the latest `focus` line is lit; earlier lit nodes go back to rest. The model never has to unlight.
- Any other class name is still stripped.

### Where the values live

- **Tokens:** `Design/tokens.json` gains the 4 new bare hues (shade 3) and all 40 shades. It also gains a matching generator change so `Design/oko.css` gets `--oko-<hue>-<n>`. Swift doesn't need the shades; the generator may skip them for Swift.
- **`html-base.js`:** exposes `--<hue>`, `--<hue>-1` … `--<hue>-5`, `--focus` and `--lit` from the accent, and the classes `orange`, `green`, `amber`, `red` and `glow`. The 4 existing hue classes stay.
- **All three canvas styles** (glass, paper, glass-paper) use the same values.

## 2. Drawing in

**The idea:** a picture is drawn in the order it was written, while the sentence is spoken, like a pen. The model writes nothing extra. Oko does it for every new SVG element.

### What happens to each new element

| Element | How it arrives |
| --- | --- |
| A line, polyline or open path with a stroke | Draws from its first point to its last |
| A closed shape with a visible stroke (rect, circle, ellipse, polygon, closed path) | Its outline draws, then its fill fades in, starting when the outline is 60% drawn, over `--canvas-tone` |
| A filled shape with no stroke | Fades in, as today |
| Text | Fades in, starting when the shape before it is 50% drawn |
| A `<g>` | Its children, in order, by these rules |
| A line with an arrowhead (`marker-end`) | The arrowhead appears when the line reaches it |
| A line the model dashed itself (`stroke-dasharray`) | Fades in. The dash can't double as the drawing |
| An HTML element (box, card, pill) | Unchanged: rises and fades in |

### Timing

Each draw lasts `clamp(220 ms + 0.8 ms × length in points, 220 ms, 900 ms)`. A 300-point line takes 460 ms, the current `--canvas-draw`.

The next element starts when the one before it is 40% drawn, so a picture flows rather than ticking.

**Budget:** everything that arrives on one beat finishes within 1.4 s. If it would take longer, the durations and gaps shrink in proportion, down to 160 ms each. Past 24 elements on one beat, the rest fade in together.

**Streaming:** elements draw as they arrive, but never before the one written ahead of them has started, so the drawing order is the writing order. If the next sentence starts while drawing from the previous beat is still queued, the rest finishes at once with a 120 ms fade.

**Elements already drawn:** an element updated by id is not redrawn. Its changes animate as they do today.

New tokens in `canvas.css`, next to `--canvas-draw`:
- `--canvas-draw-min: 220ms`
- `--canvas-draw-max: 900ms`
- `--canvas-draw-overlap: 0.4`
- `--canvas-draw-budget: 1400ms`

**Reduce Motion** sets drawing to 0: everything fades, as today.

### Charts

- Axes, grid lines and the legend fade in at once.
- Bars grow from the baseline, left to right, 40 ms apart, over 380 ms.
- Lines draw left to right, taking at least 500 ms.
- Each dot appears as the line passes it.
- Value labels fade in after their bar or dot.
- Area fills fade in after their line.
- All of this stays within the same 1.4 s budget.

### Diagrams

- Nodes arrive as today.
- Each edge draws from its source to its target once both ends are shown, in the order Mermaid lists them. Its arrowhead appears at the end, and its label fades in after it.
- In a sequence diagram, each message draws from sender to receiver, in order.
- When `add()` grows a diagram, only what's new draws.

## 3. Sound

**Rule: the agent never picks or mentions a sound.** There is no sound function and the prompt doesn't mention sound. Oko plays sounds for moments its engine already knows about.

### The cues

| Cue | When | Wired |
| --- | --- | --- |
| `canvasOpen` | A new canvas appears (not on later parts, not on re-render) | Yes |
| `canvasClose` | The user closes a canvas, or Oko dismisses it | Yes |
| `markLand` | A screen mark (ring, arrow, `point_on_screen`) lands on the user's screen, at most once per beat | Yes |
| `listenStart`, `listenEnd`, `listenCancel` | Possible replacements for the macOS Tink, Pop and Bottle on the shortcut | Audition only; the founder decides after listening |

There's no sound for each step, a result, an error or the end of an answer. A sound per step would tick through every answer.

### Character

Small and warm, like a fingertip on glass: soft tones in one key (E major pentatonic: E, F♯, G♯, B, C♯) with a quick start and a short fade.

Each tone is a sine, with its 2nd harmonic at −14 dB and its 3rd at −22 dB, through a 6 kHz low-pass. Peaks are given in the file's dBFS; the voice peaks near −3 dBFS, so cues sit about 20 dB under it.

| Cue | Recipe | Length | Peak |
| --- | --- | --- | --- |
| `canvasOpen` | E5 (659.3 Hz), then B5 (987.8 Hz) 45 ms later. Each: attack 6 ms, exponential decay τ 90 ms. Plus a breath: noise band-passed at 2.5 kHz (Q 0.8), rising to −30 dB over 80 ms, then fading over 120 ms | 300 ms | −22 dBFS |
| `canvasClose` | B5, then E5 40 ms later; attack 6 ms, τ 70 ms; no breath | 220 ms | −26 dBFS |
| `markLand` | G♯6 (1661 Hz), pitch falling 4% over 30 ms; attack 2 ms, τ 45 ms; a 5 ms noise click at −36 dB | 140 ms | −24 dBFS |
| `listenStart` | Glide E5 → G♯5 over 70 ms; τ 80 ms | 180 ms | −24 dBFS |
| `listenEnd` | Glide G♯5 → E5 over 70 ms; τ 80 ms | 180 ms | −24 dBFS |
| `listenCancel` | B4, then G♯4 50 ms later, through a 2 kHz low-pass; τ 60 ms | 200 ms | −26 dBFS |

### Rules

- **Pacing:** at most one sound every 350 ms, and the same cue within 1.5 s is skipped, so three canvases at once make one sound.
- **Settings:** sounds play only when the macOS setting "Play user interface sound effects" is on, and Oko's own Sounds setting is on (the default).
- **No false interruptions:** a cue must never trigger speech detection. If Oko's microphone is open while it speaks, cues go through the same output path as the voice, so echo cancellation removes them. If that isn't possible, they're skipped while capture is open.
- **Reduce Motion doesn't change sound.**

### Source of truth

The sound study plays each recipe with Web Audio and renders it to a 48 kHz mono file (WAV, or CAF for the app), under 30 KB each, in `Resources/Sounds/`. Native Oko plays those files, so nothing is redesigned in Swift. The existing `ShortcutSoundPlayer` becomes the one cue player, with each cue naming its file and volume.

## 4. Wording

Applied word for word once the engine supports it. The eval's html format and the app prompt must stay identical.

**`evals/visual-formats/formats/html.md`, the HTML line, and the same text in `Sources/Agent/prompts.md`.** Replace:
> kinds `--blue`, `--pink`, `--violet`, `--teal`, meaning

with:
> hues `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`, each with shades from `-1` (softest) to `-5` (strongest), such as `--teal-2`, meaning

**The Parts line, in both.** Replace `` `canvas(id,title,w?,keep?)` `` with:
> `canvas(id,title,w?,keep?,accent?)` (`accent`: the hue Oko lights things with on that canvas, chosen to suit the subject; default `blue`)

**`evals/visual-formats/formats/mermaid.md`, the Diagrams line, and the same text in `Sources/Agent/prompts.md`.** After "skip `style`, `classDef` and `%%{init}`." add:
> Colour a node with a hue (`A[Cache]:::teal`), and light the one the voice is on with a `class A focus` line in a later `add()`.

**`Resources/Skills/canvas/SKILL.md`:**
- **Section 4,** after the bullet that begins "To move things", add:
  > - Oko draws lines and outlines in as they arrive, in the order you write them, and fades fills and words in after their shape. Write a picture in the order it should be drawn: axes before the curve, a shape before its label. A line you dash yourself just fades in.
- **Section 5,** replace the bullet that begins "To tell kinds apart" with:
  > - Pick the canvas `accent` to suit the subject; `--focus` and `--lit` follow it.
  > - To tell kinds apart (two lines, two containers), use the hues in this order: `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`. Skip the canvas's accent: it is the light. Everything else stays ink.
  > - Shades: `-1` behind things (a region, a lane), `-2` soft fills, `-3` (the bare name) marks and lines, `-4` borders and coloured words, `-5` the deepest. For amounts, step from `-3` to `-5`.
  > - Real things keep their own colour: the sun `--amber`, water `--blue`, leaves `--green`.
  > - `glow` (in SVG, `fill` or `stroke` `url(#glow)`) gives Oko's gradient to the one thing that is the point. At most one per canvas.
- **Section 6,** the "Kinds and meaning" bullet becomes:
  > - Hues and meaning: `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`, each with shades `-1` to `-5`, then `--success`, `--warning`, `--danger`, and classes of the same names. On a `card`, `pill` or `box`, the class colours the border and background. On words, it colours the words. In SVG it sets `currentColor`.
- **The first example:** its `canvas()` call becomes `canvas(id: "ins", title: "Inserting in order", accent: "teal")`.

[Canvas](canvas.md)'s "Colours and type in html parts" table is updated to match when this lands.
