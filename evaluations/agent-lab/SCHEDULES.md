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

Evidence from runs is local-only and gitignored. No native permission, installed app, external account, or production Companion source changes are authorized by these schedules. Execution will correctly record `blocked` if the necessary isolated Chrome profile, signed fixture, independent oracle, idle-desktop confirmation or CUA ownership is missing.

## Expanded task selection (7 November 2026)

Both executor and verifier saved automation prompts were updated to read the 100-task bank, not restrict work to native click fixtures. Approved safe scenarios: TASK-008 public MDN explanation, TASK-011 local Cloudflare interactive artifact, TASK-012 public GitHub relevance review; two signed native fixture smoke tasks remain in rotation. Other 95 require separately verified fixtures/approval. Actual scheduled CUA access and Chrome isolation are still subject to verification on each run.
