# Active ChatGPT schedules — 7 November 2026

Timezone: Asia/Kolkata. Each is hourly; executor lanes are staggered 30 minutes, verifier lanes are staggered 30 minutes. Verification begins 20 minutes after its lane's execution slot, and only consumes **completed, persisted** runs. A missed or delayed run is never guessed to have finished.

| Schedule | Clock minute | First intended IST run | Automation ID |
|---|---:|---|---|
| CUA Executor A | :00 | 2026-11-07 17:00 | Automation_cb520b7ecf9481918f2d5c3790656342 |
| CUA Verifier A | :20 | 2026-11-07 17:20 | Automation_8ef777ea7fa48191999f78c9df5d4cbb |
| CUA Executor B | :30 | 2026-11-07 17:30 | Automation_743fdb58bb5c8191ba0842d03843c282 |
| CUA Verifier B | :50 | 2026-11-07 17:50 | Automation_83080152d0948191ad7eea524eb2efee |

Each automation includes a fallback safety summary and references the authoritative prompt files in `prompts/`. The scheduler service acknowledged all four creations as enabled. The actual future Local System attachment, successful run delivery, and CUA access are **unverified until the first scheduled invocation**. Scripts never start CUA by themselves.

Inspect local state: `python3 evaluations/agent-lab/scripts/lab_queue.py status`.

Evidence from runs is local-only and gitignored. No native permission, installed app, external account or production Companion source changes are authorized. The user's Mac may remain in active use; the executor must NOT require an idle desktop or isolated Chrome profile. An actual unrecoverable CUA ownership/target conflict, locked desktop, ambiguous effect or access violation is a legitimate blocker.

## Expanded task selection (7 November 2026)

Both executors and verifiers read the 100 numbered task bank and preserve one task per invocation. All 100 tasks can be selected by either lane; the older three-task whitelist and preapproved-fixture requirement have been eliminated. Two legacy fixture-click cards are excluded. Normal Chrome and concurrent user activity are permitted; per-action target coordination and exclusive CUA controller ownership remain required. The executors select task IDs solely through the queue.

### Once-only execution selection

The queue picks the lowest-ID never-attempted numbered task from TASK-001 through TASK-100 using global history shared by both lanes. Previous blocked, failed, succeeded and unknown executions count as attempts. When all 100 tasks have been attempted, each executor reports NONE and does not control the Mac or create another run. Retries must be separately authorized/requeued rather than automatically repeated.

Read-only next-task preview:

    python3 evaluations/agent-lab/scripts/lab_queue.py preview-execution --lane A
    python3 evaluations/agent-lab/scripts/lab_queue.py preview-execution --lane B

## Independent-verifier selection and evidence

The verifiers claim only completed, unverified, numbered TASK-NNN runs in their respective lane. Old TASK-FIXTURE-CLICK-A/B runs remain in historical records but are excluded from queue selection. Actual task completions (succeeded, failed, unknown) take precedence over blocked/cancelled preflight runs; blocked user-workflow attempts are still reviewed when no substantive completion is waiting. Each verification.md now includes its exact task ID, task contract path and executor outcome, and its analysis must use that task's independent oracle—not a generic fixture click or the executor's unsupported success claim.

Each new execution claim also saves a frozen task.md copy and its SHA-256 in execution.md. Verifiers must use that frozen task rather than later changes to the bank; older records without a snapshot remain reviewable with an explicit provenance limitation.

### Historical environment failures versus current evidence

Blocked TASK-008/TASK-012 runs from before the collaborative-use correction were caused by old idle-desktop/isolated-profile assumptions and must stay historical. Later TASK-008, TASK-011 and TASK-012 runs succeeded in normal Chrome. A more recent TASK-008 verifier returned `partial` because the executor had not persisted independently inspectable Chrome evidence, **not** because Chrome isolation was absent. Active executor instructions require narrowly scoped, sanitized task-owned evidence files and distinguish such evidence from model-written claims. No private-browser screenshot or broad AX dump is required.

Dry-run selection without claiming or touching the desktop:

    python3 evaluations/agent-lab/scripts/lab_queue.py preview-verification --lane A
    python3 evaluations/agent-lab/scripts/lab_queue.py preview-verification --lane B
