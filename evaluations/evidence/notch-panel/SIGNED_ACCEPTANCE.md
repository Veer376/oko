# Signed installed-app acceptance — 23 October 2026

User authorized signing/installation/relaunch and confirmed no unsent draft.

The signed Debug candidate was installed at the existing bundle path and relaunched with its native panel visible. The exact existing certificate and designated requirement were preserved; deep/strict signature verification passed. Prior bundles remain recoverable at the paths in [signed-acceptance.json](signed-acceptance.json). No TCC, credentials, model selection or signing configuration was changed.

Observed through the actual installed app's native accessibility UI:

- Settings opens as a sheet and closes back to the conversation.
- A synthetic draft survives that cycle.
- `/` opens the native command menu.
- Shift–Enter creates a newline without sending.
- The synthetic draft was cleared; no test question was submitted.
- Diagnostic launch identity changed to `93481C7D-F50B-4A84-90A8-0FFAF3544C60`, image UUID `8E743EB5-978E-3C38-BB65-6DCF769907D1`, with a live main-actor heartbeat.

At initial installation, the selected Gemini local proxy was unreachable. The app showed connection/history errors; subsequent proxy recovery is recorded below. No proxy configuration or provider was changed to hide this failure.

Automation-delivered Control–Shift–P did not establish a toggle. This is inconclusive for physical global shortcut behavior. Physical notch hover/click, global shortcuts and voice were requested from the user. Spaces/full-screen, additional displays, actual accessibility modes and voice interruption remain pending. Earlier UI bridge timeouts resolved for the candidate after relaunch.

Signed build log: `/private/tmp/companion-notch-signed.log`. Native screenshot/AX observations are in this chat's tool record; no desktop screenshot was saved to the repository.

## Follow-up: proxy lifecycle and original island foundation

The existing CLIProxyAPI installation is now owned by per-user launchd service `dev.macvoicecompanion.cliproxyapi` with RunAtLoad, KeepAlive and a 15-second restart throttle. Authenticated model discovery returned HTTP 200, and the selected `gemini-3.8-flash-high` Responses request completed with `READY`. Termination/restart recovery passed (PID 28875 to 28942). Reboot/login is configured but has not been physically tested. The service remains available when Companion closes; the app does not spawn a competing proxy. Existing credentials, endpoint and model selection were preserved. Private service logs currently require manual archival.

The original mvc-island notch shell, radii, anchored wing geometry, horizontal reveal, shadow and motion curves are retained. Companion-specific phase indicators, real capture/playback signals, queue count, previews and Stop/Open Conversation callbacks remain modular adaptations. The demo panel, approvals and demo state owners were not restored. Native lifecycle generation checks and measured input geometry remain. Forty points of native backing space allow the original shadow without widening the measured interaction corridor.

Independent subagent review inspected every original fixture, then reviewed corrections and additional widths. Corrections: MarkdownUI fenced-code monospace; shared secondary Settings text color; a 32-point labeled card button; a fixed icon slot; no truncated empty introduction at minimum height; narrow Settings segmented control. Actual native shell fixtures now cover compact/expanded and rest/hover. A neutral-background inspection found no material static shadow clipping (edge alpha at most 1/255). These are rendered fixtures, not proof of physical hover or transition-frame correctness.

The installed original-foundation candidate was observed through native accessibility: existing conversation remained, draft was empty, hiding the panel and clicking the notch reopened/focused the conversation. Later final polish installation is recorded in `restoration-acceptance.json`. Physical Command–Option voice, Control–Shift–P, hover choreography, interruption, Spaces/full-screen, additional displays, actual accessibility modes, IME and deeper Settings scroll positions remain separate acceptance work.

A focused native rerun once captured unexpected `sk` characters in its synthetic draft. This was not treated as a pass or masked; the unchanged test subsequently passed in the full suite. The available evidence does not establish the source of those characters. Full-suite log is retained alongside focused rerun logs.

Final installed artifact and current hashes are in [restoration-acceptance.json](restoration-acceptance.json). The final native Settings sheet and labeled notch click were observed in the signed app; the user's current draft was restored after relaunch and survived both cycles without submission. The independent review inspected 84 fixtures; no material defect remains in those stills. A roughly 3-point native segmented-control optical protrusion at 360 points is recorded as a minor cosmetic detail.

## Physical hover follow-up

The reported leftward/thin-bar hover defect was reproduced in a physical recording, corrected by restoring the original fixed native coordinate space, and compared against a new signed-app recording. The inspected initial after expansion and collapse remain centered/top-attached without the previous detached bar. Independent review and narrower input/hardware limits are in [NOTCH_HOVER_FLICKER.md](NOTCH_HOVER_FLICKER.md); current artifact identity is in [motion-acceptance.json](motion-acceptance.json). Earlier broad hover/hardware gaps remain historical unless specifically covered here.
