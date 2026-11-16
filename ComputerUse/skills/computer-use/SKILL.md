---
name: computer-use
description: Inspect and operate authorized macOS app windows through Companion Computer Use. Use for UI tasks when a suitable connector, API, or CLI cannot do the work.
---

## Computer Use

Run JavaScript through Companion's `cua_repl_js` tool (also exposed as `cua_repl.js` on some runtimes). Companion manages authorization and the lifetime of the run. Stay within the allowed targets and respect refusals; do not bypass them with another input mechanism.

## Bootstrap

In the first cell, run `await cua.rewriteDocumentation()` to read the installed API. Companion provides `cua` and `nodeRepl` already. If context was compacted and you no longer have the contract, run the same call in a new cell. It does not reset bindings or inspect the desktop.

## Workflow

1. **Bind the window.** `cua.getApp(selector)` returns window identity and capabilities; it does not observe the UI. A string selector can launch an app. Choose an exact window from inventory if selection is ambiguous. In Oko, rebind on the next accepted user turn.
2. **Choose evidence for the task.** Use `getAXState()` for structured controls and values, `getScreenshot()` for pixels, or `getAXStateAndScreenshot()` when both help. Retain the target’s identity and the value or visible change being checked together. Partial or display-only observations cannot establish absence or authorize an unobserved target.
3. **Act, then verify.** Use an observed target where supported. For text or keys, omitted targets use current focus; native targeting alone does not prove the intended field received text. Read the native result, then check the requested effect. After partial or uncertain delivery, observe before deciding what remains. Do not replay automatically.

Use auto-emitted output directly. To filter or transform a result, suppress auto-emission where supported and write only the result you need.
