---
name: interaction-forensics
description: Review one completed, failed or interrupted Mac Voice Companion interaction end-to-end; diagnose semantics, CUA/tool delivery, UI state, screenshot vs AX and token/latency efficiency. Persist an evidence-backed report and machine-readable findings without changing app behavior.
---

# Interaction forensics — one interaction, complete evidence

Use this project-local skill to analyze **one particular Companion interaction or numbered CUA evaluation run**. This is a forensic review, not a computer-use executor, production fixer, or cross-interaction aggregation agent. Do not delegate, replay actions, touch personal apps, or modify production CUA/Companion code.

First read root AGENTS.md, ComputerUse/AGENTS.md, .agents/skills/diagnose/SKILL.md, and [the taxonomy](references/taxonomy.md). Reuse existing diagnostic readers rather than making a parallel instrumentation pipeline.

## 1. Identify one interaction

Obtain exact interaction ID or RUN-... benchmark ID. If only time or a description exists, use metadata-only `python3 scripts/diagnostics.py summary` then `interactions` and bounded `inspect` to identify the correct record. Do not confuse earlier runs with a new user report. For benchmarks read `evaluations/agent-lab/runs/<RUN_ID>/execution.md` and frozen `task.md`, verify the task SHA-256 and read its own success oracle.

Initialize a persistent case without overwriting older analysis:

`python3 .agents/skills/interaction-forensics/scripts/report.py init --interaction <ID> [--run <RUN_ID>]`

The reporter creates `evaluations/interaction-reviews/<ID>/report.md` and `findings.json`. The ID can be a native interaction UUID or benchmark RUN ID.

## 2. Reconstruct the complete evidence chain

Use `python3 scripts/diagnostics.py inspect --interaction <ID>`, `inspect --run <RUN_ID>`, and filtered `timeline` as applicable. Follow relevant correlation IDs with cursors until all material pages are read. See the existing [diagnostics inspection guide](../diagnose/references/inspection.md). Check collection health, truncation, dropped events, source/build/driver identity and timestamp alignment before drawing conclusions.

Reconstruct: user goal → context/target → model decision → tool call/arguments → JS wrapper → bridge/IPC → native validation/dispatch → UI effect → recovery → task stop. For each action distinguish **requested, admitted, dispatched, acknowledged, and independently observed**. A successful tool return does not prove a correct UI effect. Explicitly track `not_dispatched`, `dispatched` and `unknown` delivery and possible repeated effects.

Separate **observed evidence, source-supported interpretation, competing hypothesis, counterfactual proposal and unknown**. When a diagnostic path was not instrumented, lack of a record is not proof that an action did not occur.

## 3. Analyze all applicable dimensions

Use the full [review taxonomy](references/taxonomy.md); mark each dimension observed, suspected, not measured, or not applicable. The minimum review covers:

1. **Goal and natural semantics:** actual intent, coreference, app/site/thread, ambiguity, mismatch between model interpretation and user meaning.
2. **Semantic API surface:** natural phrases the model tried, missing or misleading aliases, parameter names, discoverability, unnecessary low-level indexing or pixels, unsafe normalization.
3. **Runtime/tool delivery:** argument validation, JS/evaluator errors, IPC, CUA driver, browser routing, focus, permission/signing, cancellation and timeout origins.
4. **AX/UI state:** stale tree and indices, wrong app/window/tab, popup, coordinates, changed layout, background versus foreground delivery.
5. **Recovery and goal stop:** redundant retry, uncertain effects, wandering, overaction, early stop, repeated observation and terminal success criteria.
6. **Observation choices:** AX versus screenshot versus hybrid, which representation actually exposed the target, capture scope and privacy cost.
7. **Efficiency:** measured tokens, input/output sizes, tool calls, screenshot count, AX snapshot count, model latency, native latency and avoidable steps.
8. **Oracle and privacy:** independently verified user outcome, evidence provenance, unintended effects and collection/retention gaps.

Analyze successful runs too; a completed task may still have material waste or semantic friction. Avoid inventing root causes where data supports only possibilities.

## 4. Propose testable improvements, not silent fixes

For a semantic alias proposal record: original natural phrase, intended canonical operation, app/window/target scope, required parameters, conflicting interpretations, refusal/stop boundary, supporting trace, expected gain and positive/negative regression tests. Aliases must not silently turn ambiguous text into an irreversible action.

For AX-versus-screenshot optimization, **never assume screenshots are automatically cheaper**. Compare recorded latency, payload/context size and real token usage if available. If not, label the savings unmeasured and propose an A/B test on the same safe fixture with the same independent oracle. Assess cropped screenshot, selective AX and hybrid strategies, including focus freshness and target confidence.

## 5. Persist the report as evidence grows

The case's report.md is the readable timeline, causal analysis and measurement log. The associated findings.json is a machine-readable handoff for a later, separately built reviewer.

### Processing status and duplicate-work protection

There are **two independent processing states**:

- **Whole report:** `review_status` is `unreviewed` (default), `in_review` or `reviewed`. This tracks whether a later consumer has considered the first-stage report, NOT whether the initial forensic analysis succeeded. Completing this first-stage analysis does not automatically mark the report `reviewed`.
- **Each finding:** `action_status` is `new` (default), `considered`, `accepted`, `implemented` or `dismissed`. Report status never automatically changes a finding. `implemented` requires a concrete code/change/test reference; `dismissed` requires a rationale. A finding can be reopened explicitly.

Keep the existing `status: proposed|validated|resolved|rejected` as the **evidence/regression lifecycle**. It is intentionally distinct from `action_status`: saying a change was implemented does not independently verify a regression or a resolved outcome.

The script mirrors status changes in report.md and findings.json, preserves timestamped histories, and maintains a Section 9 finding-status table. Per-case locks serialize competing writers. Duplicate findings within one interaction (same category and normalized summary) are rejected; the textual fingerprint is a hint across cases, not proof of shared root cause.

Get report inventory and filter actionable findings:

`python3 .agents/skills/interaction-forensics/scripts/report.py list`

`python3 .agents/skills/interaction-forensics/scripts/report.py list --review-status unreviewed`

`python3 .agents/skills/interaction-forensics/scripts/report.py list --action-status new`

`python3 .agents/skills/interaction-forensics/scripts/report.py show --interaction <ID>`

Mark consideration or implementation explicitly:

`python3 .agents/skills/interaction-forensics/scripts/report.py set-review-status --interaction <ID> --status reviewed --note "Reviewed case"`

`python3 .agents/skills/interaction-forensics/scripts/report.py set-action-status --interaction <ID> --finding IF-001 --status considered --note "API review pending"`

`python3 .agents/skills/interaction-forensics/scripts/report.py set-action-status --interaction <ID> --finding IF-001 --status implemented --reference "commit-or-test-reference"`

Consult existing finding IDs and their histories before proposing duplicate work. Old cases migrate in place on `init` without losing analysis; since earlier consideration cannot be reconstructed, migrated findings default to `new` and are not falsely marked implemented.

Append one traceable issue/opportunity at a time:

`python3 .agents/skills/interaction-forensics/scripts/report.py add-finding --interaction <ID> --category semantic_alias --confidence medium --evidence <source-ref> --summary "..." --proposal "..."`

Categories are defined in the taxonomy. Each finding requires an evidence pointer, competing explanation and test to promote a proposal to a validated fix. Record per-review dated revisions rather than overwriting contradictory older conclusions. Mark estimated token/latency savings as **hypotheses**, not measured reductions.

Validate the case: `python3 .agents/skills/interaction-forensics/scripts/report.py check --interaction <ID>`. The skill should report gaps frankly rather than manufacture tests, metrics or screenshots.

## 6. Privacy, retention and handoff

Start with metadata-only diagnostics. Never read or persist private chat bodies, clipboard contents, credentials, raw AX dumps, screenshots or audio without specific authorization. Do not upload local forensic evidence or execute actions in the reviewed app. Inspect only sanctioned task-only output.

Do not delete historical evidence automatically after a fix. Close or archive resolved cases only after regression verification, retaining the issue IDs, revisions, fix reference and a minimal nonsecret audit trail. Raw diagnostic expiration is a separate user-authorized retention policy. This skill does **not** implement the second-stage cross-run improvement agent.

## Completion

Return the case path, whether the user's goal was independently established, strongest supported failure/optimization, measured versus proposed savings and the next discriminating regression. A precisely documented evidence gap is a valid result.
