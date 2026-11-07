---
name: companion-computer-use
description: Inspect and operate authorized macOS app windows through Companion Computer Use. Use for UI tasks when a suitable connector, API, or CLI cannot do the work.
---

## Computer Use

Run JavaScript through Companion's `cua_repl_js` tool (also exposed as `cua_repl.js` on some runtimes). Companion manages authorization and the lifetime of the run. Stay within the allowed targets and respect refusals; do not bypass them with another input mechanism.

## Bootstrap

In the first cell, run `await cua.rewriteDocumentation()` to read the installed API. Companion provides `cua` and `nodeRepl` already. If context was compacted and you no longer have the contract, run the same call in a new cell. It does not reset bindings or inspect the desktop.

## Workflow

1. **Bind and observe.** Identify the intended app and window. Binding with a string selector can launch an app. If selection is ambiguous, inspect the window inventory and bind by exact identity.
2. **Act on fresh evidence.** Use observed controls or an authorized screenshot. Check the documented result shape before filtering; a missing field or an omitted part of a partial tree is not evidence that the target is absent. Verify focus before typing or sending keys intended for a particular control.
3. **Verify the effect.** Observe the requested UI change before reporting success or choosing the next action. On uncertain delivery, observe before deciding what remains; never replay the original action automatically.

Use auto-emitted output directly. To filter or transform a result, suppress auto-emission where supported and write only the result you need.
