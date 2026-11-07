# Playwright Extension — Browser tab approval

## Tab approval (default)

Companion → Settings → Browser now defaults to **Ask me to approve a tab in
Chrome**. Click **Choose a tab in Chrome** to request a browser tab list.
The official Playwright extension opens its own **Allow & select** tab picker;
the user chooses an already-open tab. Companion does not click through
authorization and does not launch a separate browser.

No token is needed for this mode. Previously saved tokens remain in Keychain
but are *not passed* to the Playwright child when manual approval is enabled.
Users can optionally turn manual approval off to enable token-authenticated
automatic reconnects, which bypass the connection approval dialog.

The extension manages tab groups and revocation through its status page.
Selecting a tab, authorizing a client, and independently proving a page effect
are separate steps.

## Historical token workflow

## User-facing workflow

Settings → **Browser** includes a masked Playwright connection-token field,
**Save token & connect** / **Replace token**, and **Remove token**. Token
configuration and browser verification are intentionally separate statuses.

1. In the existing Google Chrome **Default** profile, open the official
   Playwright Extension (version 0.5.0 was observed in this profile).
2. Use the extension's connection screen to generate/copy its own token.
   Paste it into Companion → Settings → Browser. **Do not paste it into
   chat, logs, .env files or a browser console.**
3. Save the token. The application stores it in device-only macOS Keychain
   and never displays the saved value again.
4. A new accepted computer-use session passes the token only when the
   installed verified release contains the pinned official
   @playwright/mcp@0.0.84 CLI. Browser actions use cua.browser rather
   than only the native AX tree. Verify against a task-owned target.
5. Remove the token to disable future token-authenticated connections.
   Disconnect any live browser agent separately: deletion cannot undo
   already-authorized sessions.

## Security and scope

- Connection to the **normal Chrome profile** is explicit opt-in. No saved
  token means native computer use continues as before. An old installed
  runtime lacking Playwright must not block native CUA.
- This token can grant broad browser access, including signed-in sessions,
  cookies and unrelated tabs. A user-scoped tab selection is still necessary.
- Keychain service: dev.macvoicecompanion.browser.playwright; account:
  extension-token; accessibility: WhenUnlockedThisDeviceOnly.
- The token reaches the child runtime only via ephemeral process environment,
  not connection.json, application preferences or logs. The signed bootstrap
  resolves the pinned Playwright CLI from its verified release inventory and
  refuses arbitrary executable paths.
- Neither Chrome remote debugging nor a replacement Chrome profile is
  enabled. A token does not install or update the official extension.
- Saving a token is **not** proof of an active connection. Require an observed
  browser interaction and independent final-state verification.

## Acceptance and installation boundary

- Worktree macOS debug build, Browser Settings XCTest and ComputerUse
  TypeScript / JS / Python tests validate implementation.
- The user's Default Chrome profile previously passed a real task-owned
  browser E2E via the extension's interactive approval. Token-authenticated
  pairing in the new settings awaits the user entering the token in the UI.
- Worktree compilation and tests do **not** modify the installed Companion
  or signed computer-use runtime. Installation is an explicit separate step.
