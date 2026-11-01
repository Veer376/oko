---
name: companion-computer-use
description: Observe and operate selected macOS applications and authorized existing Chrome tabs through the Companion Computer Use MCP server.
---

Use the `companion-computer-use` MCP tools for this backend. `get_status` reports the installed release, helper permissions and desktop ownership. This is independent from OpenAI's built-in computer-use tools.

Use `js` for persistent JavaScript. For standalone MCP clients, call `release_control` when finished to retire resources and release desktop control while keeping MCP connected. `js_reset` also releases control and clears bindings. Inside Mac Voice Companion the host exposes these as `cua_repl_js` and `cua_repl_js_reset` and supplies turn authority and retirement itself.

Start with `await cua.rewriteDocumentation()` to obtain the installed native and browser contracts. Use `nodeRepl.write(value)` for output and `await nodeRepl.emitImage(bytes)` for images. Bindings persist within the control session until release, reset, host retirement or standalone idle expiry (60 seconds without a pending cell).

Native entry points are `cua.getApp(name)`, `cua.listApps()` and `cua.getState()`. Observe the bound target before input. Native app scope is selected in configuration; foreground activation is allowed. Coordinate input remains disabled pending grounding acceptance.

For Chrome webpage controls use `cua.getBrowser({id:'chrome'})` and tab Playwright locators, which do not require native AX traversal or AppleScript JavaScript. Only extension-authorized tabs are available; an empty `browser.user.openTabs()` means no tabs are granted to this connection. Ask the user to grant the intended tab through the Playwright extension before acting on an existing personal page. Use `browser.user.openTabs()` and `browser.user.claimTab(id)` for a borrowed tab. Borrowed tabs cannot be closed. Reset detaches the connection and preserves physical Chrome tabs. A DOM snapshot is a main-document ARIA representation; iframe expansion and arbitrary evaluate are unavailable.

Compatible connections may remain idle together; one controller owns the desktop across cells. A busy desktop refusal means another controller or uncertain cleanup owns control. Finish or stop that controller from its own client before retrying with fresh observations. Do not remove ownership records or replay uncertain input. Stop/reset fences future input; it does not roll back delivered effects. Use a fresh observation to determine application state after an interruption.
