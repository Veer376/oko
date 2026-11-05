# Metrics and reportable claims

**A metric is not a test.** It is a defined measurement computed over a named cohort with an explicit denominator. Each snapshot should specify: app/build identity, environment, input dataset hash, date, scenario population, excluded or inconclusive cases, measurement method, and limitations.

| Metric | Definition / caution |
| --- | --- |
| Verified scenario success rate | Pass / all submitted scenarios, **including** inconclusive in denominator |
| Task success rate | Independently completed **real-world** goals / attempted tasks; **not available yet** |
| Trace completeness | Complete joined interactions / evaluated interactions; separate from correctness |
| Wrong-target rate | Independently verified unintended mutations / attempted targeting actions |
| Recovery rate | Independently verified fresh authorized operations after a failure or Stop / recovery trials |
| Process-local latency p50/p95 | Measured elapsed intervals within one clock/process, include sample `n` and cohort |
| End-to-end voice-to-effect latency | Requires a separately instrumented common-clock measurement; **not established by summing app/backend spans** |
| Crash / timeout / replay rate | Event count per explicit opportunity count and test environment |

See [verified controlled baseline](baselines/2026-11-03-signed-fixture.json). **Resume use:** it is defensible to say the diagnostic join achieved 16/16 complete traces on a 16-interaction signed-app test cohort, and that the independent evaluator identified three failed scenarios. It is **not** defensible to present 81.25% as MVC's overall Mac task success rate or imply statistically established reliability from 16 trials.
