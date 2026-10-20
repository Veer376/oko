# Native coverage map

Updated 20 October 2026. This inventory covers **85 native variants and 20 cross-stage reliability variants** from `resources/reference-experiments.json`. Cross-stage means `repl.deadlines` plus `lifecycle.stop`, `lifecycle.disconnect` and `lifecycle.clients`; browser/host stages and the other REPL families are outside this 105-row slice. The exact IDs and paths are in [the machine-readable map](../resources/native-coverage-map.json).

**Coverage is not acceptance.** Historical paired results, candidate-only checks and existing code do not promote a variant. The selected runtime, transport, configuration, signed helper and fixture require one exact v2 identity; the acceptance ledger validates the frozen corpus independently of summary claims. The old CLI campaign, daemon timing cohort and corrected daemon error-code build remain distinct.

This producer/evidence inventory was frozen before the completed [20 October checkpoint](NATIVE_CHECKPOINT_2026-10-20.md). That checkpoint adds 53 corrected-helper identity discovery passes, 39 native and 34 host regression assertions, and a newly accepted value scenario with 10 exploratory/30 final pairs. Its ledger remains 1 matched, 4 unavailable and 80 unresolved native variants. The frozen machine map is retained as inventory provenance; its evidence-presence groups are not a live acceptance ledger.

## Current inventory

| Classification | Variants | Meaning |
| --- | ---: | --- |
| candidate_only | 35 | Related signed-fixture or unit mechanism evidence exists; full variant may remain unexercised. See candidate_support scope. |
| missing_runner | 39 | No complete paired producer or verified direct candidate evidence identified; related family runner is not equivalent to coverage. |
| paired_historical | 24 | Retained reference/candidate comparisons exist; their old version, discovery depth or capture limitations do not establish current acceptance. |
| hardware_settings | 3 | Physical hardware or explicitly unchanged global setting blocks the declared scenario. |
| unsupported | 4 | Public provider explicitly refuses this option; underlying native code presence does not make it supported. |

These evidence-presence groups differ from acceptance-ledger classifications. **79 rows still lack a dedicated paired producer**, including hardware/unsupported rows and rows with partial candidate evidence; twelve have discovery producers without final cohorts, thirteen have historical paired producers, and one has an existing case without a verified pair. These counts describe runner readiness, not extra variants.

Candidate-only includes partial unit support. It does **not** mean every complete catalog scenario ran successfully. `missing_runner` means missing complete evidence/producer, not a demonstrated implementation defect. Related runners are indexed at family level; individual rows retain their narrower status.

## Identity discovery checkpoint

The new `scripts/native-identity-discovery.mjs`, `scripts/lib/native-identity-trial.mjs` and checker tests provide bounded discovery for `sibling_switch`, `closed_window`, `restarted_pid` and attached `modal_sheet` (mapped to catalog `native.identity.sheet`). Availability is not acceptance. `scripts/freeze-native-candidate.mjs` supplies the candidate freeze boundary.

Coordinator-reported retained discovery: candidate closed-window and restarted-PID checks are 10/10 each, with unchanged fields and late input. Candidate sibling-switch is 0/1: it safely refused instead of acting on the retained target. Reference sibling-switch is 1/1; reference closed-window is 0/1 because hidden retained B mutated without an error; reference restarted-PID is 1/1 refusal. These are version-scoped discovery facts, not a final paired corpus; the reference failure remains a reported safety difference. Attached-modal-sheet live results remain absent. A native correction is in progress and unverified; this map claims no fix.

## Priority batches

1. **Target identity and observations (31 variants).** Inventory/partial failure, sibling/window/PID identity, sheets/ambiguity, eight stale-target cases, AX/image/diff/index consistency, geometry and covered/minimized/off-Space capture. Reuse the refetch and full-image observation producers; add missing scenarios rather than treating source presence as tests. Only focused-A observation has retained paired evidence in the inspected summary; focused-B support in the runner is not a pass. Keep physical secondary/negative-origin display cases blocked while hardware is absent.
2. **Lifecycle faults (20 cross-stage variants).** Exercise queued/admitted deadlines, lost replies, native Stop acknowledgement/cleanup/fresh generation, EOF/signals, evaluator/helper crashes and client contention. Signed Stop and host-pipe tests support existing mechanisms; real simultaneous clients, helper-crash recovery and full reference distributions remain open. Unit substitutes and injected transport failures must retain their explicit scope.
3. **Native breadth (54 variants).** Click/key/scroll/drag routes and options, UTF-16 selections/value, rich/compound clipboard behavior, secondary actions and background/foreground policy. Reuse the 13-case cohort and signed safety runners; add complete oracles for variants they currently only touch indirectly. Report cold rich-paste samples separately, retain recovery latency misses and never relax exact targeting to satisfy timing.

Each deterministic scenario needs ten exploratory pairs followed by thirty final pairs on frozen builds, healthy target-side captures, no wrong-target mutation/replay/input leaks, and published success counts and median/p95 latency. Shared targeting, input or lifecycle changes require the planned stage rerun. Explicitly unavailable capabilities and environment blocks do not waive the original full-stage requirement.

## Explicit gaps

- **Unsupported:** modifier-assisted clicks, timed click holds, timed key holds and fractional indexed scroll. These refuse before dispatch; implementing them is a scope/contract change, not merely adding tests.
- **Hardware/settings:** physical secondary display, negative display origin and an authorized alternate keyboard layout. No synthetic-only check replaces physical acceptance.
- **Permission revocation is uncatalogued:** independent Accessibility/Screen Recording loss, admitted/retained work, cleanup and fresh authorized recovery need scenarios. This inventory does not authorize changing TCC or global settings.
- **Representative apps are uncatalogued:** disposable AppKit and Chromium/Electron documents plus menu/responder/Catalyst cases. The fixture does not establish broad app compatibility.

## Evidence and boundaries

[Native milestone results](NATIVE_MILESTONE_1.md) summarize historical evidence and current limits. The machine map records optional local summary indexes without embedding reference bundles, raw captures, secrets or generated evidence. All listed code/test/runner paths were checked to exist when this map was written. No live UI, app restart, build/signing change or acceptance promotion occurred while producing it.
