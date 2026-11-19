# Companion pill integration in main

The approved four-state animation engine is adapted from feature/companion-pill-ui
into the current Mac Voice Companion app while preserving the newer cursor-follow
and shortcut work. The original static 56×30 charcoal capsule and teal activity
indicator are retained as the live visual base; the shared eye geometry and red
Signal Break error motion are now applied to it.

## Modules

- Sources/CompanionPill/PillMotionDirector.swift: phase, independent visual
  channels, numeric interpolation, interruption-safe target retiming, eyes.
- Sources/CompanionPill/CompanionLivePresentation.swift: maps real events to
  animation without restarting SwiftUI views on each transcript/token.
- Sources/CompanionPill/PillLiquidBridge.swift: shared geometric liquid bridge
  between the permanent eye shapes.
- The live character is the sole pill renderer. Older static and stacked
  content renderers, preview launch flags, and the cursor-zone experiment were
  removed from the production source. The visual-reference worktree remains.
- Sources/CompanionContentModel.swift + CompanionContentView.swift: exactly
  one current transcription, response or error, text overflow in ScrollView.
- Sources/PillPanelController.swift: nonactivating, click-through cursor pill
  and separate scrolling-enabled content panel sharing one screen anchor.

## Behavior

Idle blinks. Listening retains two attentive eyes that react to microphone
level. Speaking morphs into four bars only upon actual audio output playback
(no TTS currently wired). Error changes the outline to red with a small
upper-right fracture and short interruption marks. Streaming Codex text is
never misrepresented as spoken audio.

The existing Control+Shift+P toggles content below the character. Compact
cursor follow remains active before expansion and resumes on collapse.
Content is 360 pt wide and up to 280 pt high, and expands downward from a
stable top edge in approximately 260 ms. Long text scrolls while heading and
footer stay visible. Cursor movement into the content is allowed; movement
outside the combined interaction region collapses the card. Reduced Motion
disables the frame animation.

## Integration safety

The production integration retains the cursor-follow engine, display-edge
positioning, previous charcoal/teal status design, shortcuts and active
states. Experimental source files were archived in Local System scratch before
removal. The source remains testable independently of microphone and Codex.
