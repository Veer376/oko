# Compact cue motion correction — 29 October 2026

The reported regression was a horizontal burst that appeared and disappeared abruptly, with excessive empty shoulder width for Listening/Speaking.

## Cause and correction

The request-context integration assigned `compactContentVisible` from the presence of a cue. DynamicNotchKit used that flag to insert/remove the compact wing hierarchy, including its insets. This bypassed the existing width animation, even though hover expansion continued to animate. Existing idle windows also mounted their first cue at its final width. Each side reserved 170 points regardless of content.

Compact wing hosts now remain mounted at rest. A single 480 ms animation changes explicit shoulder widths, clipping and insets; cue text keeps the existing delayed fade. Expiry retains the outgoing content until the closing animation hides it. An optional symmetric width supplied by the adapter avoids a second animation driven by measured-layout feedback. Audio cues normally use 84 points per shoulder; longer events fit their content up to 148. The original notch curves, shadow, 400 ms compact/expanded conversion and fixed native backing are retained.

A final outer width constraint includes all safe-area insets, preventing their ideal widths from adding empty idle shoulders. Hidden cue content has no native input or accessibility presence. New/Settings remain expanded-only.

## Evidence method

The final comparison uses a ScreenCaptureKit stream filtered to the fixture's own native window. It captures no desktop content or audio. A neutral backing makes the actual black contour measurable. The test drives the production `NotchSurface`, captures at a requested 60 fps, records presentation timestamps/statuses, and does not call `cacheDisplay` during capture. Existing Screen Recording authorization is checked; the harness never requests a grant.

An earlier run that forced AppKit redraws and an opaque-background stream were exploratory and are superseded by the clean compositor comparison. Target-layout geometry is recorded separately and is not described as compositor geometry.

The deterministic sequence covers Listening entry/exit, error entry/expiry, hover expansion/collapse, repeated input-level updates, cue preemption, rapid reversal and Speaking entry/exit. It opens no microphone, makes no agent/provider request and does not exercise actual global shortcuts.

## Acceptance scope

Final measured results, checks and candidate identity are recorded in `verification.json`. These controlled native fixtures establish rendering behavior; actual signed-app hover/input, live capture/playback, multi-display migration and enabled macOS accessibility preferences remain separate acceptance work.

## Recorded results

- Before: Listening and error entry/exit each deliver one changed compositor frame, jumping between the physical contour and the full burst.
- After: Listening entry has 41 complete frames and 32 distinct contour widths; Listening exit has 39 complete frames. Error entry/expiry, Speaking, cue preemption and rapid reversals also contain intermediate contour widths. No stream capture errors occurred.
- Audio shoulders shrink from 170 to 84 points each. At the sampled 10-point contour row, Listening's settled width changes from 511 to 339 points. Target layout width changes from 524 to 352 points. Idle remains exactly 156 × 28 points on the fixture display.
- Both sides of the first error and a later preempting error remain visible. Semantic cue identity resets only the inner content layout, preventing reused faded text from retaining an invisible layer while preserving the outer wing hosts.
- Compact cue contours stay centered; the original hover morph has at most a quarter-point raster edge difference. The native backing frame has one value throughout the sequence.
- Final MVCIsland package: 23 core + 17 UI tests passed, zero skips. DynamicNotchKit: eight native tests passed, zero skips. Automated app integration: 602 tests passed; Python: 14 passed. The app integration run preceded the final inner cue identity correction; the complete package run and clean compositor sequence include it.
- Final signed Release build succeeds, passes deep strict signature verification and preserves the installed designated requirement. Installation of this correction was separately authorized and completed; installed executable hash matches the signed candidate. The previous app is retained for rollback. See `installation.json`.

Open `before.mp4` and `after.mp4` for real-timestamp playback. `frame-comparison.png` presents matched cue offsets. Sampled PNGs retain the original native pixels; the raw ZIPs retain all complete compositor frames and capture/status metadata. `measure-frames.py` documents the outer-edge measurement.
