# Full notch design flow checklist — 23 October 2026

Checked items have deterministic/native fixture evidence; they do not imply hardware acceptance.

- [x] Actual capture/playback precedence, quiet voice completion, nonfatal speech limitation, text preserved after audio failure.
- [x] Current capture cannot borrow prior answer, commands, request or audio error.
- [x] One active turn; ordered direction inputs, exact expected turn, clientId echoes, no second turn/start and no replay after uncertainty.
- [x] Pending-start acknowledgement, rejection, Stop before/after dispatch, completion before acknowledgement, late replies and old-task/new-run race.
- [x] Distinct user rows, effective access metadata, staged attachments pinned while potentially consumed, no overwrite of a fresh draft.
- [x] Latest voice origin separated from immutable run identity; pre-direction speech is not replayed after a revised final.
- [x] Guarded New and independent Settings/Stop/Open actions; child buttons have no parent Open gesture.
- [x] Reading expansion survives streaming and resets on new interaction/exit; native backing geometry regression remains stable.
- [x] Actual native fixtures for greeting, work command, Markdown, long response, code/table/quote/Hindi, image, audio failure, partial error, plus 360/440/640 panels in both appearances and settings/accessibility fixtures.
- [x] Independent visual review of these fixtures, including scrolled bottom and visible image aspect.
- [x] Package tests, automated integration, full suite, unsigned Release, signed Debug.
- [x] Installed binary matches signed candidate; previous bundle retained; installed conversation and Settings draft preservation verified.
- [ ] Physical hover/scroll/focus/camera masking and shortcut/voice interruption acceptance of this revision.
- [ ] Multiple displays/Spaces/full-screen and actual OS accessibility/IME/VoiceOver modes.
- [ ] Live reasoning service steering acceptance (pinned protocol and deterministic fixture verified).

See full-design-acceptance.json for exact counts, hashes, install/backup paths and logs. Special code/media bursts and playback-timed cues are intentionally deferred; original Markdown remains visible.
