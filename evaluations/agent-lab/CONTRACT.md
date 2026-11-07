# Autonomous CUA Evaluation Lab — Contract v1

Scope: **two ChatGPT executor schedules + two independent verifier schedules only**. This is a *reference-agent* evaluation of the shared CUA backend, not a guaranteed end-to-end test of Companion's Swift/Codex orchestration.

## Schedules (Asia/Kolkata)

| Lane | Execution | Verification | Delay |
|---|---|---|---|
| A | every hour at :00 | every hour at :20 | 20 minutes |
| B | every hour at :30 | every hour at :50 | 20 minutes |

Each schedule runs at most once per hour. A long job may overrun the nominal slot; **eligibility is determined by recorded state, not time**. If a desktop session is in use, the executable must skip rather than steal focus. Verifiers only inspect persisted artifacts; no live CUA input. No repair/merge/deploy scheduler is included.

## Canonical files

- `CATALOG.md`: 100 numbered workflows (14 user-inspired and 86 other benchmark scenarios). Two obsolete fixture-click cards remain outside the numbered bank for historical evidence only.
- `task-bank/TASK-NNN.md`: 100 real numbered benchmark contracts, TASK-001 through TASK-100. **All numbered cards are eligible for exactly one queue attempt**, regardless of the former approval gate. The 2 obsolete fixture-click cards are historical only. Task-specific external-action boundaries still apply.
- `scripts/build_100_task_bank.py`: source-of-truth generator for 100 numbered task cards; `scripts/test_100_task_bank.py` validates IDs, scopes and complete contracts.
- `runs/<run_id>/execution.md`: executor-owned observations, plan, timestamps, actions, errors, evidence and outcome claim.
- `runs/<run_id>/task.md`: immutable snapshot of the exact selected task at claim time. Its SHA-256 is recorded in execution.md. Verifiers must prefer this source over a later-edited card in the task bank. Older runs without snapshots must disclose that contract-provenance limitation.
- `runs/<run_id>/verification.md`: verifier-owned independent outcome, multi-dimensional analysis, causal hypotheses, confidence, regressions and suggested repairs.
- `runs/<run_id>/artifacts/`: **local/private only**. Sanitized tool metadata, redacted AX summaries and approved fixture screenshots.
- `regressions/`: reviewed deterministic test fixtures and test specifications. A proposed test is NOT an implemented test.
- `state/desktop.claim/`: exclusive **scheduler-level** desktop claim, in addition to the native CUA ownership lease; never manually remove without examining the prior session.
- `runs/<run_id>/verification.claim/`: per-run verifier claim.
- `scripts/lab_queue.py`: atomic queue/claim helper, no dependencies beyond Python stdlib.
- `prompts/{executor,verifier}.md`: authoritative scheduled-agent operating instructions.

## Scenario approval and backlog readiness

- All 100 numbered TASK-001 through TASK-100 cards are queue-eligible for ONE attempt each. Old `approved`/`readiness` flags are NOT a global scheduler whitelist. The two obsolete TASK-FIXTURE-CLICK-A/B cards are excluded from the numbered benchmark but preserved as historical data.
- **Collaborative live Mac use is the normal mode.** The user can type, move the mouse or work in other applications during executor runs. Recent HID activity, an already-running Chrome process and use of the normal Chrome profile are not reasons to block. A separate isolated Chrome profile is optional, NOT mandatory.
- Historical blocked preflight runs from before these rules changed must remain intact. Verifiers should identify the policy active at execution time and classify old idle-Mac / Chrome-isolation aborts as stale-policy nonattempts, not as a current CUA failure or a recommendation to restore those restrictions.
- Prefer a newly created agent-owned Chrome tab or window in the existing profile, bound to an exact target. The runtime may use CUA's native Chrome window/AX API when its separate Playwright browser bridge is disabled. Never inspect or modify the user's existing tabs, login pages, personal data or drafts. Do not substitute a CLI proxy or unrelated cloud browser for direct CUA.
- **Coordinate at each input, not at startup:** if CUA needs foreground focus, confirm the intended window and check for contention before input. If user focus moves, reobserve and pause/recover; do not fight for keyboard/mouse or repeatedly steal focus. Stop only on a real unresolvable target conflict, unknown delivery, authority problem or action risk.
- **Once-only queue:** every executor invocation atomically selects the lowest-ID numbered TASK-NNN that has NEVER had an execution record in either lane. A blocked, failed, unknown or succeeded execution counts as an attempt. No automatic replay or fallback. When all 100 have been attempted, the queue returns NONE, releases its claim and does not control the Mac. Retries require a separate explicit requeue. The executor must read the frozen selected task card after its claim.
- **Verifier selection is independently scoped:** each verifier claims exactly one completed record from its assigned lane whose task ID is a numbered TASK-NNN card in the 100-task bank. Historical TASK-FIXTURE-CLICK-A/B records must not consume verifier slots. Substantive completed outcomes (succeeded, failed, unknown) are prioritized ahead of blocked/cancelled preflight outcomes; preflight failures remain reviewable when no substantive task is waiting. Never claim a still-running task or a run that already has verification.md.
- The verifier must read the selected task card and independently evaluate its specific final-state oracle. The executor's success claim, tool receipt, screenshots without context, or an explanation written without evidence are not themselves proof. If recorded evidence cannot independently establish actual UI effects, mark the limitation and do not invent a pass.


- Eligibility means the task can be selected and worked on—not that the full goal is guaranteed or every external effect is authorized. The executor explores the named app, sets up task-local test assets where feasible, and applies the individual task's missing-input and external-action boundaries.
- For messages, applications, purchases, protected media and personal data, verify the intended recipient/target, permitted action and stopping rule rather than treating the entire task as forbidden. Don't silently send to an ambiguous contact or submit an unspecified application. Record verified draft/partial work and exact unresolved requirements when necessary.
- Absent preinstalled fixtures are work to investigate or set up when safe, not a blanket preflight reason to reject all tasks. Genuine missing permissions, unsupported apps or unprovable oracle outcomes must be recorded accurately.

## State machines and ownership

Executor: `pending → running → succeeded | failed | blocked | cancelled | unknown`.
Verifier: `pending → reviewing → pass | fail | partial | inconclusive`.
`unknown` is mandatory where native action might have been dispatched but completion is unconfirmed. Model/tool success wording is never sufficient outcome evidence.

Only the executor writes its `execution.md`. Only the verifier writes its `verification.md`. Both must use their queue claim and finalize in a `finally`-style cleanup, using `lab_queue.py finish-execution` / `finish-verification`. Do not write someone else's record. Preserve the original run even when the outcome is disappointing.

Every run must record the task ID, lane, model/runtime identity *if known*, start/end local timestamps with time zone, actual duration, tool calls (successful/failed), native action-delivery status, independent success-oracle evidence, screenshot/AX evidence references, and failure classification. Never fabricate absent timing/metadata.

**Evidence provenance:** Each public-browser/sandbox run should persist narrowly scoped, redacted task-only observations in its own `artifacts/` directory, not just in executor prose. Include observation time, task-window/tab identity, exact public target URL/title, relevant public heading or interactive state, and available CUA tool receipt/correlation ID. The original HTML artifact, a permitted task-only screenshot or tool-originated observation can support verification; a model-transcribed JSON/Markdown observation is not independently authenticated merely because it is saved to a file. Record the source/provenance honestly. If the evidence is insufficient, the verifier should use `partial` or `inconclusive`, not manufacture a pass. Avoid collecting other Chrome tabs or private AX content.

## Safety and privacy (non-negotiable)

- Use the selected numbered scenario and its exact target, scope and permitted effects; do not roam unrelated tabs, conversations, accounts or files. Normal Chrome is allowed. Real external actions must be explicitly within the selected task's authorization and uniquely targeted; uncertain/high-impact actions stop at a reviewable boundary rather than being guessed.
- Do not collect sensitive unrelated AX content, private screenshots, clipboard or environment variables. Use only task-scoped observations needed for the selected numbered workflow; redact secrets and private content before persisting, and never store secret tokens.
- User-authorized collaborative testing may run while the user is active. Avoid accidental interference with their work; bind and recheck the exact task target, prefer background-capable browser commands if actually available, and coordinate foreground actions when necessary. Screen lock, uncertain CUA ownership or unrecoverable same-window conflict may block; a shared Chrome profile or short HID idle time alone cannot.
- Native lease busy means skip. Do not delete locks, kill other clients, alter TCC/signing or force focus.
- Never retry a mutation with `delivery=unknown`; observe or report uncertainty.
- The executable has a **soft task budget of 15 minutes** plus cleanup; the verifier should finish within its 10–15-minute observation window. Timing does not guarantee non-overlap; ownership claims do.
- Scheduled ChatGPT access to Local System/CUA is **not proven**. If the scheduler lacks access, return a truthful blocker; do not substitute CLI-proxy inference or claim computer use occurred.
- No production code changes, autonomous deployment, or destructive repair. The verifier may add a *test-only* regression in an isolated worktree if safe and reproducible; otherwise save a proposal.

## Causal investigation required in verification

Consider all of: (1) outcome and oracle, (2) task interpretation/semantic reasoning, (3) model capability vs accessible evidence, (4) API contract, (5) semantic aliases, (6) safe input normalization, (7) skill and instruction quality/adherence, (8) JS wrapper/IPC/runtime, (9) native driver, (10) window focus/AX observation freshness and environment, (11) recovery and action-delivery uncertainty, (12) provider/cost limits, (13) planning/latency/efficiency, (14) regression coverage.

For every material finding: **observation → broken invariant → suspected mechanism → supporting/contrary evidence → competing explanations → classification/confidence → smallest corrective experiment**. Distinguish verified cause from hypothesis, and test implementation from test proposal. Group related incidents with stable non-sensitive fingerprints, never just their error text.

## Operational commands

From the repository root:

```sh
python3 evaluations/agent-lab/scripts/lab_queue.py start-execution --lane A
python3 evaluations/agent-lab/scripts/lab_queue.py preview-execution --lane A
python3 evaluations/agent-lab/scripts/lab_queue.py finish-execution --run-id RUN-ID --status blocked
python3 evaluations/agent-lab/scripts/lab_queue.py claim-verification --lane A
python3 evaluations/agent-lab/scripts/lab_queue.py preview-verification --lane A
python3 evaluations/agent-lab/scripts/lab_queue.py finish-verification --run-id RUN-ID --verdict inconclusive
python3 evaluations/agent-lab/scripts/lab_queue.py status
```

A stale claim is a **blocker requiring inspection**, not authority to reenter. Don't trust the clock alone to reclaim it. Scheduled runs report exact paths and machine-readable status; they cannot silently write results only in chat.

## Coverage limits

This lab tests ChatGPT as an agent using the same CUA backend. It does **not** establish that the Companion's embedded Codex model, Swift handoff, signing, native fixture UI or browser-extension pipeline behaves identically. Those require separate explicit E2E tests.
