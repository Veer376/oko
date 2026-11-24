# Canvas Round 2 — Item 1 (P2 Finish Line: Signed Build, Install & Relaunch)

Date: 2026-11-24
Branch: `canvas-eng`

## Build, Sign, Install & Launch

- **Build:** `OKO_CUA_BUILD_DIR=/Users/aryaveer/Projects/mac-voice-companion/ComputerUse/build/native xcodebuild build -project Oko.xcodeproj -scheme Oko -configuration Debug -destination 'platform=macOS' -derivedDataPath /tmp/oko-canvas-signed-dd` — **BUILD SUCCEEDED** (bundled `CanvasWeb` renderer, native voice workers, JS host, and pinned computer-use driver).
- **Signature verification:** `/usr/bin/codesign --verify --strict --verbose=2 /tmp/oko-canvas-signed-dd/Build/Products/Debug/Oko.app` — `valid on disk`, `satisfies its Designated Requirement` (signed with `Apple Development: founder@example.com (B34479H86B)`).
- **Install & relaunch:** Installed into `/Applications/Oko.app` via `ditto`, verified `/usr/bin/codesign --verify --strict /Applications/Oko.app`, and launched `/Applications/Oko.app` (running as PID `98707`).

## Live Voice Verification Checklist (User Action)

Please try one voice question in Oko that draws a canvas (for example, asking Oko to compare two options or explain a concept with a diagram) and confirm:
1. The canvas sits cleanly beside your active work window without stealing keyboard focus.
2. Parts appear in step with Oko's voice.
3. The canvas fades smoothly after Oko finishes speaking.
4. Clicks beside the canvas reach the app underneath.
