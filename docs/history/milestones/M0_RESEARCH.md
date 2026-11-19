# M0 research and prevention checklist — 2026-10-10

This research is scoped to global shortcut registration, focus/click-through overlays, and their failure modes. It is not a general approval of any referenced project's architecture.

## Open-source implementations

1. **KeyboardShortcuts (Sindre Sorhus):** https://github.com/sindresorhus/KeyboardShortcuts — actively maintained, Swift 6 package, Carbon registered hotkeys, key-down and key-up callbacks, user recorder and system-shortcut warnings. We use version 3.1.0. Version 3.1.0 mentions macOS 27 menu/hotkey fixes. https://github.com/sindresorhus/KeyboardShortcuts/releases
2. **HotKey (soffes):** https://github.com/soffes/HotKey — very small Carbon wrapper with down/up handlers; good simpler alternative if third-party recorder proves problematic.
3. **VoiceInk:** https://github.com/Beingpax/VoiceInk — native dictation app with configurable keyboard/mouse PTT; uses KeyboardShortcuts. Its GPLv3 license means read ideas; do not copy source into this project.
4. **OpenClicky:** https://github.com/jasonkneen/openclicky — native floating overlays, global CGEvent tap and many voice pathways, but its own reviews document input and lifecycle hazards. Our project does not fork it.

## Specific external failure reports

- https://github.com/sindresorhus/KeyboardShortcuts/issues/235 — Option+letter registration can be affected by macOS IME and character composition. **Response:** choose Control+Shift+Space by default and allow rebind.
- https://github.com/Beingpax/VoiceInk/issues/735 — reported global shortcuts not triggering on macOS 26 despite permissions. **Response:** do not equate registration with tested delivery; menu displays most recent down/up event and allows rebind.
- https://github.com/Beingpax/VoiceInk/issues/813 — dictation bar missing even though command was invoked. **Response:** keep event ownership and display logic separate; test visible/hidden states.
- https://github.com/jasonkneen/openclicky/issues/32 — duplicate shortcuts, background agents and conflicts when HeyClicky and OpenClicky coexist. **Response:** no launch daemon or fixed ports in M0; user-configurable chord; no silent claim that another app conflict is detectable.
- https://github.com/jasonkneen/openclicky/issues/33 — bundled Codex incorrectly reported missing. **Response:** no Codex/runtime packaging in M0.
- https://github.com/jasonkneen/openclicky/issues/22 and /issues/23 — main agent lifecycle sometimes disagrees with visible status or reports a premature completion. **Response:** generation-guarded UI state reducer with explicit press/release/finish semantics.
- https://github.com/jasonkneen/openclicky/issues/24 — screen context heuristic misses visual referents. **Response:** future scene lease is pinned on hotkey-down, no semantic screen classifier in M0.
- https://github.com/jasonkneen/openclicky/issues/26 — voice stops early despite completion logs. **Response:** speech/audio lifecycle isolated in future milestone, not coupled to overlay.
- https://github.com/jasonkneen/openclicky/pull/18 and https://github.com/jasonkneen/openclicky/blob/main/CODE_REVIEW.md — documented lost hotkey release when event tap times out, Swift state races, background agent UI blocking, excessive always-on hover timers, unsafe computer-use; some were subsequently fixed. **Response:** do not install global CGEvent tap or hover polling. One main-actor interaction owner, explicit safety timeout, no tool control in M0.
- https://github.com/jasonkneen/openclicky/pull/19 — audio-buffer race, retain-cycle and bridge authentication fixes proposed but PR open. **Response:** no bridge, audio buffers or agent daemon in M0.

## Official macOS behavior to preserve

- https://developer.apple.com/documentation/appkit/nswindow/ignoresmouseevents — set **true** for complete click-through on the passive overlay.
- https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded — non-activating panels require careful keyboard-focus behavior. Our passive panel overrides canBecomeKey and canBecomeMain as false.
- https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/canjoinallspaces — overlay may appear across Spaces. Also set fullScreenAuxiliary.

## M0 pill design tokens

| Property | Chosen value | Rationale |
|---|---|---|
| Window | Borderless, non-activating NSPanel, mouse-transparent | Cannot steal focus or intercept clicks |
| Size | 198 × 52 macOS points | Legible but minimal |
| Position | Near pointer at invocation, 18-point separation, 12-point safe screen inset | Avoid obstructing click target or tracking cursor continuously |
| Shape | Full capsule | Quiet familiar HUD surface |
| Surface | Deep charcoal, 97% opaque, narrow light stroke | Legible on varied app backgrounds |
| Title | SF system, 13pt semibold | Compact hierarchy |
| Subtitle | SF system, 10.5pt medium, 59% white | Secondary instruction |
| Gaps | 11pt major, 3pt between text lines, 12pt horizontal inner padding | Dense without visual clutter |
| Indicator | Cool teal 9pt dot inside 30pt faint well | Neutral shortcut indication; no false recording-red |
| Motion | 170ms ease-out for state change; respect Reduce Motion | Avoid spinners and perpetual redraw timers |
| Lifetime | Shown on PTT-down; brief 650ms release acknowledgment, then hidden | Minimize desktop obstruction |

Raycast design reference: https://manual.raycast.com/ai/dictation . The pill has no faux audio waveform until actual mic input arrives; a waveform implying real audio would be misleading.

## Residual risks (not solvable through unit tests alone)

1. macOS may deliver Carbon hotkeys differently under secure input, IMEs, special keyboard layouts or Spaces. Need actual input tests.
2. Shortcuts may be claimed by other apps; the recorder warns about known *system* conflicts but cannot definitively diagnose every third-party conflict.
3. AppKit click-through/focus behavior must be checked while a different app owns keyboard focus, with Finder/Chrome and both light/dark appearances.
4. Launching as a signed app with stable bundle identifier must be verified. M0 intentionally does not ask for Microphone, Accessibility or Screen Recording permissions.
5. Sleeping, logging out or losing key-up should hide the HUD through notification or 20-second fallback.

## Observability

The menu displays the most recently received key-down/up event and provides both a Preview action (does not need hotkey delivery) and a Reset action. If preview works but key-down never arrives, investigate registration/conflict before debugging NSPanel.
