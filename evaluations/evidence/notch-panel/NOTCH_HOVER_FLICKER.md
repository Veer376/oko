# Recorded notch hover correction — 23 October 2026

The drawing source matched the original `mvc-island` revision a29b5f6 (working tree clean); the adapted windowing code did not. Physical capture reproduced the reported leftward shift and thin-bar flicker before expansion. Matching static corners/shadows had not verified animated native geometry.

## Cause and correction

`NotchContentView` measured the animated shape's size and immediately resized/recentered `NSPanel`. SwiftUI was animating in a native coordinate space whose origin and bounds changed underneath it. The original used a fixed half-screen backing window with top-centered content.

Restored that fixed backing geometry. An ordinary AppKit root container prevents NSHostingView's changing intrinsic constraints from shrinking the native window later. The visible shape's CGRect is measured separately, converted to screen coordinates including asymmetric offset, and used by the existing host pointer monitor for hover/mouse pass-through. Transparent backing ignores input. Original shape/transition policy, Companion phase mapping and host callbacks remain; service owners and cancellation/generation guards are unchanged.

The first staged fixed-host attempt still installed NSHostingView directly. Native fixture integration caught an AppKit constraint-cycle exception before deployment; the AppKit root container corrected that second ownership path. This failure log remains `/private/tmp/notch-stable-host-integration.log`.

## Evidence

- The new native regression fails on the previous implementation:48 of96 samples change window coordinates, including x482→392 and width316→496 at expansion. [Before geometry](motion-before-geometry.json).
- Final native regression:96 samples retain frame(320,416,640,416), visible center640, safe-area top0. Tests cover transparent input gating, late closing callbacks and cancelled reopening. [After geometry](motion-after-geometry.json).
- The signed correction passed394 app integration tests,11 Python checks,5 dependency tests and12 island core/UI tests. Release and signed Debug builds passed. Designated requirement matched; strict signature verification and installed binary hash matched the candidate. Current hashes, logs and backup path: [motion-acceptance.json](motion-acceptance.json).
- Physical before recording: `/private/tmp/notch-live-hover.mov`; first opening around6.7s shows the detached thin bar and displacement.
- Physical after recording: `/private/tmp/notch-live-after-ready.mov`; initial opening around2.2s remains top-attached and centered. Independent review inspected extracted initial opening frames at60fps and closing at40fps, with no equivalent detached bar or sideways pre-shift. Closing blur/fade remains the original transition; no persistent off-center residual was found.
- A scoped scanline measurement corroborates that first opening: after center799.5px throughout sampled frames, versus652–807.5px before. [Pixel trace](motion-pixel-trace.json). This is a fixed-scene measurement, not a general visual metric.
- Short local playback clips: `/private/tmp/notch-hover-before.mp4` and `/private/tmp/notch-hover-after.mp4`. Desktop recordings remain local and outside the repository; no audio was captured.
- Two earlier after attempts contained only idle; they were not counted as motion passes. The successful after capture began after the user explicitly confirmed readiness.

## Limits

This proves the recorded initial expansion/collapse improvement. Exact click pass-through during transition is not established: SwiftUI's measured CGRect reports target layout, not compositor-time mask bounds. Single-entry stationary native haptic feedback, physical clicks during all animation stages, all approach directions, menu collisions, actual accessibility modes and multiple-display/Spaces behavior remain separate acceptance work. No full hardware or release-readiness claim follows.
