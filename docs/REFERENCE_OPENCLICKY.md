# Reference: OpenClicky (not the project foundation)

Public source: https://github.com/jasonkneen/openclicky — MIT licensed; preserve applicable attribution if reusing code.

Local clean reference clone: /Users/aryaveer/Projects/openclicky-reference (commit e9eb06a). Keep its Git history independent of our project.

## Why inspect it
OpenClicky is a close existing Mac product: Swift/AppKit/SwiftUI native UI, PTT/STT, TTS providers, screenshot capture, Codex App Server, agent sessions, cursor/visual overlays, child-work pathways, integrations and background computer-use code. Source presence is NOT proof that these features work reliably for ordinary users.

## Architecture clues (September 2026 clone)
- GlobalPushToTalkShortcutMonitor.swift: CGEvent listen-only hotkey monitoring.
- BuddyDictationManager.swift: AVAudioEngine lifecycle and STT.
- CompanionScreenCaptureUtility.swift: ScreenCaptureKit with cached SCShareableContent, window capture.
- CodexProcessManager.swift: subprocess pipes, JSON-RPC initialization, event decoding.
- CodexAgentSession.swift: turn/thread handling and agent events.
- OverlayWindow.swift: non-activating transparent panels, cursor, visual guidance.
- OpenClickyComputerUseRuntime.swift: window-aware computer use, state-token checks, background click endpoint.

## Risk of adopting full repository
One CompanionManager.swift exceeds 16,000 lines; OverlayWindow.swift exceeds 3,200 lines; around 110 Swift files overall. Forking would inherit product assumptions, many voice providers, configuration, entitlements, UX and potential bugs. Start our V0 clean and study/copy only bounded patterns with proper license notice.

## Hands-on evaluation checklist (not yet executed)
1. Separate clean clone prepared. Do NOT include its repository as our app source.
2. Inspect README, signing and Xcode scheme. Avoid unsigned throwaway builds for TCC permission testing.
3. Open Xcode project, select signing team; run under its own app identity without overwriting HeyClicky.
4. Test PTT, screen references across tab/app switching, voice follow-up, simple answer latency, native pointing, agent delegation, restart and agent recovery.
5. Record observed reliability results, timings and screenshots only with explicit control of privacy.
6. Decide whether any isolated implementation/pattern is worth reusing in our own codebase.

## Compared with original public Clicky
Original https://github.com/farzaa/clicky is simpler: voice, screenshots and visual pointing; no full persistent multi-agent product or reliable real UI control in the public release. OpenClicky adds many later features, but independent tests are still required.
