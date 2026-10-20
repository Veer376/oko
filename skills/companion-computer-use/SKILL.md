---
name: companion-computer-use
description: Observe and operate selected macOS applications and authorized existing Chrome tabs through the Companion Computer Use MCP server.
---

Use the `companion-computer-use` MCP tools for this backend. `get_status` reports the installed release, helper permissions and desktop ownership. This is independent from OpenAI's built-in computer-use tools.

Use `js` for persistent JavaScript, `js_reset` to retire bindings and pending work. Inside Mac Voice Companion the host exposes these as `companion_js` and `companion_js_reset` and supplies turn authority itself.

Start with `await cua.rewriteDocumentation()` to obtain the installed native and browser contracts. Use `nodeRepl.write(value)` for output and `await nodeRepl.emitImage(bytes)` for images. Bindings persist within this connection until reset or host retirement.

Native entry points are `cua.getApp(name)`, `cua.listApps()` and `cua.getState()`. Observe the bound target before input. Native app scope is selected in configuration; foreground activation is allowed. Coordinate input remains disabled pending grounding acceptance.

For existing Chrome use `cua.listBrowsers()` and `cua.getBrowser({id:'chrome'})`. Only extension-authorized tabs are available. Use `browser.user.openTabs()` and `browser.user.claimTab(id)` for a borrowed tab. Borrowed tabs cannot be closed. Reset detaches the connection and preserves physical Chrome tabs. A DOM snapshot is a main-document ARIA representation; iframe expansion and arbitrary evaluate are unavailable.

A busy desktop refusal means another cell or uncertain cleanup owns control. Do not remove ownership records or replay uncertain input. Stop/reset fences future input; it does not roll back delivered effects. Use a fresh observation to determine application state after an interruption.
