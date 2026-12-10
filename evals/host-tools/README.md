# Host tools latency

**Question:** if opening and copying move from the `oko` block to function tools, how much later does the user hear the answer? A tool call ends the model's response, so Oko has to send a second request before the model can speak again. An `oko` block costs no extra request.

## What is compared

Every arm sends the same turn: the user's words and the made-up grocery-list window from the [harness benchmark](../../docs/oko-harness/benchmark/README.md), sent the way `OkoAgentRuntime` sends a turn. Only the main prompt and the tools differ. `run.py prepare` makes each arm's prompt from `Sources/Agent/prompts.md` as it is that day.

| Arm | Main prompt | Tools |
| --- | --- | --- |
| `block` | As shipped: `open(...)` and `copy_to_clipboard(...)` are `oko` actions | Oko's tools |
| `tool` | Those two removed; one line names the `open` and `clipboard` tools | Oko's tools + [tools.json](tools.json) |
| `tool-first` | `tool`, plus "write your first line, then call `open` or `clipboard`. When it works, add nothing." | Same as `tool` |

A `clipboard` or `open` call gets a fixed success result, such as "Opened Safari."; any other tool call gets "Not available in this turn". Nothing is opened or copied.

## Tasks

Five asks run in all three arms: copy a command, copy a file, open Safari, open withoko.com, open the Downloads folder. Two asks read the clipboard and run only in the tool arms, since no block can read it.

## What each job records

Milliseconds from the start of the turn:

- **First spoken:** the first answer text Oko speaks today. Commentary, the model's notes before a tool call, is not spoken.
- **First text:** the first text of any kind, commentary included: what the user would hear if Oko spoke the text written before a call.
- **Action reached Oko:** the `oko` statement or the function call.
- **Turn finished,** and each request's start, first text and finish.
- The text written before the call and its phase, and everything spoken.

These are times to first text, not first audio: speech adds the same phrase wait in every arm.

## Predictions

Written on 10 Dec 2026, before the first run.

- `block`: first spoken in about 2–4 s, one request.
- `tool`: the model calls first and speaks after the result. First spoken comes about one request later, 1.5–3 s after `block`.
- `tool-first`: the model writes its first line before the call, but as commentary, so Oko would not speak it without a harness change. If it were spoken, first text would match `block`.

## Run

```bash
python3 evals/host-tools/run.py prepare --name ab --repeats 3
```

```bash
python3 evals/host-tools/run.py run evals/host-tools/runs/<date>-ab
```

```bash
python3 evals/host-tools/run.py report evals/host-tools/runs/<date>-ab
```

Quit your Oko before `run`. The run starts a test copy of Oko of its own: leave that one open until it ends. A stopped run resumes where it left off. Model `gpt-6.2-sol` at `medium`, the app's setting on the day, 3 repeats, jobs shuffled.

## Results

[Run of 10 Dec 2026](runs/2026-12-10-ab/report.md): `gpt-6.2-sol` at `medium`, 3 repeats, 57 jobs. Median (middle half).

| Arm | First spoken | Action reached Oko | Turn finished | Requests |
| --- | --- | --- | --- | --- |
| `block` | 2.35 s (2.18–3.25) | 2.64 s (2.25–3.17) | 3.08 s | 1 |
| `tool` | 5.67 s (5.11–5.95) | 3.00 s (2.66–3.43) | 6.12 s | 2 |
| `tool-first` | not spoken; first text 2.44 s (2.09–2.94) | 3.27 s (2.80–3.43) | 6.12 s | 2 |

Save and open, 15 jobs per arm. The request after the call reaches its first text 2.60 s after it starts and takes 3.08 s (27 requests).

- **The tool costs 3.3 s before the user hears anything.** The action itself lands at about the same moment as the block (0.4 s later, ranges overlap). What the user waits for is the second request.
- **Writing first doesn't help as Oko is today.** In `tool-first`, 15 of 15 wrote a first line before the call ("Opening Safari.", "Copying the command."), always in the commentary phase, which Oko does not speak. Spoken, it would come at 2.44 s, the same as the block.
- **Reading the clipboard** takes two requests in either tool arm: first spoken 5.24 s (`tool`) and 5.47 s (`tool-first`), 6 jobs each. All 12 read it and answered from it.
- **The block contract failed "open Safari" 3 of 3:** "I can't open Safari." The tool contract opened it 3 of 3. Why is not settled: both contracts list apps as valid and say programs are refused.
- **One wording slip:** `tool-first` said "Opening with Oko." for withoko.com once.

**Predictions:** `block` and `tool` landed in range; the gap (3.3 s) is a little above the predicted 1.5–3 s. `tool-first` went as predicted.

**What it decided:** the tools ship with the second request for now. Bringing first speech back to about 2.4 s takes two changes together: the `tool-first` prompt line, and Oko speaking commentary that comes before an `open` or `clipboard` call. Both are measured here on `gpt-6.2-sol` at medium only. Ending the turn locally after a call that works was not measured and would not change first speech.

## Copying a file to attach

The first live run of the tools (`gpt-6-luna` at low, the app's model that evening) copied text, but for "copy the file … so I can attach it in Slack" it ran `cp` instead. Under the `oko` block the action was named `copy_to_clipboard`; the tool is `clipboard` with `save`, so nothing ties the word "copy" to it any more.

Same day, same model, 5 runs each, `exec_command` answering "Not available" as above ([run a](runs/2026-12-10-copy-words-a/), [run b](runs/2026-12-10-copy-words-b/)). Counted: the file went to the clipboard (the call, or the block's `copy_to_clipboard`).

| Ask | `block` | `tool`, old wording | `tool`, new wording |
| --- | --- | --- | --- |
| "Copy the file ~/Desktop/Meeting notes.txt so I can attach it in Slack." | 0/5 | 1/5 | 5/5 |
| "Copy ~/Desktop/Report.pdf so I can paste it into Slack." | 2/5 | 5/5 | 4/5 |

New wording, in the prompt: "Copying means the clipboard, as ⌘C does: `clipboard` puts text or files there for the user to paste (pasted files attach, as when copied in Finder) and reads what they copied. Copy on disk only to a place the user names." The tool's `save` now starts "save is copying, as ⌘C does". The `block` arm checked the file with a command first in most runs and stopped when commands were unavailable, so its numbers understate it. One `tool`, new wording run said the PDF was copied without calling the tool.

Live, with commands working, the new wording used the clipboard 1 of 3 times for the attach ask, and "make a copy of … in Backup" still went to disk 3 of 3. Live records, from `HarnessHostToolLiveTests` (opt-in: `OKO_HOST_TOOL_LIVE=1`, `OKO_HOST_TOOL_LIVE_OUTPUT`, optional `OKO_HOST_TOOL_LIVE_CASES` and `OKO_HOST_TOOL_LIVE_REPEATS`): [runs/2026-12-10-live](runs/2026-12-10-live/), one file per run, in order: all cases with the first wording, copies with "pasted files attach", copies with "Copying means the clipboard", and read and Not now three times each on the final build.

