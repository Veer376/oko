---
contract_version: 1
run_id: RUN-ID
lane: LANE
task_id: TASK-ID
task_contract: TASK-CONTRACT
execution_outcome: EXECUTION-STATUS
status: pending
verifier: ChatGPT
started_at: null
verified_at: null
duration_ms: null
verdict: pending
confidence: unassessed
evidence_complete: false
regression_status: none
---

## Independent success oracle
- Expected outcome:
- Observed evidence:
- Evidence source and timestamp:
- Verdict: pass | fail | partial | inconclusive
- What remains unverified:

## Timing and sequence reconstruction
Timeline of attempted actions, observed application state, waiting, errors and recovery. Distinguish model/tool/network time; mark unavailable numbers unknown.

## Analysis matrix
| Dimension | Observation | Evidence reference | Classification / confidence |
|---|---|---|---|
| Task interpretation and semantic planning | | | |
| Model capability / visual reasoning | | | |
| API ergonomics and semantic contract | | | |
| Aliases and safe normalization | | | |
| Skill availability, clarity and adherence | | | |
| JS wrapper / transport / IPC | | | |
| Native CUA driver / delivery status | | | |
| Focus / AX freshness / environment | | | |
| Error recovery and stagnation | | | |
| Provider / rate limits | | | |
| Efficiency / excessive calls / output | | | |

## Causal findings
### Finding F-001
- Observation:
- Broken invariant:
- Hypothesis / likely owning component:
- Supporting evidence:
- Contrary evidence and alternate explanations:
- Classification: verified | probable | possible | unverified
- Confidence and rationale:
- Smallest discriminating experiment:
- Suggested correction type: model | skill | API alias | normalization | wrapper | driver | environment | provider

## Semantic and capability gaps
What the agent misunderstood; what information was available; whether missing capability, insufficient context, confusing interface, or actual infrastructure defect explains it. Avoid presenting a model inferiority claim from one uncontrolled run.

## Regression coverage
### REG-001
- Failure fingerprint (stable, sanitized):
- Associated runs:
- Reproduction preconditions and sanitized fixture:
- Assertion that must FAIL before a fix:
- Assertion that must PASS after a fix:
- Test path:
- Implementation: proposed | added-unrun | executed-failed | executed-passed
- Evidence of run and source revision:
- Safety / regression risks:

## Recommendation and limits
Minimal corrective experiment, expected impact, counterexample that would refute hypothesis, suggested owner. **Do not modify production source or claim patch deployment.**
