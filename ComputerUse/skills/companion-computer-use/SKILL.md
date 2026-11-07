---
name: companion-computer-use
description: Observe and control authorized native macOS applications through the Companion Computer Use CuaDriver MCP runtime.
---

Use the connected native CuaDriver MCP tools. Inside Mac Voice Companion the two agent-facing tools are `cua_repl_js` and `cua_repl_js_reset`; standalone clients use `js`, `js_reset`, `get_status`, and `release_control` as appropriate. Host-controlled turn admission and retirement are separate from model-provided arguments.

Start with `await cua.rewriteDocumentation()` to obtain the installed native contract. Use `cua.listApps()`, `cua.listWindows()`, `cua.getApp(name)` or `cua.getApp({pid,windowId})` to bind a specific native application window. Inspect the current AX state or screenshot before issuing input. Persistent bindings survive within one authorized run.

- Use auto-emitted results directly. To filter or transform a result, suppress automatic output with `emit: false` where supported and emit only the result you need.
- Check each method's arguments, return fields and provider capabilities before use. If the intended field or action isn't supported, use a verified equivalent or report the gap; an absent field is not an empty search result, and an attempted action is not proof of effect.

Native application operations include accessibility state and screenshot reads, element clicks, keyboard input, scrolling, setValue and capability-gated text selection. A method described by the JavaScript facade may still be unsupported by the selected upstream provider; respect explicit refusals. Screenshot-coordinate input is denied by default until separately authorized and verified.

**Browser automation is not shipped in this native-only release.** Chrome may be observed as a native app if Accessibility grants it, but DOM/Playwright tab control is not available. Browser research is preserved separately.

Stop/reset and failed cleanup can leave earlier dispatched effects uncertain. Do not retry mutations without a fresh observation. A lost acknowledgement never proves that the target operation did not happen. On standalone MCP connections release control when finished; do not manipulate lease files or copy host capability tokens. Keep content, credentials and screenshots out of ordinary diagnostic logs.
