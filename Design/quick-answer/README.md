# Quick Answer (`Design/quick-answer/`)

Interactive study for Oko's compact answer pill (`IslandAnswerDrop`).

## Concept: Liquid Detach + Squeeze-In Swallow

- **Top band stays compact:** The hardware notch stays at its tight live width (`262 pt`) so Oko's eyes and trailing icon remain visually anchored beside the camera rather than stretched across an empty black header.
- **Open (Drop & Pinch-Off):** An ink droplet swells from the bottom center of the notch, pulls a transient metaball bridge, and snaps free with a subtle upward recoil on the notch.
- **Settled (Pure Geometric Pill):** Once pinched off, the metaball blur relaxes to `0` so the floating pill sits `10 pt` below the notch with **100% straight top and bottom edges** (zero upward bump), a `0.75 px` top warm-ink specular rim, and a soft right-edge gradient mask instead of `…`.
- **Close (Squeeze-In Swallow):** Text fades out, the pill squeezes inward horizontally (elongating slightly to conserve volume), engages the metaball field just before contact, kisses the notch lip, and gets absorbed straight up with a subtle shoulder swell.

## Native SwiftUI Port Target

- `Packages/Island/Sources/IslandUI/Notch/IslandAnswerDrop.swift`
- `Packages/Island/Sources/IslandUI/Notch/NotchSurface.swift`
- Native metaball rendering maps directly to SwiftUI `Canvas` with `.addFilter(.alphaThreshold(min: 0.5, color: .black))` and `.addFilter(.blur(radius: blurRadius))`, relaxing `blurRadius` to `0` on settle.
