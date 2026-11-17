# Computer use: permission contract (proposed)

Proposed 2026-11-17, not yet agreed. It extends the agreed requirements in [../PERMISSIONS.md](../PERMISSIONS.md), which already say application grants are owned by Oko, are per resource, and use the Not now / This chat / Always card. macOS privacy permissions (Accessibility, Screen Recording) are a separate prerequisite.

## Two permissions

| Permission | What the user allows | Asked when | Lasts | Ends early on |
| --- | --- | --- | --- | --- |
| **App** (per app) | Oko may read and operate this app's windows in the background, where the user may not see it. | First look or action in that app. | This chat or Always. | Revoke in Settings. |
| **Foreground** | Oko may briefly bring an allowed app's window to the front to act, then restore what was in front. Never covers an app without the App permission. | The model asks for a foreground action. | Once (this action), This turn, or This chat. Never Always. | Stop, the user's own mouse or keyboard input. |

Foreground is never implied by App, and each is asked by name. There is no separate permission tool: the request is part of the action the model sends.

The edge glow shows exactly while a foreground grant is live and a turn is running, so the user always knows the agent may take the front. A This turn grant ends when the answer finishes, at Stop, or at the user's own input, and the glow goes with it. A This chat grant shows the glow only during that chat's turns.

## How a foreground action happens

1. The model tries the action. Delivery is always background first.
2. If the driver cannot do it in the background it refuses, and nothing has happened on screen. Oko returns that refusal to the model.
3. The model either finds another background route or repeats the action with `{foreground: true}`.
4. Oko holds the action and asks the user, unless a Foreground grant is already active.
5. Even with a grant, Oko waits for a pause in the user's own typing and pointer use before bringing a window forward. If the user's own input arrives while a grant is active, the grant ends and the agent is back to background.

Oko never escalates to foreground on its own. It takes both the model asking and the user allowing.

## Rules

1. **Oko decides, in Swift, before the driver is called.** Model code can only ask Oko; it never reaches the driver and cannot grant itself anything.
2. **The app is identified by Oko**, from the process that owns the target window, never from a name the model supplies.
3. **Background is the default.**
4. **Nothing is sent twice by Oko.** An action that ran but could not be confirmed is returned as is; the model must look before acting again.
5. **Not now is final for that request.** Oko does not try another route to the same app.
6. **Stop removes Foreground at once** and blocks further input for the turn.

## Not in scope

- **Whole-screen control** (full-display screenshots, the real pointer). Every look and action targets one window, so no Screen permission exists. If it is ever added, it must not expose or operate an app the user declined.

## Open

- Foreground covers all apps that have the App permission (proposed), or is asked per app.
- Whether Foreground should replace the App permission while it is on. Proposed by Aryaveer; kept separate for now (see [DECISIONS.md](DECISIONS.md)).
- Telling the user's own input apart from the driver's synthetic input. Not provided by the driver; needs a spike.
- How long a pause counts as the user being idle, and what the user sees while an action is held.
- Where the grants live: App fits the existing resource store; Foreground is short-lived and may need its own small owner.
