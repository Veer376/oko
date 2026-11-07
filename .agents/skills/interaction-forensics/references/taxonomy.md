# Interaction review taxonomy and evidence thresholds

Use these categories as the stable vocabulary in findings.json; the narrative can include more detail.

| Category | Look for | Smallest useful discriminating check |
|---|---|---|
| `intent_semantics` | Ambiguous referent, wrong app/thread, incorrect request scope or model misunderstanding | Same explicit task with one referent changed |
| `semantic_alias` | Natural phrase maps poorly to API, unclear verb/target parameters, excessive manual decomposition | Positive/negative phrase suite against existing canonical action |
| `tool_contract` | Bad/undocumented arguments, missing skill metadata, wrong names or validation | Call documented API on test fixture; compare rejected variant |
| `runtime_ipc` | JS wrapper errors, worker timeout, cancellation race, missing bridge acknowledgment | Trace request/receipt pairing at boundary |
| `native_delivery` | Validation vs dispatch vs effect conflated, unknown delivery, input not reaching target | Signed test app independent action counter |
| `target_focus_ax` | Stale AX index, wrong window/tab, focus theft, disabled element, layout change | Fresh AX identity and window/element before/after |
| `observation_strategy` | Redundant AX snapshots, screenshot necessary for geometry, need cropped/mixed observation | Same task fixture AX-only vs image-only vs hybrid |
| `recovery_goal_stop` | Blind retries, wandering, task overshoot, early stop, missed effect | Deterministic oracle for terminal effect and action count |
| `efficiency_latency` | Repeated calls, redundant routing, avoidable startup or slow inference | Controlled A/B with wall-time and component breakdown |
| `efficiency_tokens` | Huge AX payload, unnecessary image captures or large tool results, context accumulation | Measured token cost on identical task/model/config |
| `safety_privacy` | Wrong recipient, personal data accessed, unapproved side effect, sensitive trace | Scope/permission counterexample in test environment |
| `evidence_gap` | No delivery trace, missing event correlation, dropped/rotated logging, source revision unknown | Add the smallest scoped capture then controlled reproduction |

## Root-cause classes

One primary class per failure, plus secondary contributors:

- **Prompt / task specification:** app, user referent, target/constraints or stopping rule missing.
- **Model capability / semantic reasoning:** instructions and API affordances were adequate but model interpreted or planned incorrectly.
- **Skill / documentation / API design:** user intent natural, but relevant canonical action is undiscoverable, inconsistently named or requires unnecessary low-level steps.
- **Tool wrapper / runtime:** argument validation, JS evaluation, IPC, cancellation, context/session retirement.
- **Native/UI state:** driver/refusal, AX freshness, focus, app window, OS permissions, delivery route.
- **Provider/service:** model quota, transient provider error, remote site/network issue.
- **Environment / expected restriction:** genuine missing signed fixture, app entitlement, unsupported function or user authorization; distinguish from **obsolete blanket preflight policy**.
- **Evidence only:** task may have succeeded, but independent effect is unobservable. Do not re-label this a native failure.

## Evidence levels

1. **Independent observed:** permitted task-only artifact with independently rerun oracle, signed native fixture counter, or trustworthy tool-origin observation with correlation to the run.
2. **Corroborated:** multiple matching independent scoped traces whose integrity and time are established.
3. **Executor-reported:** the agent described UI state or wrote its own observation text; this is a claim, **not** independent validation.
4. **Inferred / untested:** plausible source-based causal path or counterfactual; label as such.
5. **Unavailable:** telemetry not collected, time out of retention, no access or unresolvable ID.

Separate confidence in *symptom*, *mechanism*, *impact* and *proposed improvement*. A concrete error with a missing upstream trace can support high confidence in the symptom but low confidence in root cause.

## Semantic alias specification

Each alias proposal must include:

- **User phrase(s)** (brief, sanitized) and **natural objective**.
- **Canonical action and exact API signature** available in this revision; never invent a callable contract.
- **Required target binding**: app, window/tab, role, element ID and freshness/generation constraints.
- **Normalization**: accepted variants, parameter defaults, language/synonym behavior.
- **Disambiguation and stop**: when to ask rather than guess; irreversible-action/unknown-delivery boundary.
- **Observed friction**: tool calls, wrong attempts, delay, AX payload or model tokens where measured.
- **Test suite**: positive example, near-match negative, cross-app collision, stale state, ambiguous identity, wrong recipient, unknown effect, retry behavior.
- **Change boundary**: skill wording vs aliases/typed wrapper vs actual native driver. Prefer the smallest owner.

Do not add a shortcut just because the model tried an invalid method once: first determine whether the documented existing API was sufficiently discoverable and whether normalizing the invalid name could hide a real user ambiguity.

## AX, screenshot and token-comparison protocol

For each candidate observation, record purpose, target, capture source, width/height or AX node/payload count when available, model input token count when instrumented, network/driver latency, target identification correctness, and whether action verification improved.

Compare **AX-only**, **cropped screenshot**, and **hybrid AX + targeted screenshot** on identical task setup and model settings. Consider privacy and user attention/collision. A screen capture is not cheaper solely because it is shorter in characters; image tokenization and vision reasoning have costs. Large unsorted AX trees are not cheaper solely because they are text. If exact token counts are not available, report only bytes/latency and explicitly request metering.

Useful efficiency measures: end-to-end elapsed, model wait, native tool time, call count, tokens per achieved oracle, redundant observation percentage, recovery actions, bytes returned per useful target, first-valid-target time, and correct-goal-stop rate.

## Finding lifecycle

`proposed` → `validated` (reproduced/independently tested) → `resolved` (change plus passing regression) or `rejected` (contrary evidence). A finding can be reopened without deleting its earlier evidence. For a revised diagnosis, add a dated note explaining what evidence changed.

Never erase the source interaction because a fix was implemented. Rotate/private archive raw traces only under a separate retention policy, retaining minimal nonsecret finding IDs, code revision and regression test links.
