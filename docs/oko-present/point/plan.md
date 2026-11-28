# Oko Present — Point on Screen (`point_on_screen`) Implementation Plan

> **28 Nov 2026: `point_cursor` is the one way to point.** `point_on_screen` and `point` were removed from the prompt, the action list and the code (`PointOnScreenHandler` is gone). `point_cursor(x?,y?,at?,label?)` covers a single target as well as a step in a guide; it is a stage mark, drawn by `StageCoordinator` on the turn's display capture and cleared by the stale watch. What went with the old call: its refusal messages ("The screen changed before pointing") and its one-per-reply limit. The pointer look, the display capture and the checks that `click` and `type_text` use are unchanged. The plan below is kept as the record of how pointing was first built.

The native implementation supersedes the original orb and motion proposal below. Settings → General → Pointing cursor exposes Finish (Plain, Sweep, Full color), Gradient (Daybreak, Glacier, Citrus Tide, Orchid), and Gesture (Double nudge, Glide in, Planted tip). Defaults are Full color, Glacier and Glide in. Every finish shares the 22 pt flat arrow, 3.5 pt corner radius, white hairline and optional smoked text label.

## 1. Objective & Architectural Boundary

Enable Oko to visually point anywhere on the user's active display with Oko's tailless cursor, separate circular animated eye orb, and attached label pill (`Design/cursor/`), **completely decoupled from CUA** (`ComputerUse` / `cua-driver`).

- **Capture**: Full active-display screenshot via ScreenCaptureKit, compressed through the existing 1280px JPEG pipeline (`Sources/Agent/Harness/HarnessScreenshot.swift`, quality `0.8`, max long side `1280px`).
- **Model Interface (New Call-Block Blueprint)**: Bare ```` ```oko ```` fenced block containing typed function-call syntax (`point_on_screen(...)`) — separate from legacy ```` ```oko <kind> <options> ```` blocks (`insert_here`, `open`, `copy_to_clipboard`), which can later migrate onto the same blueprint.
- **Verification**: Strict pre-render display & scene signature verification (`DisplaySignatureVerifier`) + post-render stale-screen dismissal (`ScreenPointerStaleWatch`). No OCR or AX coordinate snapping in v1.
- **Overlay**: Transparent, borderless, non-activating, click-through `NSPanel` pinned to the captured `NSScreen`, rendering the exact `Design/cursor/` geometry, live `SignatureEyesView` orb, and diagonal back-and-forth pointing gesture.

---

## 2. New Call-Block Blueprint (```` ```oko ````)

### 2.1 Syntax & Grammar

Existing host actions use ```` ```oko <kind> <options>\n<body>\n``` ```` (`Sources/AgentBlocks/AgentBlockScanner.swift`).
Notice `AgentBlockScanner` **already** scans a bare ```` ```oko ```` fence into `AgentBlock(kind: "", options: [:], body: <lines>, closed: true)` without modifying CommonMark boundary rules or breaking existing `insert_here` / `open` / `copy_to_clipboard` handlers.

The new **Call-Block Blueprint** claims bare ```` ```oko ```` blocks (`kind == ""`):

````markdown
```oko
point_on_screen(x: 420, y: 310, label: "Enable Screen Access")
```
````

#### Supported v1 call signature
`point_on_screen(x: Int, y: Int, label: String?, id: String?)`

| Parameter | Type | Required | Rules |
| --- | --- | --- | --- |
| `x` | `Int` (or `Double` rounded) | Yes | Normalized `0...1000` across captured display width (`0` = left edge, `1000` = right edge). Reject NaN, infinite, `< 0`, or `> 1000`. |
| `y` | `Int` (or `Double` rounded) | Yes | Normalized `0...1000` across captured display height (`0` = top edge, `1000` = bottom edge). Reject NaN, infinite, `< 0`, or `> 1000`. |
| `label` | `String` | Optional | Quoted string (`"..."`). Single line, trimmed, max 48 chars (truncated with `…` in UI). When omitted/empty, render dart + eye orb without empty pill. |
| `id` | `String` | Optional | Snapshot short-ID echoed from display metadata (first 8 hex chars of `snapshotID`). When present, must match active turn's `DisplaySnapshot`. |

**Why `0...1000` normalized integers (instead of raw pixels or `0.0...1.0` floats)?**
1. Resolution- and Retina-independent (works identically across 1×, 2×, 1440p, 4K, and ultrawide displays even after 1280px JPEG downscaling).
2. Matches the spatial grounding convention frontier vision models are trained on (`0...1000`), avoiding float-formatting variance (`0.42` vs `0.42318`).
3. Trivially testable and human-readable in diagnostics.

### 2.2 Multi-Call & Future Migration Path
- A bare ```` ```oko ```` block parses **one call per non-empty line** (ignoring `//` comments).
- v1 executes at most **1 `point_on_screen` call per turn** (replacing any prior active pointer; multi-step chained pointing can be enabled later by queuing calls).
- Existing `insert_here`, `open`, `copy_to_clipboard` stay untouched on their existing `kind != ""` routes during v1 so nothing regresses; once the Call-Block Blueprint is proven, they can be registered as callable actions on the same `OkoCallDispatcher`.

### 2.3 Strict Parser (`Sources/AgentBlocks/OkoCallParser.swift`)
- Zero `eval`, zero regex hacks: small deterministic recursive-descent / token parser supporting:
  - Identifier: `[a-z][a-z0-9_]*`
  - Named arguments: `name: value` separated by `,` (with optional positional fallback `(x, y, "label")` accepted cleanly for model robustness).
  - Literals: integer/decimal numbers, double-quoted strings with `\"`, `\\`, `\n` escapes, booleans.
- Malformed lines emit a structured diagnostic (`agentBlockRejected`, reason `.malformedCall`) and never trigger an overlay.

---

## 3. Full-Display Capture & Compression (`DisplaySnapshot`)

### 3.1 Target Selection (`Sources/Context/NativeDisplayCapture.swift`)
Add `NativeDisplayCapture.swift` alongside `NativeWindowCapture.swift`:
- **Active display resolution**:
  1. Prefer the `NSScreen` containing the current external frontmost window's center (`SceneTargetTracker` frontmost app window).
  2. Fallback to the `NSScreen` containing `NSEvent.mouseLocation`.
  3. Final fallback to `NSScreen.main`.
- **ScreenCaptureKit capture**:
  - Use `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)`.
  - Match `SCDisplay` by `displayID == CGDirectDisplayID`.
  - Build `SCContentFilter(display: scDisplay, excludingWindows: okoWindows)` where `okoWindows` are all windows owned by `ProcessInfo.processInfo.processIdentifier` (so Oko's notch, panel, and pointer overlay never appear in the screenshot).
  - Configure `SCStreamConfiguration`: `showsCursor = true`, `scalesToFit = false`, native display pixel dimensions capped at `4096px`.
  - Encode PNG → pass directly through existing `HarnessScreenshot.encode(_:)` (`≤1280px` long side, JPEG quality `0.8`) so token budget matches our already-validated screenshot compression.

### 3.2 Immutable `DisplaySnapshot` & Signature Struct
```swift
struct DisplaySignature: Codable, Equatable, Sendable {
    let displayID: UInt32              // CGDirectDisplayID
    let displayBoundsCG: CGRect        // Quartz global points, top-left origin
    let displayFrameAppKit: CGRect     // NSScreen.frame, bottom-left origin
    let backingScaleFactor: CGFloat    // 1.0 or 2.0
    let frontmostPID: Int32?
    let frontmostBundleID: String?
    let frontmostWindowID: UInt32?
    let frontmostWindowBounds: CGRect?
    let activeSpaceHash: Int?          // Optional workspace/space check
}

struct DisplaySnapshot: Codable, Equatable, Sendable {
    let id: UUID
    let shortID: String                // First 8 hex chars of id
    let submissionID: AgentSubmissionIdentity?
    let invokedAt: Date
    let capturedAt: Date
    let signature: DisplaySignature
    let encodedWidth: Int              // <= 1280
    let encodedHeight: Int             // <= 1280
    let imagePath: String
}
```

### 3.3 Metadata Sent to Model
Attach a compact JSON metadata block immediately before the JPEG image:
```json
{
  "kind": "display_scene",
  "snapshotID": "a1b2c3d4",
  "coordinateSpace": "normalized 0..1000, top-left origin (0,0) to bottom-right (1000,1000)",
  "displayWidthPoints": 1512,
  "displayHeightPoints": 982,
  "encodedWidth": 1280,
  "encodedHeight": 831,
  "frontmostApp": "System Settings"
}
```

---

## 4. Exact Verification Contract (What We Verify Before & After Pointing)

### 4.1 Pre-Render Signature Verification (`DisplaySignatureVerifier`)
Before placing any pointer on screen, `PointOnScreenHandler` runs **five deterministic checks**:

1. **Turn Ownership & Replay Guard**:
   - Block must belong to the currently active `AgentSubmissionIdentity` and `turnID` (`AgentBlockEvent.stage == .finished`, `block.closed == true`).
   - Never fire on restored history, cancelled turns, or superseded turns.
2. **Snapshot Match**:
   - The turn must hold a valid `DisplaySnapshot`.
   - If the call included `id:`, it must equal `snapshot.shortID` (mismatch → reject `.snapshotMismatch`).
3. **Coordinate Bounds**:
   - `0 <= x <= 1000` and `0 <= y <= 1000`, finite numbers. Out-of-range → reject `.invalidCoordinates`.
4. **Display Topology Signature (Hard Guard)**:
   - Verify `snapshot.signature.displayID` is still an active online `NSScreen`.
   - Verify current `CGDisplayBounds(displayID) == snapshot.signature.displayBoundsCG` (within `1.0pt` tolerance) and `backingScaleFactor == snapshot.signature.backingScaleFactor`.
   - If the monitor was unplugged, rearranged, or resolution-changed → reject `.displayChanged`.
5. **Scene / Focus Signature (Staleness Guard)**:
   - Check current external frontmost app (`SceneTargetTracker`) against `snapshot.signature.frontmostPID` / `frontmostBundleID`.
   - If `frontmostWindowID` was recorded, verify via `NativeWindowCapture.exactWindow(id)` that the window still exists and its bounds have not moved/resized by more than `8pt` (and user did not switch to a different app or Space).
   - If the user switched apps, switched Spaces, or moved/closed the active window while the model was thinking → reject `.staleScene` (log cleanly to diagnostics/ledger; never point at stale empty space).
   - *Exception*: If the target lies in the menu bar (`localY <= 32pt`), allow pointing even if a background window moved.

### 4.2 Exact Coordinate Transform (`DisplayCoordinateMapper`)
Pure, unit-tested math with zero AppKit side effects:
```swift
// 1. Normalized (0..1000) -> local display points (top-left origin)
let localX = (Double(x) / 1000.0) * snapshot.signature.displayBoundsCG.width
let localY = (Double(y) / 1000.0) * snapshot.signature.displayBoundsCG.height

// 2. Global Quartz point (top-left origin, handles negative multi-monitor origins)
let quartzPoint = CGPoint(
    x: snapshot.signature.displayBoundsCG.minX + localX,
    y: snapshot.signature.displayBoundsCG.minY + localY
)

// 3. Local overlay NSView point (top-left SwiftUI space inside NSPanel pinned to displayFrameAppKit)
let overlayPoint = CGPoint(x: localX, y: localY)

// 4. Global AppKit screen point (bottom-left origin)
let appKitPoint = CGPoint(
    x: snapshot.signature.displayFrameAppKit.minX + localX,
    y: snapshot.signature.displayFrameAppKit.maxY - localY
)
```
Pinning the overlay `NSPanel` frame to `snapshot.signature.displayFrameAppKit` and using a top-left SwiftUI coordinate space inside the panel keeps multi-monitor negative X/Y and 1×/2× Retina math immune to Y-flip bugs.

### 4.3 Post-Render Stale-Screen Watcher (`ScreenPointerStaleWatch`)
Once the pointer is visible, immediately fade/dismiss (`190ms`) on any of:
- Global mouse down (`leftMouseDown`, `rightMouseDown`, `otherMouseDown`) via `NSEvent.addGlobalMonitorForEvents`.
- Accumulated scroll delta `abs(scrollingDeltaX) + abs(scrollingDeltaY) >= 24.0` (multiplying non-precise wheel deltas by `12.0`).
- `NSWorkspace.didActivateApplicationNotification` (external app switch).
- `NSWorkspace.activeSpaceDidChangeNotification` (Space/fullscreen switch).
- `NSApplication.didChangeScreenParametersNotification` (monitor change).
- New Oko voice/text turn start or explicit Cancel/Stop.
- Auto-dismiss timeout (`6.0s` default, configurable).

---

## 5. Native Overlay & Visual Fidelity (`Sources/Present/Point/`)

Port the exact verified design from `Design/cursor/`:

1. **`ScreenPointerPanel` (`NSPanel` subclass)**:
   - `styleMask = [.borderless, .nonactivatingPanel]`
   - `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`
   - `ignoresMouseEvents = true`, `level = .screenSaver` (or `.floating + 2`)
   - `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]`
   - `frame = snapshot.signature.displayFrameAppKit`
2. **`TaillessDartShape` (`Shape` / `CGPath`)**:
   - Exact `Sculpted Dart` C1-continuous smooth inner-fillet path from `Design/cursor/study.js` (`22×22pt`, exact tip hotspot at `(0, 0)`).
   - Obsidian gradient fill (`#222226 → #09090B`), `1.4pt` `#F4F3EE` alabaster stroke, dual soft drop shadow.
3. **`PointerCompanionView` (Separate Circular Eye Orb + Label Pill)**:
   - `28×28pt` circular obsidian orb (`#0B0B0C` @ 92%, `1pt` `#F4F3EE` @ 16% rim) hosting Oko's real `SignatureEyesView` (`Packages/Island/Sources/IslandUI/Signature/SignatureEyes.swift`) in `micro` mode.
   - `6pt` gap → clean text-only pill (`height: 28pt`, `padding: 0 11pt`, `Geist` 12.5pt medium `#F4F3EE`, max width `230pt`).
   - Quadrant-aware clamping (`BR` default → flips to `BL`, `TR`, `TL` near display edges; reverses HStack order on `BL`/`TL` so the eye orb always stays closest to the dart tip).
4. **Motion Choreography**:
   - **Flight**: Quadratic-Bézier arc from notch/previous pointer to target (`195–400ms`, ease-out quint, velocity-coupled tilt `±6°`).
   - **Instant Pointing Gesture**: Zero click squish, zero click ripple — immediately runs `340ms` double back-and-forth diagonal jab along the 45° axis (`+6.2pt → 0 → +3.8pt → 0`).
   - **Idle Pointing**: Gentle rhythmic diagonal back-and-forth pulse (`1.28s` loop) on the dart body while the eye orb and label pill stay steady.
   - **Reduced Motion**: Respects `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` (instant fade-in at `(x, y)`, no flight arc or idle loop).

---

## 6. Prompt & Wiring Changes

- **`Sources/Agent/prompts.md`**:
  - Add a focused section **"Pointing on the user's screen"** advertising the new bare ```` ```oko ```` Call-Block Blueprint when `point_on_screen` is enabled in runtime context:
    ````markdown
    ```oko
    point_on_screen(x: 420, y: 310, label: "Enable Screen Access")
    ```
    ````
  - Instruct: use normalized `0...1000` coordinates on the full-display screenshot (`0,0` top-left, `1000,1000` bottom-right), keep `label` short (2–5 words), omit the block if no display screenshot is attached or the target isn't visible.
- **`Sources/HostActions/HostActionKind.swift`**:
  - Add `case pointOnScreen = "point_on_screen"` (or separate `OkoCallActionKind` so legacy block kinds stay cleanly isolated during v1).
- **`Sources/AgentBlocks/AgentBlockRouter.swift`**:
  - Register `OkoCallBlockHandler` for `kind == ""` which parses calls via `OkoCallParser` and dispatches `point_on_screen` to `PointOnScreenHandler`.
- **Feature flag / toggle**:
  - Gate full-display capture + `point_on_screen` behind a clean setting (`ScreenPointerSettings` / toggle in Settings) during initial testing so existing window-only capture behavior can be compared A/B.

---

## 7. File Map & Phased Slices

### Slice 1 — Call-Block Parser & Coordinate/Signature Core (Pure Logic, 100% Unit-Tested)
- `Sources/AgentBlocks/OkoCallParser.swift` — Parses bare ```` ```oko ```` call blocks into typed `[OkoCall]`.
- `Sources/Present/Point/DisplaySnapshot.swift` — `DisplaySignature`, `DisplaySnapshot`, `DisplayCoordinateMapper`, `DisplaySignatureVerifier`.
- `Tests/AgentBlocks/OkoCallParserTests.swift` — Valid calls, quoted escapes, whitespace, multiple lines, out-of-range/malformed rejection, non-interference with legacy `insert_here`/`open`/`copy_to_clipboard`.
- `Tests/Present/DisplayCoordinateMapperTests.swift` — 1×/2× Retina, negative secondary monitor origins, corner clamping (`BR`/`BL`/`TR`/`TL`), and signature mismatch rejections (`displayChanged`, `staleScene`, `snapshotMismatch`, `invalidCoordinates`).

### Slice 2 — Full-Display Capture & Harness Integration
- `Sources/Context/NativeDisplayCapture.swift` — Active display selection + `SCContentFilter(display:excludingWindows:)` + `HarnessScreenshot.encode(_:)` reuse (1280px JPEG).
- Wire `DisplaySnapshot` into `InvocationContextLease` / `HarnessTurnInput` and attach `display_scene` metadata when pointing mode is enabled.
- `Tests/Present/DisplayCaptureTests.swift` — Verifies Oko window exclusion, 1280px JPEG output dimensions, and metadata serialization.

### Slice 3 — Native Pointer Overlay & Stale-Screen Watch
- `Sources/Present/Point/ScreenPointerOverlayController.swift` — `ScreenPointerPanel`, `TaillessDartShape`, `PointerCompanionView` (with `SignatureEyesView`), arc flight + instant diagonal pointing gesture + reduced motion.
- `Sources/Present/Point/ScreenPointerStaleWatch.swift` — Click, scroll (`>=24`), app switch, Space change, display change, and timeout dismissal.
- `Sources/Present/Point/PointOnScreenHandler.swift` — `AgentBlockHandler` glue connecting `OkoCallBlockHandler` → `DisplaySignatureVerifier` → `ScreenPointerOverlayController` + `HostActionLedger` / `DiagnosticStore` events.
- `Tests/Present/PointOnScreenHandlerTests.swift` — Verifies turn ownership, single-fire per turn, stale dismissal, and cancellation cleanup.

### Slice 4 — Prompt Wiring & Live Accuracy Verification
- Update `Sources/Agent/prompts.md` and runtime context advertisement.
- Run `./scripts/test-integration.sh automated` + `./scripts/test-p0-p4-source.sh`.
- Manual 20-target accuracy benchmark across Dark/Light apps, menu bar, Dock, small icons, and secondary monitor to measure raw vision accuracy before deciding if v2 needs any local AX/OCR refinement.

---

## 8. Open Decisions to Confirm Before Slice 1

1. **Coordinate range**: `0...1000` integers (recommended) vs `0.0...1.0` floats?
2. **Capture scope during v1 test**: Replace window screenshot with full-display 1280px JPEG when pointing is enabled, or gate behind a quick Settings toggle for A/B comparison?
3. **Stale window policy**: Strict (refuse to point if frontmost window moved/switched since capture) vs lenient (only refuse on app/Space/display change)?
