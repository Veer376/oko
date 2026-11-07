# Historical blocked-task resolutions — supervising audit

Date: 2026-11-07, Asia/Kolkata. The supervising assistant reviewed existing execution and verification records and independently executed policy, queue and saved Cloudflare-HTML logic tests. Original blocked records and their verdicts were not modified. This is NOT a delegated-verifier report.

## Historical blocks and replacements

| Old blocked run | Task | Historical cause | Later relevant outcome |
|---|---|---|---|
| RUN-20261107T165947-A-e5a04ec4 | TASK-011 Cloudflare | Obsolete signed-fixture assumption | RUN-20261107T180550-A-75d562c7 and RUN-20261107T182542-B-5f78f820 saved Cloudflare artifacts and report direct CUA interaction in normal Chrome. Both artifacts passed independent script/state tests. |
| RUN-20261107T171351-B-f26714f4 | TASK-008 MDN HTTP | Obsolete desktop-idle/profile requirement | RUN-20261107T175834-A-0bfb18e9 and RUN-20261107T183646-A-751bc2fe report direct Chrome navigation and grounded explanations. An earlier independent verification rated the first replay PARTIAL because native observations were not persisted. |
| RUN-20261107T173054-B-27870aa3 | TASK-012 GitHub | Obsolete separate-profile/idle-desktop requirement | RUN-20261107T180731-A-3028c5f2 reports GitHub inspection and star recommendation without mutation. RUN-20261107T183152-A-37fc2885 is a later UNKNOWN run: repository loaded, but license/README navigation could not be verified. |
| RUN-20261107T170654-A-8d29aa51 | old fixture click A | Missing signed test executable/counter oracle | Remains disabled. Not a user-facing TASK-NNN workflow; no basis to mark completed. |
| RUN-20261107T174530-B-286cffce | old fixture click B | Missing signed test executable/counter oracle | Remains disabled. Not a user-facing TASK-NNN workflow; no basis to mark completed. |

## Independent test results

- Policy regression PASSED: active Chrome, active user and no special profile permitted; approved tasks and provenance rules checked.
- Queue regression PASSED: atomic controller claim, lane isolation, exclusion of obsolete fixture runs, success-first verifier selection and frozen task snapshot.
- Bank validation PASSED: 100 unique tasks, three currently approved public/sandbox candidates and 97 gated definitions.
- Cloudflare HTML tests PASSED for both retained TASK-011 files: all four stages present; cache hit, WAF block and cache miss produce the expected different routes. This validates saved HTML behavior in a synthetic DOM, NOT historical CUA click delivery.

## Current gaps and corrections

- The old idle-Mac/isolated-Chrome blocks were genuine **historical policy errors**, not evidence of native CUA failure. The current contracts and all four saved automation prompts permit collaborative Mac use and a task-owned tab/window in the existing Chrome profile.
- A Chrome task needs persisted, task-only evidence with provenance. Model-authored observation notes improve auditability but are not independently authenticated native telemetry. If real native evidence is missing, a verifier should return partial/inconclusive, not pass.
- A newer TASK-012 replay demonstrated an unsupported getAXState(max_elements) facade argument and a changed address bar without verified new AXWebArea content. Executor instructions now warn against the unsupported option and require a loaded-page readback.
- New task claims freeze task.md and its SHA-256. Historical runs predating snapshots cannot prove their exact task-card version at execution time.
- One Local System verifier subagent was invoked to independently audit all historical blocks and replays. Its reply readback reported readback_blocked / turn_roles_unproven. No verified final subagent verdict or report had been returned when this audit was written. The requested delegated report path is reports/blocked-runs-independent-verification-20261107.md; do not claim that report exists until confirmed.

## Disposition

The three actual user-origin workflows TASK-008, TASK-011 and TASK-012 have later executor-success evidence in normal Chrome. TASK-011 has independent saved-artifact behavior validation. No old blocked execution was overwritten or relabeled. The original missing native fixtures remain disabled and excluded from verifier task queues. Independent outcome verification of native UI delivery remains limited by the saved evidence, not by Chrome isolation.
