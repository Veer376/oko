# Performance benchmarks

**Question:** Under a specified workload and build, how much time, CPU, memory, energy or other resource does an operation consume?

Existing pieces: `scripts/benchmark-codex-latency.py`, `Tests/CodexLatencyBenchmarkTests.swift` and `Tests/SpeechLatencyTests.swift`. These do **not** yet constitute a common-clock, voice-to-visible-Mac-effect benchmark.

For each measured cohort record the hardware, app/model/provider versions, warm/cold start, sample size, successful and censored/failed attempts, p50/p95, and the interval's clock owner. Never add independently measured process-local spans to invent an end-to-end latency. The corresponding metric definitions are in `Tests/Metrics/README.md`.
