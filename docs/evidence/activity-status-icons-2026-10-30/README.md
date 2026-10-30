# Status ownership and activity glyphs — 30 October 2026

Native fixture order: terminal, search, CUA pointer, generic tool, non-tool work, spinner. PNG/GIF images render the real SwiftUI views at their production size. The GIF is a 24-frame native render sequence, not a signed-app compositor capture. Static fixtures use inactive presentation; OS Reduce Motion itself was not toggled.

Validation:
- Focused final app tests: 50 passed, including recovered/active turns with failed child tools, true failure/interruption, history error placement, duplicate banner suppression, declined tools and CUA identity.
- MVCIsland package: 51 executed, 50 passed, one opt-in compositor skip.
- Automated integration before the final pointer addition: 636 executed, two assertions failed in the one native draft-retention test (unexpected inserted draft text). That unchanged test passed in the final focused rerun. The broad run is not recorded as a pass.
- Final signed Release build passed. The initial gradient-enabled main candidate was installed and launched first, preserving its signing requirement and retaining a rollback app.
- No microphone, real tool execution or physical input acceptance was run for these changes. Animation geometry remains inside the existing 20-point slot; native fixture geometry assertions passed.

Logs: `/private/tmp/companion-status-icon-integration.log`, `/private/tmp/companion-status-icon-focused.log`, `/private/tmp/companion-status-icon-package.log`, `/private/tmp/companion-status-icon-release.log`, `/private/tmp/companion-status-icon-python.log`.

## Preview revision after user review

The earlier 24-frame (1.68-second) unlabelled GIF was insufficient for reviewing randomized pointer variants. It is retained as historical evidence only. `icons-labelled-preview.gif` replaces it for review: 270 native raster captures, shown in six labelled cells at 3× enlargement. Captured frames are displayed at 40 ms each (sampling interval requested 33 ms plus native capture overhead); this is a native-view preview, not a compositor/focus/hardware trial.

The search lens now has explicit shared rim/interior geometry and an interior-clipped reflection band. Inspection confirms center luminance ranges from 18 to 189 on the 8-bit fixture, and representative frames show the diagonal reflection inside the lens. Pointer gestures shuffle in bounded three-gesture blocks so hover, click/ripple and flex all appear instead of permitting indefinitely repeated random picks. Every gesture returns to the origin to preserve continuity. Native fixture capture passed after these refinements. The previous Release binary predates this preview revision; the installed app was not replaced again pending visual review.


Approved rollout: rebuilt refined animations from current main, verified signing/build inputs, installed with rollback copy and relaunched on 30 October 2026. `installation.json` records the exact executable and backup path. This supersedes earlier pending-installation statements above.
