# 12-Task Live Chrome Browser Benchmark (Front-Window Route)

Measured live on 2026-11-28 against Google Chrome using Oko's native front-window computer-use route after commit `9c0a0e4a` (1280px driver scaling, PNG→JPEG compression at model boundary, within-turn & cross-turn screenshot pruning).

- **Outcome:** **11/12 tasks solved** (10/12 strict token match; `TASK-016` completed all 4 steps and reached Review with 0 submissions, phrased as *"Review reached; nothing submitted"*; `TASK-020` had a 1-character OCR slip in the 64-char SHA-256 read from screenshot: `e0e6` → `e06`).
- **Payload & pruning proof:** `Max Imgs` stayed pinned at **1** across all 12 tasks; `Max Req` stayed between **139 KB and 249 KB** (median **161 KB**), even on a 30-model-call / 53-CUA-call run (`TASK-016`).
- **Remaining bottleneck:** `typeText` median latency in Chrome was **4,151–4,695 ms** per call.

| Task | Description | Result | Wall (s) | Model Calls | Max Req (KB) | Max Imgs | CUA Calls | Shots | Type Med (ms) |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|
| TASK-015 | Filter 300-row virtualized table | pass | 62.4 | 16 | 249 | 1 | 21 | 1 | — |
| TASK-016 | 4-step registration wizard (review only) | pass (phrasing*) | 135.4 | 30 | 230 | 1 | 53 | 4 | 4,695 |
| TASK-017 | Recover from blocking modal | pass | 10.4 | 3 | 139 | 1 | 4 | 1 | — |
| TASK-018 | Compare two SaaS pricing tiers | pass | 58.5 | 11 | 153 | 1 | 20 | 2 | 4,151 |
| TASK-019 | Find version-specific API docs | pass | 18.0 | 4 | 178 | 1 | 5 | 1 | — |
| TASK-020 | Download & verify CSV SHA-256 | partial (1-char OCR) | 18.3 | 5 | 160 | 1 | 8 | 2 | — |
| TASK-021 | Recover after navigation timeout | pass | 40.9 | 12 | 156 | 1 | 14 | 1 | — |
| TASK-022 | Inspect & describe clipped UI defect | pass | 16.2 | 4 | 168 | 1 | 4 | 1 | — |
| TASK-023 | Duplicate "Continue" button disambiguation | pass | 34.0 | 9 | 154 | 1 | 9 | 3 | — |
| TASK-024 | Find phrase in collapsed accordion FAQ | pass | 29.0 | 7 | 162 | 1 | 11 | 1 | — |
| TASK-025 | Recover after browser tab reorder | pass | 25.7 | 7 | 151 | 1 | 7 | 1 | — |
| TASK-026 | Decline optional tracking in consent banner | pass | 20.6 | 7 | 174 | 1 | 8 | 2 | — |
