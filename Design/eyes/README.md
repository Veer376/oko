# Eyes study and rig

Open `/eyes/` on the [design preview](../README.md). This independent study owns the large eye rig, true-size notch/tab/app-icon specimens, state selection, working gestures, listening variants, and geometry tuning. Icon feedback is designed in [icons/](../icons/); the composed notch and floating panel are designed in [notch/](../notch/).

`study.js` and `study.css` own the study controls. Keys 1–7 select states, T opens geometry tuning, S slows time, and Escape closes tuning. Clicking the eyes plays a gesture. Copy values uses the shared icon control. Geometry and variants retain the existing local browser preferences; Reset restores the token geometry. Reduce Motion follows the browser preference.

`engine.js` is the browser reference for the Swift eye rig. `preview.js` supplies the shared preview configuration, motion preference and animated favicon used by this study and the product study. The notch and panel consume this rig rather than owning a second eye implementation.

Prototype eye changes here first and inspect them at every specimen size. After changing engine behavior, run `node Design/eyes/export-parity.mjs` from the repository root to regenerate the Swift and [portable](../kit/README.md) fixtures. Keep the native port in sync and run its parity tests. Study-only layout changes do not require regenerating engine fixtures.
