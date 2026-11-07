# Official Playwright extension — disposable Chrome acceptance (2026-11-07)

## Scope

Test **official** Playwright extension attachment, not the archived custom
Chrome relay or OpenClaw. All browser tabs and content were synthetic local HTTP
fixtures in a separately launched Chrome 158.0.8127.18 user-data directory.
The user's everyday Chrome profile was not paired or modified; its extension
installation directory was checked and contained no Playwright Extension.
No personal tab content, cookies or accounts were read or controlled.

The extension was installed from the official Chrome Web Store listing
`mmlmfjhmonkocbjadbfplnigmagldckm`. The installed manifest reported
**Playwright Extension 0.5.0**, even though the Store's public listing still
reported 0.4.0 when searched. Approval was made exclusively for one exact local
fixture tab in the disposable profile. The temporary extension token was not
copied into code or logs; the extension's **Generate new token** control was
used after testing, and its temporary screenshot was deleted.

## Versions and source provenance

| Candidate             | Exact source                                                          | Status                                                            |
| --------------------- | --------------------------------------------------------------------- | ----------------------------------------------------------------- |
| Published MCP         | `@playwright/mcp@0.0.84`, Playwright core `1.65.0-alpha-2026-10-30`   | Published, lacks `--no-tab-group` and `--background` CLI switches |
| Official upstream MCP | `microsoft/playwright-mcp@404be8e`, core `1.66.0-alpha-1793916328000` | **Unpublished source experiment only**, supports both switches    |
| Chrome extension      | Chrome Web Store official extension `0.5.0`                           | Installed in disposable Chrome only; no personal-profile approval |

The pinned official source was cloned and installed with runtime dependencies in
private test scratch, not the main app's dependency tree or signed installation.

## Real-browser results

| Configuration                                                                        | Verified outcome                                                                                                                                                                                        |
| ------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Published MCP + extension (default grouping)                                         | **12/12 passed**: pairing, tab discovery, snapshot, input, click with observed counter change, repeated snapshot, other-tab isolation, automatic tab-group membership, external foreground switch, Stop |
| Official upstream + `--no-tab-group`, foreground/default                             | **11/11 passed**, plus **3 further 12/12 repetitions** with Stop. Both test tabs remained ungrouped; exact-tab authorization and normal clicks worked                                                   |
| Official upstream + `--no-tab-group --background`                                    | No group, protected tab isolation and background typing **passed**; an ordinary Playwright click on a background tab **timed out at the 5-second action deadline**                                      |
| Same background configuration, longer deadline                                       | A 12-second harness deadline expired before the 15-second browser action deadline; this did **not** prove longer actions succeed                                                                        |
| Same background configuration, explicitly activating the controlled tab before click | **12/12 passed**, including click; focusing the tab restored actionability                                                                                                                              |

### Stop verification

An authorized browser tab contained a button deliberately disabled for three
seconds. An MCP click waited for the button. The MCP worker was terminated before
the button became enabled; no delayed click occurred, and the Chrome tab survived.
The official upstream `--no-tab-group` foreground configuration passed this
sequence in **three separate 12/12 trials**. These are real isolated browser
effects, not signed-AppKit acceptance.

### Browser ownership and foreground semantics

- The published extension's default behavior created a tab group containing
  **only the authorized fixture tab**; the unapproved fixture remained outside.
- `--no-tab-group` in upstream source created **zero groups** and did not
  expand authorization to other tabs.
- Activating a different Chrome tab externally did **not** change Playwright's
  selected tab or silently grant access to the unapproved page.
- `--background` could type in the approved inactive tab while another tab
  stayed active, but the observed ordinary-click timeout means it must **not**
  be assumed reliable for general input.

## Recommendation / remaining release gates

1. Prefer the official extension and **one** existing `cua_repl_js` adapter,
   not two competing browser backends. The existing opt-in source adapter
   (`3b5cfd1`) remains **isolated/headless only** and is **not installed into
   the signed Companion**.
2. For non-grouped existing-tab automation, prefer a **published pinned MCP
   release** with `--no-tab-group`. Do not silently ship the unpublished Git
   checkout or inherit floating alpha versions.
3. Do **not** enable `--background` by default until click actionability is
   independently qualified; explicit user-visible selection is safer meanwhile.
4. The Companion shortcut's **real foreground Chrome tab** still needs a
   separately authorized, exact-tab selector. Playwright's `(current)` means
   its own selected tab, not the user's active Chrome tab.
5. Before personal Chrome pairing, request separate user authorization, bind
   profile/connection ownership, verify Stop/Force Stop in the signed app, and
   preserve rollback to native CUA.

Test harness and sanitized structured reports:
`~/.local-system/scratch/2026-11-07/official-extension-qa/`.
Only the disposable profile was used, and all MCP test worker processes were
retired after the runs.
