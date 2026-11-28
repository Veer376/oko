# Browser control: collected context

Collected 28 November 2026 for step 9 of [PLAN.md](PLAN.md). Nothing here is decided; decisions go in [DECISIONS.md](DECISIONS.md). Each fact says where it comes from: code on `main`, Oko's own diagnostics, the archived documents, or a public page.

## The four ways into a browser

```
                                        what it reaches                      what the user sets up
Oko ─ driver, window route ──────────►  the front window: picture + AX tree   App card for Chrome             works today
Oko ─ driver, page tools ────────────►  any tab: page structure, real input   Chrome's remote-debugging switch, then Allow
Oko ─ Apple Events ──────────────────►  any tab: address, JavaScript in page  macOS Automation prompt, one Chrome menu switch
Oko ─ extension inside Chrome ───────►  any tab: page structure, real input   install the extension once
```

- **Driver:** the helper program inside Oko (`Contents/Helpers/cua-driver`) that looks at and operates app windows.
- **AX tree:** the description of a window that macOS gives to screen readers.
- **Remote debugging:** the door Chrome's own developer tools use (the Chrome DevTools Protocol). A program that connects through it can read and operate every page of that Chrome profile.
- **Apple Events:** how one Mac app sends commands to another; AppleScript uses it.

## 1. What works today: the window route

Oko treats Chrome like any other app. The model looks at the front window (a screenshot, or the AX tree) and clicks, types and presses keys in it.

- **In use:** 6 turns touched Chrome between 23 and 27 Nov, 38 calls, none refused (diagnostics, `computerUseCall`). The diagnostics do not record whether the task itself succeeded.
- **It takes over the screen.** Clicks, typing, keys and scrolling are delivered in the foreground (`ComputerUseInput.deliveryMode`): Chrome comes to the front and the pointer moves. It cannot touch a tab that is not showing.
- **Each look makes later steps slower.** A look is a PNG up to 1600 pixels, 0.25 to 1 MB as sent. It is sent again with every later request, and on later turns too: `HarnessHistory` replaces earlier window screenshots and `view_image` results, not computer-use ones. Measured wait before the model starts: about 0.9 s with 0.26 MB, 2.2 s with 2.4 MB, 5 to 10 s with 5.3 MB (turns of 23 and 25 Nov). This is the open issue in [OPEN_ISSUES.md](OPEN_ISSUES.md).
- **Typing is slow.** `typeText` took 4.1 s at the median in Chrome (3 calls) and 19 to 24 s in two other Chromium-based apps.
- **Effects are not confirmed.** Chrome clicks and keys come back `unverifiable`; the model must look again.
- **Big pages are cut.** An AX read walks at most 1,000 nodes ([API.md](API.md)).
- **Open:** a pixel click under Stage Manager refuses with `capture_frame_mismatch` ([PLAN.md](PLAN.md)).
- **Around it:** the `open` action opens a link in the default browser, and hosted web search answers lookups without a browser.

## 2. What was tried before (26 Oct to 8 Nov, archived)

Six approaches, all removed from `main` on 8 Nov ("retire browser integrations from native-only launch") and kept on `archive/browser/openclaw-latest`, with twelve documents under its `docs/`.

| | Approach | Result recorded | Why it stopped |
|---|---|---|---|
| A | Microsoft's Playwright extension with a saved token | One form filled on a 4,000-node test page | Each tab had to be granted in the extension's own window; the tab list came back empty |
| B | Connecting straight to Chrome's remote debugging | Read one page; connecting took 3.4 to 6.2 s | Could not tell which of 17 pages was the tab in front; the endpoint file was unreadable |
| C | The driver's own page tools (driver 0.38.0) | Nothing worked | macOS refused the driver's read of Chrome's `DevToolsActivePort` file and would not show a prompt for it ("does not allow prompting for unentitled binaries"). The driver was then a separate app, not part of Oko |
| D | Own "Companion Browser" extension, forked from Playwright's, with a relay | The most verified: same-address tabs, typing in the background, nested frames, dialogs, uploads, Stop with no late clicks. 30 trials: finding the tab 77 ms, fill and click 64 ms (medians) | Chrome's "debugging this browser" notice cannot be hidden; dropdowns failed (10 of 60 trials); site permissions, pairing screen and store listing were never built |
| E | OpenClaw's gateway and "All tabs" extension | 60 of 60 trials against D's 50 of 60 | Needed a 182 MB Node runtime and local patches to OpenClaw that were never sent upstream and are no longer on this Mac; downloads and drag refused; about 250 ms slower per action |
| F | Microsoft's store extension with its MCP server (`@playwright/mcp` 0.0.84) | 12 of 12 on a throwaway Chrome profile | The published build puts the tab in a tab group; a background click timed out; a tab replaced at the same address could not be detected (marked P0) |

What the record shows across all six:

- **No approach was ever run by the agent on a real website.** Every page action was a script on a local test page.
- **All of the code ran on the Node service** (`ComputerUse/src`), which was deleted from `main` on 21 Nov. None of it plugs into today's Swift runtime.
- **How often Chrome asks for approval is not recorded anywhere.**

## 3. The page tools already inside Oko's driver

The bundled driver has a full set of page tools that Oko never calls: `get_browser_state` (page structure with numbered references, tabs, optional picture), `browser_prepare`, `browser_navigate`, `browser_click`, `browser_type`, `browser_pointer`, `browser_dialog`, `browser_set_input_files`, `browser_download` (driver source `rust/Skills/cua-driver/BROWSER.md`; names confirmed in the installed binary). Oko calls only the window tools.

To reach the user's own signed-in Chrome, the driver uses Chrome's "auto-connect" for agents (Chrome 144 and later; this Mac has 158):

1. Remote debugging is switched on at `chrome://inspect/#remote-debugging`. The driver can do this itself, with Chrome in front.
2. The driver reads the address from Chrome's `DevToolsActivePort` file and connects.
3. Chrome shows "Allow remote debugging?" for every new connection, and brings itself to the front to do so.
4. While connected, Chrome shows the banner "Chrome is being controlled by automated test software" ([Chrome's announcement](https://developer.chrome.com/blog/chrome-devtools-mcp-debug-your-browser-session)).

What stands in the way, in order:

- **macOS protects Chrome's folder.** On this Mac (macOS 27.0.1), a process outside Chrome gets "Operation not permitted" opening `DevToolsActivePort` (checked 28 Nov from a shell). This is the refusal that ended approach C. The driver now runs as Oko's own child, so macOS may let Oko ask for the access; that has not been tried. Without it this route needs Full Disk Access.
- **Oko starts a new driver every turn** (`ComputerUseBridge`). The driver keeps one approved Chrome connection for up to 8 hours, or 30 minutes without use, but only while it stays running. As Oko is built today, Chrome would ask on every turn.
- **Oko must start the driver with `--grant existing-profile`.** Today it starts `mcp --direct`.
- **The `cua` script API has no page functions**, and the model's reference says so.
- **Site permission.** The agreed requirement is per website ([PERMISSIONS.md](../product/PERMISSIONS.md)); a debugging connection can see every tab and cookie.
- **The driver's guide disagrees with itself** on whether a real click reaches a background Chrome on macOS.

The driver can also start a separate Chrome with its own profile: no Chrome dialog, but none of the user's sign-ins.

## 4. Apple Events

Chrome 158 on this Mac still answers the AppleScript command `execute javascript`; Safari has `do JavaScript` (read from both apps' scripting dictionaries). Nothing in Oko uses this.

- **Reaches:** every tab's address and title, opening, switching and closing tabs, going to an address. With one switch turned on, JavaScript in any tab, which gives reading the page and clicking or filling by script, in the background, with no banner.
- **Setup:** macOS asks once per browser ("Oko wants to control Google Chrome"). Running JavaScript also needs View → Developer → Allow JavaScript from Apple Events in Chrome, which Chrome keeps off by default as a protection.
- **Missing in Oko:** `Info.plist` has no Apple Events text, so macOS is expected to refuse without asking (not tested). A notarized build also needs the Apple Events entitlement.
- **Limits, from general knowledge, not tested here:** a scripted click is not a real one and some sites ignore it; pages inside frames, uploads and downloads are out of reach.

## 5. An extension

- **Reusing Microsoft's store extension** (approach F) avoids a store review but needs Node inside Oko again.
- **An extension of Oko's own** (approach D) has the best record here. It would be written again for the Swift runtime, and reaches non-technical users only through the Chrome Web Store. Google says dangerous permissions take longer to review and publishes no time; developers reported three weeks and more in April 2026. Developers can load it by hand.
- Either way it covers Chrome-family browsers only; Safari needs a separate extension.
- The launch checklist lists "browser-extension automation" under "Not in this launch".

## 6. Not known

- Whether macOS lets Oko ask to read Chrome's folder.
- How often Chrome asks, and whether a non-technical user will accept the banner.
- How well any route does on real sites. Twelve browser tasks exist in `evaluations/agent-lab/task-bank` (TASK-015 to 026); the last runs, on 7 and 8 Nov with the old runtime, ended "partial" or "inconclusive".
- Why typing is slow in Chromium-based windows.

## 7. Suggested order (not decided)

1. Make today's route fast and measure it: drop and shrink computer-use screenshots, then run the twelve browser tasks.
2. Half a day in the signed app on the driver's page tools, to answer the first two unknowns.
3. If that fails, a day on Apple Events.
4. An extension only if all three fall short.
