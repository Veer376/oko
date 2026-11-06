# Chrome authorization and DOM actions — 26 October 2026

## Demonstrated causes

The reported native failure was `get_app_state` at `list_windows`, with no browser-bridge calls in that run. Reproduction through the installed Companion MCP returned `authorization_denied`, delivery `not_dispatched`, and the full message **confirmation provider failed: application identity does not match the attested process**. This was not an absent macOS permission or an AppleScript JavaScript failure.

For the same running Chrome PID, `ps comm` returned `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome`, while `proc_pidpath` returned its actual executable in a macOS `com.google.Chrome.code_sign_clone/.../Google Chrome.app.bundle/Contents/MacOS/Google Chrome`. Native application admission used the kernel path; the process-control fingerprint used the ps launch label. Their strict equality check correctly refused the inconsistent evidence. The generic consent-provider wording hid this identity-resolution cause.

A separate discoverability defect made `cua.rewriteDocumentation()` return only native instructions. Companion's tool description directs agents to that method for the whole API, so the extension/browser route was omitted from that first-use guidance.

## Existing DOM bridge verified

The installed `5b19125a40e8111d47db` browser provider connected successfully to running Chrome through its configured Playwright extension/token reference. The initial `browser.user.openTabs()` result was empty: this connection had no granted personal tabs. That does not establish an absent/broken extension or an empty physical Chrome profile.

Using this same Companion MCP backend, a disposable localhost page with 4,000 decorative DOM nodes was created. Role/label locators opened a previously closed HTML modal, filled its Note textbox and clicked its submit button after creating another tab. The independent target recorded exactly one open and one submission; the returned snapshot showed the submitted value. No native AX or AppleScript action was used. The target reported no initial document focus. Both owned test tabs were closed and control retirement was confirmed. This proves these fixture DOM actions; it does not establish LinkedIn effects, every background/focus variant, iframe support or access to ungranted tabs.

For a personal tab, the user must grant that intended tab through the Playwright extension connection UI/tab group. `claimTab` selects an already granted borrowed tab; it does not grant access to arbitrary profile tabs. No LinkedIn Connect request, message, Chrome preference, token, or TCC change was made.

## Prepared correction and validation

The staged native helper uses one kernel-backed process fingerprint for native and browser admission, including process lifetime and executable checks before/after lookup. Bundle resolution recognizes the exact `.app.bundle/Contents/MacOS/` suffix used by signed clones and retains innermost-bundle selection; lookalike suffixes are rejected. Existing mismatch and PID-reuse refusals remain. No authorization check was disabled and no automatic identity fallback was added.

The runtime's documentation method now includes native and browser contracts. Browser guidance explicitly directs webpage controls to DOM locators and explains empty tab-grant inventory. The repository skill records the same supported route.

Validation: 246 backend Node tests and 110 Python tests; 1,070 native core tests passed with one existing ignored; seven core identity tests, four existing platform identity tests and two new clone/kernel tests passed. The corrected staged signed helper completed three read-only Chrome `getApp`/AX observations through MCP, then retired with zero native sessions/unresolved cleanup. Neither target contents nor screenshots from these observations were retained. Candidate signing requirement equals the installed helper's requirement. Candidate hash: `ea829edff79f74dfe56c9e2788632a141c45dab737c99d5f3dbf7ffd38eae26e`; candidate runtime: `7408cab8bc5198373932` in a disposable installation.

After explicit user approval, the helper and runtime were installed as `7408cab8bc5198373932`. Three idle ChatGPT MCP transports retired normally and removed their own markers; native quiescence was proved before stopping the old helper. Its prior bundle, profile/bootstrap and skill are retained under a private checkpoint. Signing requirement, TCC grants, selected apps, browser configuration and credential references were preserved. The installed helper then completed three native Chrome observations, returned full native/browser documentation, connected to the extension, and passed two-client contention/Stop/transfer. Native sessions/unresolved cleanup and desktop ownership were empty afterward. Chrome and Companion were not restarted. The original native authorization defect is fixed in the installed helper; no granted personal browser tab is still the remaining DOM-access precondition. Local evidence: `/Users/aryaveer/Projects/companion-computer-use/research/evidence/chrome-authorization-2026-10-26/`. The original reported rolling trace was inspected and later pruned by normal retention before copying; selected metadata and the independent reproduction are retained with this limitation.
