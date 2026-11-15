# Listening, in color

Start the [Design preview](../../README.md) and open [`/icons/listen/`](./index.html). Quiet, Soft voice, and Speaking are fixed input snapshots. Play phrase drives all four styles from the same 6.25-second synthetic input, with an opening pause, softer syllables, a gap, and stronger syllables before settling. The preview does not use the microphone. Reduce Motion uses stable poses for each phase. The selected style is shown enlarged, in the 16 × 18 pt notch glyph slot, and in the 46 × 22 pt composer slot.

**Selected for Oko: Citrus Tide.** Lemon, lime, mint, and lagoon sit at the centers of the four capsules. The horizontal sweep stays visible at the 3 pt quiet height; a lighter tip and deeper base follow each capsule as it grows. The cream composer uses deeper stops for contrast. The alternatives compare Daybreak’s warm sweep, Glacier’s center crest, and Orchid’s thicker three-bar silhouette.

## Native plan

Start with the same Citrus Tide glyph for quiet Listening and animated Speaking. The browser phrase is a simulation; microphone-driven motion is a follow-up.

For that follow-up:

1. `AudioSampleWorker` already computes RMS on its serial conversion queue. Today it attaches the latest chunk’s raw RMS to a PCM event about every 200 ms. Emit a separate, latest-only display meter sample at roughly 30–50 ms intervals, as converted buffers arrive. Leave PCM cadence, transcription, and the audio tap unchanged. Honor the existing recording and worker generation fences. Update the meter leaf rather than refreshing the full conversation at the display rate.
2. Convert RMS to dBFS; give room noise a dead zone and use a quick attack and short release. Start around −48 to −14 dBFS, 30 ms attack, and 95 ms release, then tune on built-in and Bluetooth input. This is a level meter; loud background sounds can move it. Clear history on start, stop, cancellation, route recovery, or missing samples so a stale level cannot lift a new capture.
3. Mask a horizontal SwiftUI `LinearGradient` to the capsules, with each main color stop at a capsule center. Fit the vertical shading to each capsule’s current height. Notch and composer share the listening renderer with separate contrast palettes. Keep the notch’s fixed glyph slot and symmetric shoulders. Replace only the panel’s listening sine loop and keep playback and the transcribing indicator separate. Respect Reduce Motion with discrete changes instead of interpolation.

Verify silence, quiet and emphatic speech, pauses, release and cancellation, and route changes with synthetic levels first. Then check responsiveness and contrast on a signed build with real inputs when authorized. This folder is a design study; no native behavior is changed.
