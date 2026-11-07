# Autonomous CUA Evaluation Lab — Contract v1

Scope: **two ChatGPT executor schedules + two independent verifier schedules only**. This is a *reference-agent* evaluation of the shared CUA backend, not a guaranteed end-to-end test of Companion's Swift/Codex orchestration.

## Schedules (Asia/Kolkata)

| Lane | Execution | Verification | Delay |
|---|---|---|---|
| A | every hour at :00 | every hour at :20 | 20 minutes |
| B | every hour at :30 | every hour at :50 | 20 minutes |

Each schedule runs at most once per hour. A long job may overrun the nominal slot; **eligibility is determined by recorded state, not time**. If a desktop session is in use, the executable must skip rather than steal focus. Verifiers only inspect persisted artifacts; no live CUA input. No repair/merge/deploy scheduler is included.

## Canonical files

- `CATALOG.md`: 100-task catalog (14 user-inspired workflows, 84 original benchmark-inspired scenarios, 2 established native fixture tests).
- `task-bank/TASK-*.md`: 100 scenario contracts. **Only cards with `approved: true` are eligible for unattended execution**. 95 are unapproved pending safe environment setup and independent-oracle provision; three public/sandbox user workflows are approved for an attempt only after runtime isolation checks. Account-facing actions require separate explicit authorization.
- `scripts/build_100_task_bank.py`: source-of-truth generator for the 98 new scenario cards, and `scripts/test_100_task_bank.py` validates their structure and gating.
- `runs/<run_id>/execution.md`: executor-owned observations, plan, timestamps, actions, errors, evidence and outcome claim.
- `runs/<run_id>/verification.md`: verifier-owned independent outcome, multi-dimensional analysis, causal hypotheses, confidence, regressions and suggested repairs.
- `runs/<run_id>/artifacts/`: **local/private only**. Sanitized tool metadata, redacted AX summaries and approved fixture screenshots.
- `regressions/`: reviewed deterministic test fixtures and test specifications. A proposed test is NOT an implemented test.
- `state/desktop.claim/`: exclusive **scheduler-level** desktop claim, in addition to the native CUA ownership lease; never manually remove without examining the prior session.
- `runs/<run_id>/verification.claim/`: per-run verifier claim.
- `scripts/lab_queue.py`: atomic queue/claim helper, no dependencies beyond Python stdlib.
- `prompts/{executor,verifier}.md`: authoritative scheduled-agent operating instructions.

## Scenario approval and backlog readiness

- Five eligible evaluation candidates: TASK-008 (Chrome public MDN), TASK-011 (local Cloudflare interactive artifact in Chrome), TASK-012 (public GitHub plus authorized nonsecret project docs), TASK-FIXTURE-CLICK-A and TASK-FIXTURE-CLICK-B. The other 95 tasks remain gated.
- Public/sandbox execution is not authorized to browse personal Chrome profiles or use logged-in accounts. The executor must establish a dedicated isolated Chrome environment, confirmed desktop idle/unlocked status and CUA lease. If these cannot be established, report blocked and stop without touching the desktop.
- The queue rotates across approved candidates by previous run counts, including blocked runs. Each scheduler must read the exact task card before beginning; its stale prompt summary is not a substitute.


- `approved: false` with `readiness: needs_fixture` means the task is **designed, not runnable**; it requires a dedicated disposable fixture with deterministic setup, reset and independent final-state oracle. The queue must ignore it.
- `approved: false` with `readiness: approval_required` indicates user-facing workflows involving accounts, messages, checkout, job applications, copyrighted video or private ChatGPT data. A scenario card never constitutes authorization to perform these actions on a live account. Build a simulated equivalent first; live use requires explicit per-action approval and new boundaries.
- `approved: true` applies to three strictly scoped public/sandbox tasks and the two pre-existing signed native fixture smoke tasks, which still require that the fixture, oracle and desktop be available at execution time.
- Do not let a full benchmark catalog force a scheduler to do unsafe work. A truthful `blocked`/no-eligible-task run is preferable to pretending the 100 tasks have been automated.
- Editing a scenario or generating a new task must never implicitly toggle `approved`; review a specific scenario, test its disposable fixture/oracle, then explicitly mark it ready.

## State machines and ownership

Executor: `pending → running → succeeded | failed | blocked | cancelled | unknown`.
Verifier: `pending → reviewing → pass | fail | partial | inconclusive`.
`unknown` is mandatory where native action might have been dispatched but completion is unconfirmed. Model/tool success wording is never sufficient outcome evidence.

Only the executor writes its `execution.md`. Only the verifier writes its `verification.md`. Both must use their queue claim and finalize in a `finally`-style cleanup, using `lab_queue.py finish-execution` / `finish-verification`. Do not write someone else's record. Preserve the original run even when the outcome is disappointing.

Every run must record the task ID, lane, model/runtime identity *if known*, start/end local timestamps with time zone, actual duration, tool calls (successful/failed), native action-delivery status, independent success-oracle evidence, screenshot/AX evidence references, and failure classification. Never fabricate absent timing/metadata.

## Safety and privacy (non-negotiable)

- Use ONLY approved native fixtures, disposable local artifacts or read-only public websites in an isolated Chrome profile. Never touch private browser tabs, real WhatsApp or messaging, email, banking, job submissions, user accounts, credentials, private files, purchases or other external side effects.
- Do not read sensitive AX content, private screenshots, clipboard or environment variables. Restrict screenshots/AX logs to approved fixtures, public pages and disposable local artifacts; redact before persisting, and never store secret tokens.
- Never control a desktop being actively used. If active use, screen lock, authority or isolation cannot be established, finalize `blocked`.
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
python3 evaluations/agent-lab/scripts/lab_queue.py finish-execution --run-id RUN-ID --status blocked
python3 evaluations/agent-lab/scripts/lab_queue.py claim-verification --lane A
python3 evaluations/agent-lab/scripts/lab_queue.py finish-verification --run-id RUN-ID --verdict inconclusive
python3 evaluations/agent-lab/scripts/lab_queue.py status
```

A stale claim is a **blocker requiring inspection**, not authority to reenter. Don't trust the clock alone to reclaim it. Scheduled runs report exact paths and machine-readable status; they cannot silently write results only in chat.

## Coverage limits

This lab tests ChatGPT as an agent using the same CUA backend. It does **not** establish that the Companion's embedded Codex model, Swift handoff, signing, native fixture UI or browser-extension pipeline behaves identically. Those require separate explicit E2E tests.
