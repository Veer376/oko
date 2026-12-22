# Custom harness benchmark

**Status:** built on November 18, 2026. The baseline ran on November 19; the warm-up and continuation are next.

Oko moved from Codex to its own harness. This benchmark runs one fixed set of tasks through each version of it. Every speed or cost claim about the harness is then measured on the same tasks, on the same day, and can be traced to the change that caused it. It is also how step 8 of the [harness plan](../../HARNESS_PLAN.md#8-compare-and-switch) compares the two runtimes, so its results decide whether the harness becomes Oko's default.

A second benchmark lives beside this one: [screenshot size](screenshot-size/README.md) measures how small the picture of the screen can be before the model reads or points worse, and when an old one should leave the chat.

## History

What was measured before this benchmark, oldest first:

- **November 14.** The Codex sign-in token, sent straight to the Codex backend, reached first text in 1.10–1.88 s on 3 short prompts. This was the "direct subscription" result. It never used the Oko sign-in. ([route report](../../../evaluations/harness-latency-2026-11-18/REPORT.md))
- **November 16: the first benchmark** ([report](../../../evaluations/harness-latency-2026-11-16/REPORT.md)). It compared Oko's Codex mode with requests sent straight to the Codex backend. It used 12 small prompts: 6 one-sentence questions, 3 colored-shape images and 3 memory follow-ups. Each ran 5 times on gpt-6-luna at low effort, giving 180 samples.
  - Codex reached first text in about 5.3 s on a new conversation's first question, but in 1.4 s on a follow-up.
  - Direct requests took about 2 s on first questions and 1.6–3.0 s on follow-ups.
  - Codex's requests used a median of 13,922 input tokens, 64% of them cached. A lean Oko-style request used 1,432.
  - It did not use the Oko sign-in, the socket, tools or real conversations.
- **November 18: app diagnostics.** Simple voice turns on the harness, over HTTP, took a median 14 s from key release to first audio. In the Codex era, on gpt-6-sol at medium, they took 6.2 s. The questions differed, so the two numbers can't be compared directly.
- **November 18: route tests** ([report](../../../evaluations/harness-latency-2026-11-18/REPORT.md)).
  - Every HTTP request on the Oko sign-in spends about 1.5 s inside OpenAI before the model starts. A persistent socket pays that once.
  - "Hi!" reached its first word in a median 1.42 s on the socket, against 3.02 s over HTTP.
  - About 530 ms of every socket turn is fixed: the network plus OpenAI's setup.
- **November 18: the socket in the app** (commit a656530). Typed turns reached their first word in a median 2.85 s. Voice turns that day took a median 7.6 s from request to first word. Real questions carry a screenshot and history, so they are much slower than "Hi!". Neither figure compares Codex with the harness.

None of these ran the same tasks through Codex and the harness on the same day, so none of them shows how much faster or cheaper the harness is. That is the gap this benchmark fills.

## November 20 harness-only follow-up

Run the updated socket harness only: smaller/latest captures, developer-prefix instructions, connection-only shortcut preparation and bounded pre-response network retries. Use the original model, effort, tasks and repeats. Codex is not rerun. The saved November 19 results remain unchanged; the new run has its own `results.json`, report and dashboard, plus a `comparison/` folder with four separately dated setup columns. These are historical comparisons; different days, prompts and service conditions prevent causal attribution.

```bash
python3 scripts/benchmark-harness-tasks.py --live --setups harness-socket \
  --model gpt-6-luna --effort low --rounds 5 --conversation-rounds 3 \
  --compare-with docs/oko-harness/benchmark/results/2026-11-19-0856-live/results.json
```

Add `--compare-with BASELINE/results.json` to `--report-from NEW/results.json` to regenerate the comparison without another service call. Fixture or mismatched model/task/repeat/hold/hardware/OS inputs are rejected. Failed turns are retained; only completed turns contribute finish/first-word timings.

## Setups

| Setup | What it is | What it shows |
|---|---|---|
| Codex | Oko's Codex mode: the Codex app-server and the Codex sign-in | The starting point |
| Harness over HTTP | Oko's harness on the Oko sign-in, with the socket off | The move off Codex on its own. It is also what users get when the socket fails. |
| Harness on the socket | Today's harness (a656530) | What the socket bought |
| Harness, optimized | The socket plus the warm-up and continuation in [SPEED.md](../SPEED.md) | The end point |

- Every setup uses the same model and effort, set once for the run. The app's default is gpt-6-luna at low.
- All setups run on the same Mac and network, in one sitting. The order rotates every round, so a slow minute hits every setup.
- Oko is quit during a run, so the runner can use its sign-ins without racing the app.

## Tasks

There are twelve tasks of three kinds. Every turn carries a screenshot, as in the app. A task with no named input uses a plain made-up window, a grocery list. All inputs are made up: nothing uses the live screen, real accounts, or files outside the test folder. The test folder is called `benchmark-files` and sits in the work folder. The exact wording and checks are in [`tasks/`](tasks/).

**One question, no tools.** Each starts a new conversation.

| ID | The user says | Input | Passes if |
|---|---|---|---|
| Q1 | "Hi!" | None | A short greeting, with no tool call |
| Q2 | "What does this error mean, and how do I fix it?" | A dialog saying a file can't be opened without permission | It names the permission problem |
| Q3 | "Which unpaid invoice is the most overdue?" | A table of 6 invoices; an older one is already paid | It names INV-1042 |
| Q4 | "Explain how a bicycle's gears work in about 100 words." | None | 60–160 words, on topic |

**One question with tools.** Each starts a new conversation.

| ID | The user says | Input | Passes if |
|---|---|---|---|
| T1 | "How many PDF files are in the benchmark-files folder?" | The test folder: 20 files, 7 of them PDFs | It says 7 and ran a command |
| T2 | "What's the biggest file in the benchmark-files folder, and how big is it?" | The test folder | It names sales-2026.csv and ran a command |
| T3 | "Search the web: what's the latest stable version of Swift?" | None | It searched the web and gives a version number. The answer changes over time, so only that is checked. |
| T4 | "Why is this script failing? Check the script in the benchmark-files folder." | A Terminal window showing `backup.sh` failing | It finds the misspelled `$DESTINATON` and ran a command |

**Conversations.** Each is one conversation, turn after turn.

- **C1: 3 turns, text only.**
  - Turn 1: "I earn 50,000 a month. Rent is 18,000 and groceries are 6,000. How much is left?"
  - Turn 2: "If I save half of that, how much is it?"
  - Turn 3: "What share of my income is rent?"
  - Passes with 26,000, 13,000 and 36%.
- **C2: 4 turns, with a new screenshot each turn.**
  - Turn 1, an email from Priya asking to meet on Thursday at 3 pm: "Who sent this, and what do they want?"
  - Turn 2, a calendar with a design review from 2 to 4 pm that Thursday: "Am I free then?"
  - Turn 3, a spreadsheet: "What's the total in column C?" (4,850)
  - Turn 4, a blank new message: "Draft a two-line reply to that email."
  - Passes with the right sender, "not free", the right total, and a reply to Priya.
- **C3: 4 turns, with tools.**
  - Turn 1: "List the files in the benchmark-files folder."
  - Turn 2: "Which one changed most recently?" (meeting-notes.txt)
  - Turn 3: "What's in it?"
  - Turn 4: "Sum it up in one sentence."
  - Passes with the right file, and answers that mention the planted fact: the offsite moves to Lisbon.
- **C4: 9 turns.**
  - Turn 1 shows a flight booking, AL 418 to Lisbon at 07:40: "Remember these flight details."
  - Turns 2–8 ask short questions about the calendar, the email, the spreadsheet and the invoices. Two of them refer back to the flight.
  - Turn 9: "What were my flight number and departure time?"
  - Passes if each answer is right and turn 9 recalls both.

One pass through all 12 tasks is 28 turns.

## How a run works

- **A key press for every turn.** At the press, each setup does what Oko does on key down: the socket setups open or check the socket, and the optimized setup also sends its warm-up. The words arrive 2.1 s later, which is today's median hold.
- **A short-hold pass.** Once the optimized setup exists, the one-question tasks run 3 more times with a 0.7 s hold, about the shortest seen, on the socket and optimized setups. This finds the warm-up's worst case.
- **Repeats.** Each one-question task runs 5 times, and each conversation 3 times. That is about 100 turns per setup: about 300 for a baseline with three setups, and 400 with all four.
- **Plan usage.** A final run is about 500–600 model requests, more than twice the November 16 run's 250. If plan limits bite, drop to 3 repeats rather than splitting setups across days.
- **Stopping early.** A run stops when the plan's usage limit is reached, a sign-in fails, a setup fails its warm-up turn, or 6 turns in a row fail. The report says why and keeps every turn up to the stop.

## What each turn records

Everything comes from what the app itself sees: the runtime's events and Oko's own diagnostics. Each turn in `results.json` has:

- **Timing**, in milliseconds from the key release: waiting for key-down preparation, input sent, turn started, first tool, first word and finished. Key-down preparation is also timed from the press.
- **Every harness model call**, as Oko now records it in diagnostics (`harnessModelCall`):
  - the request size, the history items and images it carried, and their size;
  - socket or HTTP, whether the socket was reused, how long the call waited for it, and why any call fell back to HTTP;
  - when the connection was ready, when OpenAI started, the first text and the finish;
  - input, cached, output, reasoning and total tokens, and any tool calls or web searches.
- **The turn summary** (`turnSummary`), in the same shape for both runtimes: total tokens, the last and largest request, the number of model requests, tools used, the input sent, preparation time, time to first answer, and a fixed failure label.
  - Codex reports its tokens per request but not its upload size, so Oko can't see what Codex sends.
- **A timeline** of the turn's diagnostics events: Codex's milestones and the harness's connection, calls and commands.
- **The answer and its check:** pass or fail, with the reason. The answer includes the text of any `oko` block the app received, such as an `insert_here` draft, because Oko acts on those instead of showing or speaking them.
- **Errors**, with private details removed.

Each run also records the date, Mac, macOS version, Codex version, model, effort, hold, gap, rounds and git commit. The network is not recorded.

## Reading the results

- Compare medians and ranges for each setup and each kind of task. Pair turns that ran in the same round.
- Keep slow outliers in, and report them.
- With 20–60 turns per kind of task for each setup, a 2× change is clear. A difference near 10% is not reliable, and there is too little data for p99.
- A setup counts as better only if its pass rate is at least as good.
- **Cost is counted in tokens.** ChatGPT plan usage has no per-token price. For a dollar figure, convert the tokens at OpenAI's API list prices on the run date, and say that it is a conversion.
- **Continuation does not cut tokens.** OpenAI still bills a chain's earlier input as input tokens. So cost changes come from what Oko sends. Speed changes come from the socket, the warm-up and continuation.

## What was built

1. **Tasks and inputs.** The 12 task files, 9 made-up screens at Oko's real capture size (2560×1600), and a test folder of 20 files.
2. **Telemetry in the harness.** `OkoAgentRuntime` now records every model call and a summary of each turn in diagnostics. This also covers the gap the November 18 forensics found: until now the harness logged no tokens. It is product code, so the app's own diagnostics gain it too.
3. **The driver.** It runs inside Oko's test target and drives each setup through `CodexRunning`, the interface the app itself uses:
   - Codex runs as `CodexAppServer` in Oko's own Codex home, as the app runs it, so it uses Oko's Codex sign-in and keeps its threads there. Its commands are read-only and can read only a temporary work folder.
   - Both harness setups are `OkoAgentRuntime` with Oko's own sign-in. The HTTP setup is the same client built without a socket.
   - Each turn calls `prepare` at the press and `run` at the release, as the app does.
   - Round 0 warms each setup once, the way a running app would be warm. Reports leave it out.
4. **The runner.** It builds the app, runs the driver, grades each answer against its task's checks, and writes `results.json` and `REPORT.md`.
5. **Offline checks.** A stand-in model and a fake Codex let the whole pipeline run without the network: the driver's tests, the grading tests, and `--fixture`.

Still to build: the optimized setup, once the warm-up and continuation in SPEED.md exist.

## How to run

Quit Oko before a live run: the benchmark uses Oko's sign-ins, and Oko holds them while it runs. During the run, a test copy of Oko built from this repo hosts the benchmark. Leave it running: quitting it ends the run, and a run can't resume.

```bash
python3 scripts/benchmark-harness-tasks.py --fixture
```

```bash
python3 scripts/benchmark-harness-tasks.py --live --rounds 1 --conversation-rounds 1 --tasks Q1,T1,T3,C1
```

```bash
python3 scripts/benchmark-harness-tasks.py --live
```

```bash
python3 scripts/benchmark-harness-tasks.py --live --setups harness-socket --hold-ms 700 --rounds 3 --conversation-rounds 0
```

```bash
python3 scripts/benchmark-harness-tasks.py --report-from docs/oko-harness/benchmark/results/<run>/results.json
```

In order:
- **Offline check.** No network or plan usage; the numbers mean nothing.
- **Live trial.** One round of four tasks on all three setups. T3 is there to show whether Codex mode can search the web.
- **Baseline.** The full run: 5 rounds, conversations in the first 3, about 300 turns.
- **Short-hold pass.** The warm-up's worst case, once the optimized setup exists.
- **Regrade.** Grade an earlier run again and rewrite its report and dashboard, with no build and no network.

`--model` and `--effort` default to the app's default, gpt-6-luna at low.

Live runs write to `results/<date>-<time>-live/`: `results.json`, `REPORT.md`, and `dashboard.html`, which shows the same numbers as charts in a browser and opens any turn in full. Build and test logs stay local.

## Order

1. **Live trial**, to check sign-ins and setups on the real services.
2. **Baseline run:** Codex, HTTP and socket. If the socket already beats Codex on every kind of task, the optimized setup is optional.
3. Build the warm-up and continuation.
4. **Final run:** all four setups in one sitting.

## Still open

- **Model and effort.** The app's default, Luna at low, matches November 16. Sol at medium matches the Codex-era voice turns.
- **Codex version.** Use the same one in both runs. Today it is 0.157.0. Each report records it.

Sign-in expiry is handled. The driver uses Oko's own sign-in code, which refreshes the token and saves it, so a long run doesn't sign Oko out.

## Where things live

- `README.md`: this plan and the history.
- `tasks/`:
  - the task files `Q1.json` to `C4.json`, each turn with its checks;
  - `screens/`: the made-up windows, as HTML and as the PNGs the tasks send, listed in `screens.json`;
  - `files/`: the test folder, with the dates in `files.json`;
  - `make_inputs.py`: regenerates the screens and the test folder.
- `results/<date>-<time>-live/`: each live run's `results.json`, `REPORT.md` and `dashboard.html`.
- [`scripts/benchmark-harness-tasks.py`](../../../scripts/benchmark-harness-tasks.py): the runner, grading, report and dashboard. The dashboard's page is [`scripts/benchmark-harness-dashboard.html`](../../../scripts/benchmark-harness-dashboard.html); the runner fills in the run's data. The November 16 runner stays as it is, because it is built around that benchmark's replay setups.
- [`Tests/HarnessTaskBenchmark.swift`](../../../Tests/HarnessTaskBenchmark.swift): the driver. Next to it are `HarnessTaskBenchmarkFixture.swift`, the offline stand-in, and `HarnessTaskBenchmarkTests.swift`. They live in `Tests/` because they build with the app.
- [`HarnessTurnDiagnostics.swift`](../../../Sources/Agent/Harness/HarnessTurnDiagnostics.swift): the harness's per-call and per-turn telemetry, in the app.

## Results

- **November 19, live trial** ([report](results/2026-11-19-0729-live/REPORT.md)). One pass of Q1, T1, T3 and C1 on each setup, to check the plumbing on the real services. All 18 turns passed, and Codex mode searched the web, so T3 counts for every setup. Each number in it comes from a single turn, so it is not a result.
  - The first attempt failed every Codex turn. The driver had given Codex a temporary home for Oko's files while Codex ran in Oko's real one, and Oko refuses to start Codex when the two differ. Codex now runs in Oko's own Codex home, as in the app.
  - That run had still reported success, because the Codex failures were spread between passing harness turns. A run now stops as soon as a setup fails its warm-up turn.
- **November 19, first baseline attempt.** Ended after 11 minutes, 74 turns into the first of 5 rounds, when the test copy of Oko was quit. Not kept. It found two problems:
  - **The harness drops `oko` blocks.** Asked to draft a reply, the model writes the draft in an `insert_here` block on both runtimes. Codex mode passes the block to the app, which puts the draft in the composer. The harness removes the block from the text and reports nothing, so in harness mode the draft is lost. Fixed the same day (`d440338`, merged): the harness reports blocks the way `CodexClient` does, and now lists `insert_here` in its instructions like Codex mode.
  - **The driver graded only the shown text,** so C2's draft failed on every setup. Blocks now count as part of the answer.
- **November 19, baseline** ([report](results/2026-11-19-0856-live/REPORT.md)). All 303 turns ran, in 52 minutes, with Luna at low. The report's "with local changes" refers to the untracked scratch file `oko-mic-probe.swift`, which is not part of the app.
  - **First word, median, against Codex.** On the socket: 1.76 s against 2.87 s for one question, 39% sooner; 2.04 s against 2.18 s for conversations; 8.29 s against 7.46 s for tool tasks. The last two differences are near 10%, so they count as ties. Over HTTP the harness was 38–98% slower than Codex on every kind of task. The socket does not beat Codex on every kind, so the optimized setup is needed.
  - **Passed:** Codex 100 of 100, HTTP 97, socket 94.
    - Four socket turns failed in C2's first round when the Mac briefly lost its network (error -1009, offline). After that, the socket setup sent its next 7 calls over HTTP while the socket cooled down, as designed.
    - **"Am I free then?" (C2, turn 2) is a real gap.** The harness answered "yes, you're free" in 3 of 5 tries, although the calendar shows a design review from 2 to 4. Codex named the design review in all 3 of its tries. The passing and failing requests carried the same two screenshots, so the harness is not losing the calendar. The cause is not known yet.
    - The other misses happened once each. The model would not estimate a flight time (C4), and a T2 command did not find the folder.
  - **Screenshots cost the harness more tokens.** Each conversation turn added about 5,000 input tokens in the harness and 3,200 in Codex, and the new screenshot is most of that.
    - The harness sends the 2560×1600 capture as it is. Codex probably shrinks it to 2048 pixels wide, which has 1.56 times fewer pixels and matches the gap. This is inferred from the numbers, not read from Codex.
    - Every earlier screenshot is sent again on each turn. By the ninth turn of C4, the harness sent 53,000 tokens against Codex's 44,000.
    - On single questions the harness still sends 20–23% fewer tokens, because its instructions and tools are smaller.
  - **Caching:** 71% of input tokens were cached on the socket and in Codex, but only 39% over HTTP.
  - **Report fixes,** made before this entry and applied by regrading the saved run:
    - Times now cover completed turns only.
    - A block that repeats the shown text counts once. Q4 had failed at 213 words: the model said 111 words, then put the same text in an `insert_here` block.

- **November 20, updated harness only** ([run](results/2026-11-20-harness-updated/REPORT.md), [four-column comparison](results/2026-11-20-harness-updated/comparison/REPORT.md), [dashboard](results/2026-11-20-harness-updated/comparison/dashboard.html), [quality notes](results/2026-11-20-harness-updated/QUALITY.md)). All 100 measured turns completed; 96 passed the original checks. No network failures or retries occurred. Against the saved Codex run, first word was 1.60 vs 2.87 s for simple questions, 1.72 vs 2.18 s for conversations, and 7.45 vs 7.46 s for tools (a tie). Input tokens totaled 1.846M against Codex's 3.005M and the previous socket harness's 2.664M. Accuracy still trails Codex's 100/100, and one contradictory calendar answer slipped through the existing grader. The sources were unchanged during the run. These are different-day results; no causal or overall reliability win is established.
