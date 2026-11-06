# Compact live activity — 29 October 2026

A transient notification and ongoing activity have separate lifetimes and share one pair of shoulders. The current application snapshot owns activity; only notifications have expiry timers.

- Company mark on the left; one status glyph on the right. Live content width is fixed at 24 points per shoulder plus the existing shell insets.
- Active tools replace the glyph without generating notifications or changing shell width. New glyphs move right to left over 180 ms inside a clipped 20-point box. Cancellable 70 ms coalescing retains the latest rapid change; repeated instances of the same symbol do not replay a slide.
- Working uses a restrained spinner. Terminal work uses a lightweight cursor blink. Both are active-only. No Thinking state is shown.
- Actual capture/playback use signal bars. Internal finalization has no visible state. Audio uses its actual snapshot directly, outside tool replacement transitions. Neither Listening nor Speaking emits an arrival burst. Persistent glyphs reveal only through the shell width clip; the delayed text fade is reserved for transient cues, avoiding retained animation layers disappearing after idle gaps.
- Access/input arrival announces once, then remains compact and amber until the canonical request clears. Attention bypasses the coalescing delay and does not blink. Existing request capabilities/decisions are unchanged.
- Priority is actual capture, stopping, pending input, playback, current tool, generic work. A notification temporarily takes the same slots; expiry restores the latest activity. Idle has no shoulders.
- Reduce Motion disables custom transitions and periodic icon animation. The reader, original shell curves/shadow, fixed native backing and hover timings retain their existing owners.

The fixture captures only its own native window using ScreenCaptureKit and an existing grant, with no microphone/audio/provider calls. It exercises tool swaps, rapid replacements, access announcement/persistence/resolution, error restoration to the latest tool, capture, finalization, speaking, hover and teardown. Target-layout assertions and actual compositor pixels prove different things and are retained separately.

Verification results, exact source/candidate identity and rollout status are recorded in `verification.json`. Real signed-app shortcuts/audio, display migration and enabled macOS accessibility preferences remain separate hardware acceptance.

## Completed verification and rollout

Final 24-point shoulders reduce the fixture's settled target width from 248 to 232 points. Native package verification passed 28 core and 21 UI tests with no skips. Real compositor frames retain both brand and status through tools, access, actual-audio fixtures and three repeated idle/audio/work cycles. The full app suite executed 652 tests with 13 opt-in skips and no failures; 14 Python tests passed. An earlier automated run hit three unchanged assertions in the existing focus/draft fixture; the full suite passed them unchanged. The final container/fade/width refinements are covered by the package and compositor runs.

Implementation commit `6cebb98` was fast-forward merged into main. The signed Release candidate was rebuilt from that main checkout and installed at `/Applications/Companion.app`; the previous bundle is retained for rollback. The user confirmed no unsent draft. Signature, unchanged designated requirement, main/worktree source equality, installed hash and one running process were verified. See `installation.json` for the exact main-built binary hash and rollback path. Installed-app live hardware acceptance remains pending.
