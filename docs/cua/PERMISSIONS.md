# Computer use: permissions

Updated 2026-11-20. It extends the agreed requirements in [../product/PERMISSIONS.md](../product/PERMISSIONS.md), which already say application grants are owned by Oko, are per resource, and use the Not now / This chat / Always card. macOS privacy permissions (Accessibility, Screen Recording) are a separate prerequisite, granted to Oko.

## The App permission

The only computer-use permission for now.

| What the user allows | Asked when | Choices | Lasts |
| --- | --- | --- | --- |
| Oko may read and operate this app's windows; demo input can bring them to the foreground. | The first look or action in that app, including the invocation app. | Not now, This chat, Always. | This chat: that conversation until quit; a new chat starts without it. Always: until revoked in Settings. |

For this explicitly authorized demo build, clicks, typing, keys and scrolling default to foreground delivery. The driver attempts to restore the prior app afterward. App grants still gate all access; there is no separate foreground card. `setValue` and `selectText` remain AX-only. The temporary policy and its attended-use limits are recorded in [PLAN.md](PLAN.md#temporary-foreground-demo-policy--2026-11-20).

## Rules

1. **Oko decides, in Swift, before the driver is called.** Model code can only ask Oko; it never reaches the driver and cannot grant itself anything.
2. **The app is identified by Oko**, from the process that owns the target window, never from a name the model supplies.
3. **A held call rechecks the turn and exact window.** The card validates both before committing a grant, and the resumed call checks them again. A stopped or replaced turn grants nothing and sends nothing.
4. **Nothing is sent twice by Oko.** An action that ran but could not be confirmed is returned as is; the model must look before acting again.
5. **Not now is final for that request.** Further calls to that app are refused for the rest of the turn, including after script reset. A new user turn can ask again.
6. **Stop ends the running script** and blocks further input for the turn.
7. **Revocation invalidates the exact grant at pipe admission** and cancels its in-flight call. Unsent input is refused; already-sent input retains an unknown effect. Late screenshots are discarded. Regranting cannot revive an older held call.

## Not in scope

- **Whole-screen control** (full-display screenshots, the real pointer). Every look and action targets one window, so no Screen permission exists. If it is ever added, it must not expose or operate an app the user declined.

## Invocation context and rollout

Slice 4 discovery exposes app names and window selectors without prompting, but omits ungranted window titles. Opening a closed app requires the same App grant before launch, against native installed-bundle identity, revalidated before dispatch. The resulting native process/window must match that bundle before a handle is returned.

The invocation screenshot is context supplied with the user's request. It creates no application grant. The first scripted look still asks.

Existing application grants continue to apply under the user-authorized demo policy; new cards disclose possible foreground activation. Settings lists application grants and their scope with revoke. Application grants confer no command filesystem or network access. The legacy selected-apps list is not imported; first use asks again. Both model runtimes now use the native bridge and the same grant owner. Script reset preserves a turn's decline/revocation; New chat starts without the previous chat's grants. The signed Debug entry point uses a temporary store and presents the production permission card in its own fixture window.

## Parked: foreground

Kept for when foreground returns (slice 8 of [PLAN.md](PLAN.md)). The scoped consent/idle/interruption flow here is not built. The temporary foreground default does not implement it.

- **Grant.** Oko may briefly bring an allowed app's window to the front to act, then restore what was in front. It never covers an app without the App permission. Choices: Once, This turn, This chat; never Always.
- **Ending.** Stop, the end of the turn (for This turn), and the user's own mouse or keyboard input.
- **Flow.** The model tries in the background. The driver refuses with nothing done. The model repeats the action with a foreground request inside the action itself; there is no separate permission tool. Oko asks unless a grant is live, and even with a grant waits for a pause in the user's input. Oko never escalates on its own.
- **Glow.** The edge glow shows while a grant is live and a turn is running. For This chat, glowing through turns that never take the front is noise; prefer glowing only while a foreground action runs, with a quiet marker while a grant is live.
- **Open.** Telling the user's input apart from the driver's, which needs a test. The idle pause, and what the user sees while an action is held. Whether one grant covers all allowed apps. Whether the App permission can be skipped while foreground is on: Aryaveer's proposal, kept separate for now because one click finishes before anyone can react, looks still read the app, and the user may not be watching. Where short-lived grants live.
