# Computer use: permissions

Updated 2026-11-17. It extends the agreed requirements in [../PERMISSIONS.md](../product/PERMISSIONS.md), which already say application grants are owned by Oko, are per resource, and use the Not now / This chat / Always card. macOS privacy permissions (Accessibility, Screen Recording) are a separate prerequisite, granted to Oko.

## The App permission

The only computer-use permission for now.

| What the user allows | Asked when | Choices | Lasts |
| --- | --- | --- | --- |
| Oko may read and operate this app's windows in the background, where the user may not see it. | The first look or action in that app. | Not now, This chat, Always. | This chat: until New chat or quit. Always: until revoked in Settings. |

Delivery is always background. When the driver can act only in the foreground it refuses, nothing happens on screen, and the refusal goes back to the model, which tries another background route or tells the user.

## Rules

1. **Oko decides, in Swift, before the driver is called.** Model code can only ask Oko; it never reaches the driver and cannot grant itself anything.
2. **The app is identified by Oko**, from the process that owns the target window, never from a name the model supplies.
3. **A held call rechecks the turn** after the card is answered. A stopped or replaced turn grants nothing and sends nothing.
4. **Nothing is sent twice by Oko.** An action that ran but could not be confirmed is returned as is; the model must look before acting again.
5. **Not now is final for that request.** Oko does not try another route to the same app.
6. **Stop ends the running script** and blocks further input for the turn.

## Not in scope

- **Whole-screen control** (full-display screenshots, the real pointer). Every look and action targets one window, so no Screen permission exists. If it is ever added, it must not expose or operate an app the user declined.

## Open

- Whether the app the user invoked Oko from needs a card before a look. Its front window is already in the invocation screenshot, but operating it is more than seeing it. Decided in slice 3 of [PLAN.md](PLAN.md).

## Parked: foreground

Kept for when foreground returns (slice 8 of [PLAN.md](PLAN.md)). Nothing here is built.

- **Grant.** Oko may briefly bring an allowed app's window to the front to act, then restore what was in front. It never covers an app without the App permission. Choices: Once, This turn, This chat; never Always.
- **Ending.** Stop, the end of the turn (for This turn), and the user's own mouse or keyboard input.
- **Flow.** The model tries in the background. The driver refuses with nothing done. The model repeats the action with a foreground request inside the action itself; there is no separate permission tool. Oko asks unless a grant is live, and even with a grant waits for a pause in the user's input. Oko never escalates on its own.
- **Glow.** The edge glow shows while a grant is live and a turn is running. For This chat, glowing through turns that never take the front is noise; prefer glowing only while a foreground action runs, with a quiet marker while a grant is live.
- **Open.** Telling the user's input apart from the driver's, which needs a test. The idle pause, and what the user sees while an action is held. Whether one grant covers all allowed apps. Whether the App permission can be skipped while foreground is on: Aryaveer's proposal, kept separate for now because one click finishes before anyone can react, looks still read the app, and the user may not be watching. Where short-lived grants live.
