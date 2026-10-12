---
name: diagnose
description: Investigate reported application failures, regressions, or missing diagnostic evidence; identify causal mechanisms and design targeted observations when evidence is insufficient. Use for debugging and diagnosis, not routine feature implementation or a broad engineering audit.
---

# Diagnose failures and evidence gaps

Objective: explain a reported failure from source and observable behavior, or make the next reproduction answer a specific unresolved question. A successful diagnosis may establish that the reported path is protected or that the evidence is insufficient.

Diagnosis is read-only by default. Follow the current task's authorization and repository contract for edits, deployment, live services, and hardware tests. Existing authorization remains valid within its scope; do not ask again for an already authorized action. This skill does not authorize fixes or instrumentation by itself.

## Establish the problem from first principles

- State the expected user-visible outcome and the invariant that must hold. Separate the symptom, directly observed facts, source-derived facts, and assumptions. A visible error label is evidence of a reporting path, not proof of its underlying cause.
- Locate the actual state/resource owner and follow the relevant calls, suspension points, external boundaries, and cleanup. Compare current source and build identity with the failing run; retain uncertainty when that identity is unavailable. Existing documentation and reference implementations supply context, not proof of current behavior.
- Form only plausible competing explanations supported by the artifacts or reachable code. Identify the observation that would distinguish them. For timing-sensitive paths, use the existing [flow-trace method](../audit/references/flow-traces.md); a source walk does not reproduce hardware or service behavior.

## Decide whether the evidence can answer the question

Start with `python3 .agents/skills/diagnose/scripts/diagnostics.py summary` from the repository root. Follow the returned interaction/RPC identifiers with `inspect`, then request only the relevant timeline page, subsystem, or artifact. Use cursors/filters instead of dumping files. Read [inspection commands](references/inspection.md) when choosing selectors, exporting, or handling incomplete evidence. If the inspected build predates this instrumentation, report unavailable evidence rather than infer absence of behavior.

Inspect available traces, snapshots, test results, and crash/performance evidence relevant to the failure. Check correlation, ordering, build/configuration identity, and capture completeness before interpreting missing events. Absence from a log proves absence of behavior only when that path was instrumented and capture was reliable.

Choose the next action based on what is known:

| Evidence | Next action |
| --- | --- |
| A reachable defect is demonstrated | Explain the causal chain and the smallest correction that restores the invariant; reproduce with a targeted test when feasible. Implement only within the authorized scope. |
| Existing evidence can distinguish the explanations | Analyze it or run the authorized targeted check before adding instrumentation or asking for another reproduction. |
| A decisive observation is missing | Record the evidence gap and propose the capture plan below. State that the cause remains unresolved. |

Reason from the required outcome and the actual mechanism. A retry, delay, fallback, or broader redesign earns its place only if evidence explains why it restores the invariant and what trade-off it introduces. A mitigation can be useful, but label its limits separately from a causal correction.

## Make an undiagnosable failure observable

For each material gap, specify a concrete plan:

- **Question:** which competing explanations cannot currently be separated, and what observation would separate them?
- **Capture point:** the responsible owner/boundary and the events or state transitions to observe. Reuse existing diagnostic mechanisms where they can answer the question.
- **Evidence contract:** minimal allowlisted fields, local correlation/ordering, and capture-health information needed to interpret the result. Respect the existing privacy contract; exclude credentials and raw user/provider content from ordinary diagnostics.
- **Operational cost:** bounded retention/volume and work outside real-time callbacks or latency-sensitive paths; define how temporary instrumentation is removed or retained if useful.
- **Verification:** a controlled fixture or targeted check showing the capture distinguishes the explanations, including cancellation or late events where relevant. Surface dropped events or collection failures rather than treating an incomplete capture as complete.
- **Reproduction:** the exact user steps, relevant environment, expected markers, how to collect the result, and what each outcome would imply. Prefer a controlled reproduction when it can answer the question without requiring the user to repeat live work.

Present this plan before requesting authorization for instrumentation or a live reproduction that is outside the current scope. When implementation is authorized, prepare and verify the diagnostic change before a deployment approval, then confirm the required capture is available before asking the user to repeat the interaction. Do not send the user through the same inconclusive reproduction without a new discriminating observation.

Record unresolved gaps and their proposed next action in the report; persist them in the project's pending-work record when writes are in scope. Reassess the hypotheses after new evidence arrives. If the capture still cannot discriminate, explain why and revise the observation rather than guessing a cause.

## Report and verify

Return the observed symptom, invariant, evidence with source/artifact locations, confidence in the causal explanation, and the next justified action. Distinguish confirmed behavior, hypotheses, and untested external behavior. Include an evidence-gap/capture plan only when needed.

For an implemented correction, verify the reported failure path and relevant normal/cancelled flows, and state what each check proves. A passing mock test is not signed-hardware acceptance; a disappearing symptom alone is not proof of the cause. Keep broad architectural review in `$audit` and symptom-specific investigation here.
