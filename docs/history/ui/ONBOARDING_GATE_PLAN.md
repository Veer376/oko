# Required setup: implementation plan

Status: implemented in source, 13 November 2026. The original diagnosis and agreed implementation scope follow. Current behavior is documented in [native setup](../../ui/NOTCH_ONBOARDING.md); signed hardware acceptance remains separate.

## Original defect and cause

The reported build's saved checkpoint was `think`, with no completed or skipped steps and `finished: false`, yet normal interaction was reachable. This is consistent with the reported close-button bypass.

- `closeOnboarding()` cancels the setup task, hides the card and clears `onboarding.shown`. It does not require completion.
- Recording and shortcut handlers gate on `shown`, while `expandConversation()` and `submitPanelDraft()` do not check setup completion. Visibility therefore acts as permission to use the app.
- The account card treats an absent snapshot as signed out. On entering Think, an asynchronous refresh starts; until it returns, the label says “Sign in with ChatGPT”. A retained sign-in can subsequently replace that message.
- Successful identity discovery is followed by account-detail loading and another `setupIdentity()` call. The card's one-second observer waits for those operations rather than consuming one authoritative account result.
- The reinstall intentionally retained Oko's own Codex sign-in. Closing setup does not bypass Codex authentication: execution still performs an account check. The broken boundary is required Oko setup.

Sources: [setup owner and card](../../../Sources/Presentation/NotchOnboarding.swift), [routing and account verification](../../../Sources/AppCoordinator.swift), [account state](../../../Sources/Presentation/CodexAccountStore.swift), [account reader](../../../Sources/Agent/CodexAccount.swift).

Existing diagnostics identify the installed build, but do not record setup-step transitions or account-card states. They cannot establish the exact ordering of the reported clicks and identity response. The source and saved checkpoint establish the bypass without relying on that ordering.

## Required behavior

Setup is required. The ordinary notch, conversation panel and shortcuts become usable only after required setup succeeds. No close-to-chat action, Not now, permission skip or text-only setup branch remains. Quit stays available and saves progress; relaunch returns to the first unresolved prerequisite.

Retained valid ChatGPT sign-in is reused. An unknown account is never displayed as signed out. Network failure produces a recoverable error, not a login assertion or permission bypass. Real checks and downloads still take time: show one bounded account check or actual download progress, then a result or Retry; no repeated generic loading cycles.

## Owners and implementation order

1. **Make the existing setup owner authoritative.** `NotchOnboarding` owns the current required step and task generation. Replace the persisted `open`/`skipped`/`finished` combination with one progress cursor. Derive completion from the required steps and verified prerequisites; `shown` remains presentation only. Recheck account, installed model receipts and OS permission status on launch. A saved checkpoint records progress, not enduring authorization. Migrate old skipped/completed records to the first missing required step.
2. **Use one account result.** In `CodexAccountStore`, distinguish unchecked, checking, signed out, connected and failure. Setup and Account settings consume that same identity state. Start/coalesce the identity read once; offer browser sign-in only after confirmed signed out. Reuse the existing login-completion mechanism. Remove setup's duplicate account-reader task and one-second account verification loop. Load quota/activity details separately from the identity check. Confirm the selected native model through the existing catalog owner; the final explicit setup request proves inference.
3. **Route all normal entry points through the same gate.** `AppCoordinator` derives permission to enter the main interface from setup readiness. Apply it before showing the panel, accepting a draft, taking attachments, beginning recording, opening ordinary notch commands or preparing an agent turn. Menu actions, clicks, slash actions and shortcuts route back to the required setup step. Setup's explicit microphone/shortcut/request checks use their existing session-bound callbacks; they cannot enable unrelated normal input. Stop and Quit remain available. Readiness checks do not start inference or request OS permissions without the user's action.
4. **Remove bypass UI and duplicated branches.** `NotchSetupCard` has Continue, the step's required action, Retry after failure, and an explicit Quit action. Delete skip handling, skipped-sense indicators and the alternate typing tutorial. Cancel during a download stops it and stays on that step; retry reuses verified files. Previously verified steps are not replayed unnecessarily. If an account is signed out, a model pack is removed or permission is revoked, return to the affected prerequisite while preserving chats and drafts.

No new readiness service, second onboarding flow or provider fallback is needed. Existing account, model installer and permission owners remain responsible for their own resources. Each suspended setup operation rechecks its generation before publishing; Quit cancels and awaits owned setup work.

## Verification before installation

- Saved sign-in: a held identity response never displays a sign-in action; a connected response is reused without a login call. Signed-out and network-failure responses remain distinct. Details refresh does not restart the identity check.
- Entry points: with unfinished setup, menu, notch click, conversation shortcut, talk shortcut and direct submission cannot expose the normal interface, consume attachments or start a normal agent turn. Quit and relaunch retain the unresolved step.
- Required steps: no skip transition exists; old skipped checkpoints cannot unlock the app. Cancel/retry download, denied permissions and removed models remain on the affected step.
- Ordering: late identity, model or permission results after Quit, account switch or retry cannot advance the new setup session. Duplicate completion cannot advance two steps.
- Completion: one explicit setup request completes, main interaction unlocks, and chats/drafts survive subsequent account or permission recovery. No background test request is sent.
- Native presentation: readable enabled/disabled actions in the nonactivating notch and floating panel, with active/inactive window appearance. Button contrast must be checked from rendered pixels, not only an image attachment or view dimensions.
- Run focused owner/routing tests and `scripts/test-integration.sh automated`. Then manually verify the signed app's first run, permission denial/retry, interrupted download and relaunch. Fixtures do not prove hardware acceptance.

Setup transitions use finite step event names in the existing diagnostics, with generation and outcome only. Do not include account identifiers, credentials or test phrases. This makes any future bypass report attributable to a specific transition rather than an inferred visual state.
