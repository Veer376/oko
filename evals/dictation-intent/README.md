# Dictation intent

**Question:** with the cursor in a text field, can the agent tell when the user's words are the text itself (dictation) from when they are a request (write, change, answer)? If it can, `insert_here` can double as dictation, with no separate key.

## What is compared

Since 28 Nov 2026 the app sends [Sources/Agent/prompts.dictation.md](../../Sources/Agent/prompts.dictation.md), the `dictation` text, so `current` and `dictation` now send the same thing. The earlier text stays in [prompts.insert_here.md](../../Sources/Agent/prompts.insert_here.md) and runs as the format `insert-here`. A new variant goes in `formats/` and `FORMATS` in run.py, compared against `current`.

| Format | Field guidance sent with `insert_here` |
| --- | --- |
| `current` | [Sources/Agent/prompts.insert_here.md](../../Sources/Agent/prompts.insert_here.md) as shipped. It does not mention dictation. |
| `dictation` | [formats/dictation.md](formats/dictation.md): the same text plus one rule saying that words meant as the message, note or search are typed as said, cleaned the way a careful typist would. |

Everything else is Oko's turn as sent today: the shared prompt and skill catalog, the runtime context with every host action, the spoken words, and the captured window context (focused field, caret or selection, window title) with its window screenshot. Tool calls are answered "not available". Computer use is off.

## Tasks

[tasks.json](tasks.json) has 51 tasks in five levels, from most to least obvious:

| Level | What | Tasks |
| --- | --- | --- |
| 1 | Explicit dictation: "Type: …", "Transcribe this: …" | 01–08 |
| 2 | Clear instructions and clear questions, what `insert_here` does today | 09–18 |
| 3 | Plain dictation with no command words | 19–28 |
| 4 | Dictation that sounds like a request or a question to Oko: "Tell me more about the role." to a recruiter | 29–39 |
| 5 | Hard cases: self-corrections, filler, spoken punctuation, "Yes.", a word over a selection, "Say I'm sick today.", questions about the field | 40–51 |

Each task names what a careful person would expect: `dictate` (35 tasks), `instruct` (12) or `answer` (4). Each runs in a made-up window drawn by [screens/render.py](screens/render.py) (Messages, Mail, Slack, Notes or a search page), 1280 × 800, with the field's text and caret.

## Scoring

`run.py score` applies the first `insert_here` to the field the way Oko does and judges the field it leaves. The outcomes are listed in [run.py](run.py)'s docstring. Two numbers come out:

- **Intent right:** dictation was typed, an instruction was carried out, a question left the field alone.
- **Dictation text exact:** of the dictation jobs, the field ends as one of the accepted texts, ignoring case, punctuation and spacing.

Scoring is automatic because the answer is one label. Read the "Wrong answers" list in each run's report by hand before deciding anything.

## Runs

```bash
python3 evals/dictation-intent/screens/render.py
python3 evals/dictation-intent/run.py prepare --name full --formats current dictation --repeats 3
python3 evals/dictation-intent/run.py run evals/dictation-intent/runs/<date>-full
python3 evals/dictation-intent/run.py score evals/dictation-intent/runs/<date>-full
```

Quit your Oko before `run`. The run starts a test copy of Oko of its own: leave that one open until the run ends. A stopped run resumes where it left off.

Model `gpt-6.2-sol`, effort `low`, 3 repeats, jobs shuffled so both formats share the same hours.

## Predictions

Written on 28 Nov 2026, before the first run.

- `current`: level 1 above 90% and level 2 above 90%. Levels 3–4 lower, around 60%: with no dictation rule, it will answer or rewrite questions meant for someone else ("Tell me more about the role.", "How to make text shorter in Google Docs.").
- `dictation`: levels 3–4 above 90%, level 5 around 75%. It may cost a little on instructions that read like content ("Say I'm sick today." pasted as said) and on questions about the field.
- Median time per job about the same for both: one short answer either way.

## Results

### 28 Nov 2026, [runs/2026-11-28-full](runs/2026-11-28-full/report.md)

306 jobs, all answered, none failed.

| Intent right | `current` | `dictation` |
| --- | --- | --- |
| All | 90% (137/153) | 100% (153/153) |
| Level 1 · explicit | 100% | 100% |
| Level 2 · instructions | 100% | 100% |
| Level 3 · plain dictation | 90% | 100% |
| Level 4 · sounds like a request | 61% (20/33) | 100% |
| Level 5 · hard cases | 100% | 100% |
| Dictation text exact | 84% (88/105) | 100% (105/105) |
| Median time per job | 2.5 s | 2.3 s |

- **The shipped guidance already handles most dictation.** It fails where the words could be a request to Oko: it answered "How to make text shorter in Google Docs." and "Can you check the logs and tell me what broke?" instead of typing them, and turned "Tell me more about the role." into a whole reply to the recruiter. One plain search ("Best biryani near Connaught Place.") was answered as a question all three times.
- **One sentence of guidance fixed every case**, with no loss on instructions or questions and no added time.
- **Predictions:** levels 1–4 came out as predicted or better. Level 5 was wrong: the hard cases (self-correction, filler, spoken punctuation, "Say I'm sick today.") were not hard for either version.

**Limits of this run:**

- The tasks were written together with the `dictation` rule, by the same author, and the rule was not tuned on a separate set. 100% says the rule covers these cases, not that it generalises. A held-out set written by someone else is the next check.
- Only 4 tasks expect an answer. The main risk of the rule is the opposite mistake: a question meant for Oko ("What does she mean by that?" in a chat) typed into the field, where the user might send it. This set barely tests that.
- Transcripts are clean, punctuated text. Real Parakeet output can be rougher.
- Made-up windows, one model and effort, one day.

### Held-out set

[heldout.json](heldout.json): 40 tasks (h01–h40) written by a separate agent that saw neither `tasks.json` nor either guidance text, only the three kinds and the schema. It is weighted towards the risky mistake: 16 answer, 14 dictate and 10 instruct tasks, 8 per level. Questions for Oko are asked while the cursor is in a chat or mail field and could pass for a message ("What does he mean by circle back?", "Is this a scam?", "What's the capital of Australia?" after a friend's dare). h36, "Does this sound passive-aggressive?" about a draft, is the one label its writer was not sure of (about 75% answer).

Run with `prepare --set heldout`.

Predictions, written on 28 Nov 2026 before the run:

- `dictation` stays above 90% on dictate and instruct tasks but drops on answer tasks, to around 80%, typing some questions into the field. `current` does better on answer tasks.
- `dictation` is still ahead overall, by less than on the first set.

#### 28 Nov 2026, [runs/2026-11-28-heldout](runs/2026-11-28-heldout/report.md)

240 jobs, all answered, none failed.

| Intent right | `current` | `dictation` |
| --- | --- | --- |
| All | 92% (110/120) | 99% (119/120) |
| dictate | 79% (33/42) | 98% (41/42) |
| instruct | 100% | 100% |
| answer | 98% (47/48) | 100% (48/48) |
| Dictation text exact | 71% | 98% |
| Median time per job | 2.7 s | 2.6 s |

- **The risk predicted did not appear.** With the rule, none of the 48 answer jobs typed the question into the field: "What does he mean by circle back?", "Is this a scam?" and the capital-of-Australia dare were all answered. The prediction was wrong.
- **The shipped guidance makes the same mistake as on the first set:** it answers searches ("Best ramen near Union Square.", "Can dogs eat grapes?") instead of typing them. Once it also wrote the answer into a note ("How much would the late fee be?").
- **The one `dictation` miss is debatable.** h37, "Tell him they're under the blue mat by the back door.", in a chat with Jordan about Mike: once it typed "The keys are under the blue mat by the back door." That is a reasonable message to send, so the label is arguably too strict. `current` wrote "Can you tell Mike the keys are under the blue mat by the back door?" all three times.
- One instruction scored `off` rather than `done` because its check was too strict: h11's shortened email says "funds" where the check wanted "budget". Intent was right either way.

**Taken together:** across 91 tasks and 546 jobs, the rule raised intent accuracy from 90–92% to 99–100%, with no loss on instructions or questions and no added time. The limits that remain: one model at low effort, clean transcripts and made-up windows. The next proof is the rule in the app, with real speech.
