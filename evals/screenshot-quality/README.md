# Screenshot quality: 80 against 60

This is the record of 28 November 2026. The question goes on, with real screens, sizes and formats, in the [screenshot size benchmark](../../docs/oko-harness/benchmark/screenshot-size/README.md).

**Question.** Oko sends every voice request with a picture of the window: a JPEG, 1280 pixels on its long side, at quality 80 (about 315 KB as sent on real screens). At quality 60 the same picture is about a quarter smaller. Does the model still read small text and point at the right place?

**Why it matters.** On this Mac the wait before the model starts grew by 374 to 559 ms per megabyte sent ([REQUEST_PLAN.md](../../docs/oko-harness/REQUEST_PLAN.md)). A quarter off 315 KB is about 30 to 45 ms per request. That is the whole prize, so any loss in reading or pointing is not worth it.

## What is compared

One thing changes: the JPEG quality, 0.8 or 0.6. Size (1280 on the long side), prompt, model, effort and questions are the same. Each question is asked at both qualities back to back, then the whole set is asked again.

```
made-up screen (2560 × 1664)
     │  Oko's own path: HarnessTurnInput.prepare(screenshotQuality: 0.8 | 0.6)
     ▼
shared prompt + skill catalog + [question, window context, 1280 × 832 JPEG] ──► model
     │
     ├─ reading question ──► does the answer hold the value on the screen?
     └─ pointing question ─► does the first point_cursor land on the target (16 px of slack)?
```

## Screens and questions

Eight screens drawn by the test, two of each kind, with fixed made-up values. Three questions each: two reading, one pointing. 24 questions × 2 qualities × 2 rounds = 96 requests.

| Screen | What makes it hard | Reading | Pointing |
|---|---|---|---|
| Ledger | 18 rows of 11-point look-alike numbers | one invoice's amount; which invoice is overdue | that row's amount cell |
| Editor | 12-point monospace on dark; a tag made of `O0Il1B8S5Z2G6` | `timeoutMs`; the tag, exactly | the `retryLimit` line |
| Settings | 9-point grey text on light grey | version; last-synced time | one sidebar item |
| Toolbar | ten small buttons with 9-point labels; 9-point light grey update times | one card's "Updated N min ago"; the third button's name | one button |

## Running it

Oko must be quit first; the run uses Oko's own sign-in.

```bash
python3 scripts/test-harness-commands.py --live --suite screenshot-quality --output evals/screenshot-quality/runs/<date>
```

Each run folder holds `results.json`, `sheet.md` (every answer, grouped by question, for reading by hand) and `screens/` (the PNG drawn and the two JPEGs the model was sent). Defaults: `gpt-6.2-sol` at low effort, two rounds. The ticks in the sheet are the runner's own check and are there to find rows worth reading, not to replace reading them.

To look at the screens without the model: `TEST_RUNNER_OKO_SCREENSHOT_QUALITY_PREVIEW=<folder> xcodebuild test … -only-testing:OkoTests/ScreenshotQualityEvalTests`.

## Predictions, written before the first run (28 Nov 2026)

- Reading: the same at both qualities, within one answer out of 32 each. If anything breaks first it is the look-alike tag or the 9-point light grey times.
- Pointing: the same at both. Pointing depends on layout, which quality 60 does not disturb.
- First word: no difference that stands out from run-to-run spread. The made-up screens are 60 to 120 KB as files, well under a real one, so the upload saving here is smaller than in real use.

## What a result means

- **These screens are flatter than real ones.** Solid backgrounds compress cleanly; a real window with photos, gradients and translucency is three or four times the bytes and takes more damage at the same quality. So a pass here says quality 60 is not obviously harmful. It does not say it is safe on real screens.
- **A loss at 60 that 80 does not have, in both rounds, settles it:** stay at 80.
- **No loss:** the next check is the same questions asked over a few real captures chosen by Aryaveer, before the app's setting changes.

## Run of 28 Nov 2026

[runs/2026-11-28](runs/2026-11-28/sheet.md): `gpt-6.2-sol`, low effort, all 96 requests answered, no errors. Every answer was read by hand.

| | Quality 80 | Quality 60 |
|---|---|---|
| Reading right, by hand | 30 of 32 | 32 of 32 |
| Pointing right | 16 of 16 | 16 of 16 |
| Picture, as a file | 68 KB | 52 KB (23% smaller) |
| First word, median | 1,905 ms | 1,892 ms |

- **The runner's ticks undercount reading by 4.** "Last synced 13:57" was answered "Today at 1:57 p.m." at both qualities in both rounds. That is right; the runner looks for "13:57". The table counts it as right.
- **The one real miss was at quality 80.** The tag `II5I-IBlS` was read as `II5I-IB1S` (a lower-case L read as a one) both times at 80, and read correctly both times at 60. One character on one screen is not evidence that 60 reads better. It is evidence that 60 did not read worse here.
- **Pointing landed on the target every time**, at nearly the same coordinates at both qualities.
- **No speed difference showed.** 13 ms is inside the spread between runs, and these pictures are small.

Against the predictions: reading and pointing held, as predicted. The guess that the look-alike tag would break first at 60 was wrong; it broke at 80.

## Decision

None yet. The app sends quality 80. This run found no loss at 60 on made-up screens. The step before changing the setting is the same kind of question over a few real captures chosen by Aryaveer, since real windows take more damage from compression than these.
