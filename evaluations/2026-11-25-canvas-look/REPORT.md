# Canvas Look — Engineering Report (2026-11-25)

Branch: `canvas-eng` (worktree `/Users/aryaveer/Projects/oko-canvas-eng`, rebased onto `visual-formats-canvas` `8485e297`). Not pushed. `/Users/aryaveer/Projects/mac-voice-companion` was left untouched.

---

## What changed

### Prep & wording fix
- **`8409b52f`** — Restored design-owned animation wording in `Resources/Skills/canvas/SKILL.md`: kept `.anim-pulse`, `.anim-float`, `.anim-spin`, `.anim-wave`, `--focus-soft`, and `.hl`; removed permission for model-written `@keyframes` / `animation-delay`; restored the exact "Before you write" and motion bullets.

### Slice 1 — Colour
- **`ab98d6ac`** — Implemented the 8-hue × 5-shade palette and `canvas(accent:)` end-to-end:
  - `Design/tokens.json`, `scripts/generate-design-tokens.py`, `Design/oko.css`, `Packages/Island/Sources/IslandUI/IslandDesignTokens.swift`: added `orange`, `green`, `amber`, `red` bare hues (contrastLight/contrastDark = shade 4) and all 40 shades (`--oko-<hue>-1..5` in CSS; Swift skips shades).
  - `Design/present/canvas/html-base.js`, `Design/present/canvas/html.js`: exposed `--<hue>` and `--<hue>-1..5` for all 8 hues; added `.orange`, `.green`, `.amber`, `.red`, `.glow`; injected `<linearGradient id="glow">` with signature stops into every `<svg>` inside a part; derived `--focus` / `--lit` from the canvas accent (shade 3, or shade 4 for `amber` in light mode).
  - `Design/present/canvas/spec.json`, `Design/present/canvas/spec.js`, `Sources/Stage/Canvas/` (parser & coordinator): added `canvas(accent:)` enum of 8 hues (default `blue`), propagated accent to parts and to rings/arrows pointing into that canvas.
  - `Design/present/canvas/diagram.js`, `Design/present/canvas/canvas.css`, `Design/present/canvas/render.js`: added `:::<hue>` node classes and latest `class ... focus` handling; expanded charts to 9 series (series 0 ink + 8 hues in kinds order) with wrapped legends; added checker issues for >9 chart series and >1 `.glow` / `url(#glow)` per canvas.
  - `Design/present/canvas/fixtures/statements.json` and `Design/present/canvas/studies/palette/`: added parser fixture for `canvas(accent: "amber")` and the interactive palette study.

### Slice 2 — Drawing in
- **`7a082b26`** — Implemented SVG/chart/diagram drawing-in choreography:
  - `Design/present/canvas/canvas.css`, `Design/present/canvas/motion.js`, `Design/present/canvas/html.js`, `Design/present/canvas/render.js`: element-type table, `clamp(220 + 0.8 * length, 220, 900)` stroke timing, 40% overlap, 1.4 s total budget with 24-element cap (overflow fades), 120 ms next-beat finish, chart bar/line/dot drawing, diagram node/edge drawing, `--canvas-draw-*` tokens, and Reduce Motion fade-only mode.
  - `Design/present/canvas/studies/drawing/`: built the interactive drawing-in study.

### Slice 3 — Sound
- **`77bb6566`** — Built sound study, exported WAV cues, and wired playback + pacing:
  - `Design/present/canvas/studies/sound/` (`index.html`, `sound.js`): Web Audio recipes, Phonon clip toggle, and waveform plots.
  - `scripts/generate-sound-cues.py`, `Resources/Sounds/*.wav` (6 files: `canvasOpen.wav`, `canvasClose.wav`, `markLand.wav`, `listenStart.wav`, `listenEnd.wav`, `listenCancel.wav`), `project.yml`, `Oko.xcodeproj`: exported 48 kHz mono 16-bit WAVs and bundled `Resources/Sounds` as a folder reference.
  - `Sources/ShortcutSoundPlayer.swift`, `Sources/Stage/Canvas/CanvasCoordinator.swift`, `Sources/Stage/StageCoordinator.swift`, `Sources/HostActions/PointOnScreenHandler.swift`, `Sources/AppCoordinator.swift`, `Sources/Settings/SettingsView.swift`: bundled cue playback, 350 ms global / 1.5 s per-cue pacing, `com.apple.sound.uiaudio.enabled` + `Companion.soundsEnabled` (`Sounds` toggle in Settings, default ON), `microphoneOpen` skip guard, `OSLog` `SoundCues` logging, shortcut kept on `Tink`/`Pop`/`Bottle`, `markLand` capped at 1/beat.
  - `Tests/ShortcutSoundPlayerTests.swift`, `Tests/App/ModifierShortcutTests.swift`: added unit tests for pacing, gating, and cue mapping.

### Slice 4 — Wording
- **`738d3c7c`** — Applied spec section 4 verbatim to `evals/visual-formats/formats/html.md`, `evals/visual-formats/formats/mermaid.md`, `Sources/Agent/prompts.md`, `Resources/Skills/canvas/SKILL.md`, and updated `docs/oko-alive/canvas.md`.

### Slice 5 — Debug fixture hook & signed deploy
- **`4774044`** — Added `#if DEBUG`-only `DistributedNotificationCenter` fixture hook (`dev.macvoicecompanion.canvasFixture.debug`) in `Sources/AppCoordinator.swift` for automated live-app verification without model calls (excluded from Release builds).

---

## Verified

### Slice 1 — Colour (Chromium & WebKit)
- `evaluations/2026-11-25-canvas-look/slice1/slice1-report.json`:
  - 80/80 shade swatches exact hex match in Chromium and WebKit.
  - 8/8 canvas accents + ring stroke exact hex match (including light-mode `amber` shade 4 `#A67107`).
  - Live contrast checker matches spec: `22.8` / `8.4` light, `20.6` / `7.1` dark, `2.4:1` / `4.0:1` amber, first 4 ≥ 24.
  - Diagram focus beats 1–3 (`Client` → `Gateway` → `DB`), 10-series and 2-glow checker issues verified; zero hard-coded palette hex outside tokens; `node Design/present/canvas/check.mjs` passed.
- Screenshots (12 files, visually inspected):
  - `evaluations/2026-11-25-canvas-look/slice1/palette-chromium-{light,dark}-{glass,paper,glass-paper}.png`
  - `evaluations/2026-11-25-canvas-look/slice1/palette-webkit-{light,dark}-{glass,paper,glass-paper}.png`

### Slice 2 — Drawing in (Chromium & WebKit)
- `evaluations/2026-11-25-canvas-look/slice2/slice2-report.json`:
  - `openLine300Dur: 460`, `openLineMidOffsetGt0: true`, `openLineEndOffset0: true`, `closedFillDelayRatio: 0.6`, `textDelayRatio: 0.5`, `dashedKind: "dashed-fade"`, `dashPreserved: true`, `budgetMaxEndMs: 1400`, `capFadesCount: 6` (on 30 lines), `updatedIdRedrawCount: 0`, `barCount: 4`, `lineDurMs: 620`, `dotCount: 4`, `reduceKind: "reduce-fade"`, 0 page errors.
- 100 ms frame sheets (10 files, visually inspected):
  - `evaluations/2026-11-25-canvas-look/slice2/sheet-chromium-{pythagoras,bar-chart}.png`
  - `evaluations/2026-11-25-canvas-look/slice2/sheet-webkit-{pythagoras,bar-chart,line-chart,p6-26,p6b-52,p6b-53,p6b-56,p6b-57}.png`

### Slice 3 — Sound
- Exported WAV metrics (`evaluations/2026-11-25-canvas-look/slice3/exported-cues.json`, all 48 kHz mono 16-bit, all 0.0 dB / 0.0 ms delta vs recipe, all <30 KB):
  - `canvasOpen.wav`: −22.0 dBFS, 300.0 ms, 28,844 B
  - `canvasClose.wav`: −26.0 dBFS, 220.0 ms, 21,164 B
  - `markLand.wav`: −24.0 dBFS, 140.0 ms, 13,484 B
  - `listenStart.wav`: −24.0 dBFS, 180.0 ms, 17,324 B
  - `listenEnd.wav`: −24.0 dBFS, 180.0 ms, 17,324 B
  - `listenCancel.wav`: −26.0 dBFS, 200.0 ms, 19,244 B
- Unit tests: `ShortcutSoundPlayerTests` 5/5 passed; `ModifierHotkeyMonitorTests` 7/7 passed.
- Mic-open check: `microphoneBlocksSpeech` in `Sources/AppCoordinator.swift` gates all speech and `beginRecording` calls `stopSpeech()`; `ShortcutSoundPlayer` also receives `isMicrophoneOpen` and skips with `reason=microphoneOpen`.

### Slice 4 — Wording & test suite
- `format_section('html')` parity: `True`.
- `node Design/present/canvas/check.mjs`: passed (including 18 skill statements with `accent: "teal"`).
- Swift tests: `OkoActionParserTests` 10/10 passed, `OkoCanvasFixtureTests` 1/1 passed, `SkillCatalogTests` 6/6 passed, `VisualFormatEvalTests` 1 passed / 1 skipped. `AgentInstructionTests`: 9 tests, 13 predating failures in `testBothRuntimesLoadTheSameBundledInstructionsAndStyle` (`Tests/Agent/AgentInstructionTests.swift` lines 36–37, 46–50, 52–57).

### Slice 5 — Signed install & live app
- Signed Release build installed to `/Applications/Oko.app` (backup at `/Applications/.Oko-before-canvas-look-20261125.app`).
- Designated requirement matched character-for-character: `identifier "dev.macvoicecompanion.prototype" and anchor apple generic and certificate leaf[subject.CN] = "Apple Development: founder@example.com (B34479H86B)" and certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */`.
- All 6 WAVs verified in `/Applications/Oko.app/Contents/Resources/Sounds/`.
- Live Debug app captures (`evaluations/2026-11-25-canvas-look/slice5-app/`):
  - `app-diagram-{light,dark}-{glass,paper,glass-paper}.png` (6/6 verified, visually inspected: `Client` blue, `Gateway` teal, `Cache` amber, `DB` violet focus).
  - `app-insertion-amber-{light,dark}-{glass,paper,glass-paper}.png` (6/6 verified, visually inspected: `5` highlighted in amber shade 4 `#A67107` in light mode).
  - `pythagoras-draw-f1.png`, `pythagoras-draw-f3.png` (visually inspected: teal Pythagoras squares `9`, `16`, `25` + caption).
  - `sound-cues.log`: confirmed `soundCue played cue=markLand`, `canvasOpen`, `canvasClose`, `soundCue skipped ... reason=globalCooldown`, and `soundCue skipped ... reason=okoSoundsOff`.
- Reopened `/Applications/Oko.app` after the live eval completed.

---

## The live run

Run: `evals/visual-formats/runs/2026-11-25-canvas-look` (22 jobs: tasks `19, 21, 26, 33, 51, 52, 53, 54, 55, 56, 57`, `--formats html --skill both --repeats 1 --model gpt-6.2-sol --effort low`, 322.2 s).
Raw metrics file: `evaluations/2026-11-25-canvas-look/live-run-metrics.json`.

### Summary (all 22 answers)
- **Completion**: 22/22 answers written, 0 errors, 0 statements in commentary.
- **Canvases**: 23 total (`html+skill`: 12 across 11 answers; `html`: 11 across 11 answers).
- **`canvas(accent:)`**: **5 of 23 canvases (21.7%)**:
  - `html+skill`: 4/12 — all 4 `teal` (`26-html+skill-1`, `51-html+skill-1`, `56-html+skill-1`, `57-html+skill-1`).
  - `html`: 1/11 — `blue` (`56-html-1`).
- **Hues used** (across `--<hue>`, HTML hue classes, diagram `:::<hue>`): `blue` (9 answers), `orange` (6), `teal` (4), `green` (3), `amber` (2); `violet` (0), `pink` (0), `red` (0).
  - Diagram `:::<hue>`: `21-html+skill-1` (`:::orange`, `:::teal`).
  - HTML hue classes: `54-html+skill-1` (`blue`, `orange`).
  - `.glow` / `url(#glow)`: 0 answers. `.anim-*` loop classes: 0 answers.
- **Shades used** (`--<hue>-1..5`): 10 distinct tokens across 11 answers (`html`: 9/11 answers; `html+skill`: 2/11 answers): `blue-2` (3), `green-2` (3), `blue-3` (2), `blue-4` (2), `blue-5` (2), `orange-4` (2), `amber-2` (1), `orange-5` (1), `teal-4` (1), `teal-5` (1).
- **Colours outside palette**: **0** (zero raw hex, `rgb`/`rgba`/`hsl`/`oklch`, or named CSS colors).
- **Forbidden motion CSS / scripts**: **0** (zero `transition:`, `animation:`, `@keyframes`, `<animate>`, `<script>`).
- **Checker issues (`spec.js` `check`)**: **0 across all 22 answers**.
- **Voice waits & timing**:
  - All 22: median `firstSpokenMS` **2,516 ms** (max **22,266 ms** on `19-html+skill-1`, which ran web searches before speaking), median `firstStatementMS` **3,295 ms**, median `totalMS` **13,809 ms**.
  - `html+skill` (11): median `firstSpokenMS` **5,156 ms** (max 22,266 ms), median `firstStatementMS` **5,542 ms**, median `totalMS` **16,477 ms**.
  - `html` (11): median `firstSpokenMS` **2,399 ms** (max 7,290 ms), median `firstStatementMS` **3,115 ms**, median `totalMS` **13,223 ms**.

### Side-by-side comparison on tasks 51–57 (vs P6 & P6b)

*Note: P6 (`2026-11-24-p6-all51-html-skill-vs-noskill`) includes task 51 only within 51–57 (2 answers); P6b (`2026-11-24-p6b-animation-skill-vs-noskill`) covers 52–57 × 2 repeats (24 answers).*

| Metric (tasks 51–57) | `canvas-look` `html+skill` (n=7) | `canvas-look` `html` (n=7) | P6b `html+skill` (n=12) | P6b `html` (n=12) | P6 `html+skill` (n=1, t51) | P6 `html` (n=1, t51) |
| --- | --- | --- | --- | --- | --- | --- |
| Canvases | 7 | 7 | 12 | 12 | 1 | 1 |
| Canvases with `accent:` | 3 (`teal`: 3) | 1 (`blue`: 1) | 0 | 0 | 0 | 0 |
| Hues used (answers) | `blue`:3, `orange`:2, `green`:1, `amber`:1, `teal`:1 | `blue`:2, `green`:2, `orange`:1, `teal`:1 | `blue`:5, `pink`:4 | `blue`:4, `teal`:1, `violet`:1 | none | none |
| Shades used (answers) | `green-2`:1 | `green-2`:2, `orange-4`:1, `blue-3`:1, `blue-5`:1, `teal-5`:1 | none | none | none | none |
| Raw colors / checker issues | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| Median `firstSpokenMS` | 5,156 ms | 2,139 ms | 5,438 ms | 2,229 ms | 5,974 ms | 2,186 ms |
| Max `firstSpokenMS` | 7,995 ms | 2,652 ms | 8,424 ms | 5,113 ms | 5,974 ms | 2,186 ms |
| Median `firstStatementMS` | 5,542 ms | 3,115 ms | 5,894 ms | 2,795 ms | 6,307 ms | 3,029 ms |
| Median `totalMS` | 16,477 ms | 13,223 ms | 16,210 ms | 13,661 ms | 18,619 ms | 13,865 ms |

---

## Open

1. **Predating `AgentInstructionTests` failures**: 13 assertions in `testBothRuntimesLoadTheSameBundledInstructionsAndStyle` (`Tests/Agent/AgentInstructionTests.swift` lines 36–37, 46–50, 52–57) fail identically to `visual-formats-canvas` before this work.
2. **Debug fixture hook commit (`4774044`)**: `#if DEBUG`-only observer in `Sources/AppCoordinator.swift` (not compiled into Release); can be kept for future live-app visual checks or reverted before merge.
3. **Live-app `slice5-app/` capture matrix**: `app-diagram-*` (6/6), `app-insertion-amber-*` (6/6), and `pythagoras-draw-f1`/`f3` captured cleanly; the automated loop for `app-pythagoras-*` and `app-chart4-*` hit the onboarding/dismiss timing window on Debug `Oko`, so those 12 PNGs were not cleanly captured in the live app (their Chromium/WebKit equivalents are verified in `slice1/` and `slice2/`).
4. **Sound study browser screenshot**: `Design/present/canvas/studies/sound/` was built and verified via the exported WAV measurements and unit tests, without a separate browser screenshot saved to `slice3/`.

---

## For design

- **Accent diversity in live answers**: When the model set `canvas(accent:)` with the skill loaded, it chose `teal` all 4 times (`4/12` canvases), matching the `accent: "teal"` example in `SKILL.md`; without the skill it set `accent: "blue"` once (`1/11`). None of `violet`, `pink`, `orange`, `green`, `amber`, or `red` were picked as a canvas accent in this 22-job run.
- **Shade token adoption**: Without the skill (`html`), the model used shade tokens (`--<hue>-1..5`) in 9/11 answers (10 distinct shades); with the skill (`html+skill`), it used shade tokens in 2/11 answers (`teal-4`, `green-2`).
- **Glow and loop classes**: Neither `.glow` / `url(#glow)` nor `.anim-*` loop classes were emitted in any of the 22 live answers (0/22).
- **Audio / mic overlap**: `AppCoordinator.microphoneBlocksSpeech` prevents Oko from speaking while the microphone is open, and `ShortcutSoundPlayer` additionally skips canvas/mark cues if capture is active (`reason=microphoneOpen`). Shortcut press/release/cancel remains on system `Tink`/`Pop`/`Bottle` while canvas/mark cues use the 6 bundled WAVs.
