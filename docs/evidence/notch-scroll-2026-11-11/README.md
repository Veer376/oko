# Notch scrolling and submission motion — 2026-11-11

## Reproduced mechanisms

1. `IslandReaderScrollView.reflectScrolledClipView` treated every decrease in clip origin as manual scrolling. AppKit constrains that origin before `layout()` observes a larger viewport. The mounted fixture recorded a series of resize adjustments from 1280 to 986 points, each detaching following. The reader could therefore sit at the bottom with following disabled.
2. A new user message did not restore following. Both submitting while reading older content and submitting from the apparently settled bottom failed the native fixture's bottom-position assertion.
3. In the short conversation, new content measured 156 points while the viewport was still 144 points. Following briefly scrolled the old content upward, then viewport expansion returned it. Captures recorded offsets 0, 3.07, 5, 1.5, 0.5, 0. The existing message pixels moved and returned.
4. `scrollWheel` cancelled the return animation for every wheel event, including zero-delta phase-end events. A deterministic test failed after injecting a zero-delta tail during the return animation. The actual button's mouse action worked in the mounted fixture; the user's exact physical trackpad event sequence was not captured.

## Corrections and ownership

The native reader remains the sole scroll owner. It ignores resize-induced origin changes as user intent and computes its bottom target against the controller's retained/destination viewport range. A newly added user-message identity restores following, while response/status updates preserve manual reading. Zero vertical movement cannot cancel a return; momentum from a superseded gesture is ignored while following. A new upward wheel gesture still cancels the owned animation. Conversation replacement and retirement cancel pending animation, measurement and metric-delivery tasks.

The visual test host initially blocked in `ElevenLabsKeychain.readKey` before XCTest could start. A one-second sample of the isolated test process demonstrated the `SecItemCopyMatching` wait. `AppCoordinator` now supplies empty test-only secret storage and isolated preferences to its account in XCTest. Production account storage/signing/permissions are unchanged; opted-in provider tests construct their own accounts.

## Verification

`NativePanelIntegrationTests.testNotchSubmissionAndBottomButtonInMountedReader` uses the actual `IslandDetailCard`, Markdown response renderer, native composer and reader. Mouse and keyboard events are delivered directly to the fixture window, without desktop input synthesis or live inference. It captures 41 native bitmap frames per scenario: short conversation, short conversation retained at full height, full conversation at bottom, reading older messages, and multiline composer. The two short cases compare every existing-message pixel across the captured frames. Long cases assert one-way scrolling and final bottom alignment. A mounted arrow click is followed by a zero-delta wheel tail.

Package coverage includes streaming growth, manual reading, cancellation, code-block wheel routing, stale height observations, conversation reset, Reduce Motion and the new wheel-tail regression.

Pixel comparison excludes the intentionally animated eyes, the new message entrance and the composer. During smooth full-height scrolling, subpixel text rasterization changes are expected; comparisons compensate for measured translation and check text brightness as well as position. Native fixture frames do not establish physical trackpad feel or live-provider acceptance.

### Results

- `swift test --package-path Packages/MVCIsland`: 72 passed, 1 opt-in capture skipped.
- `COMPANION_TEST_DERIVED_DATA=/private/tmp/companion-scroll-tests scripts/test-integration.sh automated`: 664 XCTest cases passed, 3 opt-in speech checks skipped; all 63 Python checks passed. Token/icon generation checks passed. The mounted scrolling fixture passed in 27 seconds.
- Signed Debug build and strict/deep signature verification passed. `git diff --check` passed.

| Mounted scenario | Captured frames | Initial → final offset (points) | Final bottom gap | Reverse scroll steps |
| --- | ---: | ---: | ---: | ---: |
| Short | 41 | 0 → 0 | 0 | 0 |
| Short, retained full height | 41 | 0 → 0 | 0 | 0 |
| Full, already at bottom | 41 | 986 → 1044 | 0 | 0 |
| Full, reading older content | 41 | 60 → 1044 | 0 | 0 |
| Full, multiline composer | 41 | 986 → 1183 | 0 | 0 |

Both short cases had **zero changed pixels** across all 40 post-submission frames in the 833 × 145 pixel region containing the existing messages. [Frame analysis](frame-analysis.json) and the five `*-frames.json` files retain the measurements. [Before/after comparison](comparison.png) shows the old 5-point excursion and the corrected stationary content. The long-chat comparison follows complete text rows by the measured scroll displacement; fractional placement changes antialiasing, so moving text is not claimed to be pixel-identical.

The fixture mounts the production card/renderer/composer in a fixed native window. It does not exercise the DynamicNotchKit outer shell or a real provider. It sends native events to its own window; it does not synthesize desktop input, use microphones/speakers, or change permissions.

### Installation

Installed and relaunched `/Applications/Companion.app` at `2026-11-11T17:39:25Z`. Strict/deep verification passed, and its designated signing requirement matches the previous installed app. The copied debug dylib matches the built product byte-for-byte:

- SHA-256: `3f26b54dade32802bce6ed334891bcefcfbf23ac3c918171daf3440687064d52`
- Debug dylib UUID: `E758699A-3491-3A73-A276-847D231AC45D`
- New process: `19378`; launch ID: `0846F5C2-AABB-469E-BA3E-A040CCA40D82`.
- Fresh main-actor/writer heartbeats, no dropped records or writer errors, idle notch visible through native screenshot inspection.
- Rollback: `build/notch-scroll-20261111T173925Z/Companion.app`; [installation manifest](installation.json).

The diagnostic launcher's image UUID remains unchanged in Debug builds, so the debug-dylib hash/UUID above identifies the changed implementation. The installed runtime includes existing worktree changes; the scrolling corrections were not committed in this turn. Physical trackpad and live-provider acceptance remain unverified.
