---
contract_version: 1
run_id: RUN-ID
lane: LANE
task_id: TASK-ID
task_title: TASK-TITLE
task_contract_snapshot: task.md
task_contract_sha256: TASK-SHA256
status: pending
executor: ChatGPT
model: unverified
backend: direct-cua
created_at: TIMESTAMP
started_at: null
finished_at: null
duration_ms: null
repo_commit: null
cua_runtime_commit: null
native_driver_version: null
skill_version: null
desktop_control: not_acquired
oracle_result: unknown
reported_outcome: unknown
---

## Objective and expected final state
Reference the approved task file and repeat its independent oracle.

## Initial state and authorization
Record the task-owned app/tab/window, authorized scope, existing user activity if relevant, and permitted effects. **Normal Chrome and active human Mac use are allowed**. Never require an idle desktop or separate browser profile. Check actual per-action target contention and exclusive CUA ownership, not blanket environmental isolation.

## Brief execution plan
Write a plan **before** beginning input.

## Actual event timeline
| Timestamp (IST) | Phase / operation | Result / error | Delivery status | Duration ms | Evidence ID |
|---|---|---|---|---|---|

## Diagnostics and observations
- Tool calls total / passed / failed:
- Native actions dispatched / completed / unknown:
- Agent elapsed / tool elapsed / provider delay (only if observable):
- Sanitized persisted *task-only* evidence paths, hashes, source/tool receipts and timestamps:
- What evidence is independently inspectable vs transcribed by the executor:
- Irreversible or uncertain effects (if any):

## Recovery
List each attempted recovery and whether it changed evidence; do not invent native cancellation.

## Final state and independent-oracle evidence
Describe the actual selected task's final state versus its oracle. Cite timestamped task-only observations with persisted artifact paths. Distinguish observable CUA effects from helper receipts with actualDelivery=unknown and from model-authored claims. If no inspectable independent evidence exists, disclose this instead of upgrading an executor assertion to a verified pass.

## Executor's response
What actually happened, remaining uncertainty, next recommended investigation. This is a claim, **not** the verifier verdict.
