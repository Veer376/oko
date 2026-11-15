# Eyes study and rig

Open `/eyes/` on the [design preview](../README.md). This independent study owns the eye rig and shows it large, at true notch size, as a tab icon and as an app icon. Every state, tool gesture and one-shot act is a chip; the story plays a whole turn; the wall runs them all at once; the sheet shows each expression still. Icon feedback is designed in [icons/](../icons/); the composed notch and floating panel are designed in [notch/](../notch/).

`study.js` and `study.css` own the page. S slows time. Reduce Motion follows the browser preference. There is no tuning panel: a decided value lives in [tokens.json](../tokens.json) or in the rig.

`engine.js` is the one rig, and the reference for the Swift port. Each eye is a thick curve that changes shape class (pill, round, slit, dot, arc, chevron), so states differ by silhouette at notch size. The eyes are drawn on a ball: a glance turns it, so the near eye thins at the rim, the far eye fattens, and a look down flattens both against the bottom edge. A signal is light, not a flat fill: one slow gradient fixed to the notch and seen through both eyes, amber rising for a request and red sinking for a failure (`TONES`).

What a host tells the rig:

| Call | Meaning |
| --- | --- |
| `setState(name)` | What is happening: idle, sleep, perk (mic opening), listening, transcribing, loading, working, speaking, access, question, stopping, drowsy, failing. |
| `setTool(name or null)` | The running tool. Working picks its gesture from it: think (none), read, search, type, point, write, run, compare. |
| `act(name)` | Something that just happened, once: wake, done, interrupted (these leave idle), approved, denied, lookDown, steer, found (these play over the current state). |
| `setSignal('attention', 'failure' or null)` | Light a state that does not say it itself, such as a warning beside finished work. It wins over the state's own light. |
| `setLevel(0…1 or null)` | A real voice level; without one, listening and speaking use a stand-in voice. |
| `setPointer`, `clearPointer`, `setReducedMotion` | The pointer as −1…1, and the system's motion preference. |

`frame(optical)` returns each eye as loops (plus the lid's clip window and any small marks such as a z), and `light()` the gradient stops, so a port or a still can draw without the DOM. `preview.js` supplies the shared geometry and the animated favicon used by this study and the product study. The notch, the brand marks, onboarding and the website all consume this rig; none owns a second one.

Prototype eye changes here first and inspect them at every specimen size. After changing engine behaviour, run `node Design/eyes/export-parity.mjs` from the repository root to regenerate the Swift and [portable](../kit/README.md) fixtures, then `node scripts/export-signature-kit.mjs`. Keep the native port (`Packages/Island/Sources/IslandUI/Signature/SignatureEyesEngine.swift`) in step and run `SignatureEyesParityTests`. Study-only layout changes do not need new fixtures.
