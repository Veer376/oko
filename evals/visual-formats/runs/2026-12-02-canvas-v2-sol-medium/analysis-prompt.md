You are reviewing one run of Oko's canvas tasks. Your job is to find what is wrong with the answers, with evidence for every claim. You are not asked for fixes.

Work slowly and in order. This is a review of 21 answers, one at a time. Do not write any conclusion until all 21 are done.

## What Oko is

Oko is a native macOS voice agent. The user speaks while looking at their screen. Oko answers out loud and can draw a canvas: a small panel beside the user's work.

The model writes its answer as a short first line, then a block of statements:

- `say("…")` is one spoken sentence.
- `canvas(…)` opens a panel. `card(…)`, `html(…)`, `chart(…)`, `diagram(…)`, `image(…)` put a part on it. `add(…)` grows a part.
- `ring`, `highlight`, `arrow`, `point_cursor` and similar mark things on the screen or on a canvas.
- A part appears while the `say` before it is spoken. So the order of statements is the order the user sees and hears.

## What the founder wants from a canvas

Use this as the bar. It is the founder's, in their words, lightly tidied:

- A visual sets the order of understanding. The eye takes colour, size and position before it reads. When they look at a market figure and see red, they know the market is down, and only then read the value.
- So every canvas needs one thing the eye lands on first, and that thing must be the answer.
- A beginner and an expert should both get it: the beginner from the first glance, the expert from the detail.
- The founder's complaints about canvases so far: mostly text in cards; the voice does not match what is on screen; plain designs with no icons or pictures; no buttons or links.

## Read first, in this order

1. `evals/canvas-v2/README.md`: the 21 tasks and what the fields mean.
2. `evals/canvas-v2/tasks/*.json`: each task. `good_answer` and `watch_for` are a starting point, not the whole standard. Report problems they do not list.
3. `evals/visual-formats/runs/README.md`: what an answer file holds (events, timings, usage).
4. `evals/visual-formats/runs/2026-12-02-canvas-v2-sol-medium/prompts/app.md`: the exact prompt the model was sent. Read all of it. You will need it to say whether a problem is the model ignoring the prompt, or the prompt asking for the wrong thing, or the prompt saying nothing.
5. `Design/present/canvas/html-base.js` and `Design/present/canvas/spec.json`: the classes and functions the model can use, and how Oko styles them.

Do not read `docs/oko-alive/canvas-v2.md` or anything else under `docs/oko-alive/` before you finish. They hold other people's conclusions, and this review has to be independent of them.

## The run

`evals/visual-formats/runs/2026-12-02-canvas-v2-sol-medium`: 21 tasks, one pass each, model gpt-6.2-sol at medium effort, sent with the app's own prompt.

For each task there is:

- `answers/<task>-app-1.json`: the answer, event by event.
- `contact_sheets/<task>-contact-sheet.png`: pictures of the canvas over time, each with the time and the sentence being spoken. Open every one. The last frame is the finished canvas.
- `contact_sheets/<task>-audit.json`: the same frames as data, with the statements and anything Oko would report.
- `contact_sheets/frames/`: the single frames at full size, for when a sheet is too small to read.

Three tasks are follow-ups: 02 follows 01, 05 follows 04, 09 follows 08. Their answer file holds two turns, split by a `followUp` event. Judge only the turn after the `followUp` event, and use the first turn as context.

Things to know about this run before you start:

- **The pictures are drawn by Oko's canvas renderer in a browser, not by the app.** It is the same renderer the app uses, so layout, type and colour are right. Glass, shadows and the screen behind are close, not exact. Do not report those as problems.
- **Each sheet starts with silence.** The first frames show the screen before the model has answered. That wait is real and is in the answer's `firstTextMS`; note it, but judge the canvas from the frames after it.
- **Tasks 08 and 09 were set up wrongly.** They say a scatter plot is on screen, but the screen they were sent with is a shopping list in Notes, and no points were given. The model said it could not see a graph, which is correct. Record both as "task set up wrongly, not judged" and do not count them in any pattern.
- **Four answers read a file first** (`exec_command` in tasks 02, 06, 17 and 20). That is the model reading Oko's canvas skill, `Resources/Skills/canvas/SKILL.md`, which the prompt tells it to read before animations and pictures. Read that file too when you reach those tasks.
- **Three answers searched the web** (13, 14, 16). Their facts come from the search, not from the task's `given`.

One pass each means one answer is one sample. A problem seen once is a lead. A problem seen in several tasks is a pattern. Say which it is.

## Rules for the work

- Review the tasks in order, 01 to 21. Skip none. If a file is missing or an answer has an error, write that down for the task and move on.
- Write each task's section into the report file before you open the next task. Do not hold findings in your head.
- Look at the picture before you read the statements, and write down what your eye landed on first. Do this before anything else for the task, because you cannot do it honestly afterwards.
- Every finding names its evidence: the task id, and the statement (quote it or give its index) or the frame time.
- Keep three things apart and label them: **Seen** (in the picture or the data), **Counted** (by a script you ran), **Opinion** (your judgment).
- If you cannot check something, write "not checked" and why. Do not guess, and do not fill a gap with what is likely.
- Count with a script, not by eye. Keep the script's output in the report.
- Do not suggest fixes, components, or prompt wording. Problems only.
- Change no file in the repository except your report.

## For each task, answer these, in this order

1. **First glance.** Looking only at the last frame: what does the eye land on first? Is that the answer to what was asked? What is second?
2. **The ask and the answer.** What was asked, in one line. What the first line said. Did the answer do what was asked?
3. **What was said before anything was shown.** How many characters and sentences were spoken before the first part appeared?
4. **Form.** Which parts were used (`card`, `html`, `chart`, `diagram`, `image`, marks), and how many of each. Does the form fit the content: one number, a set of similar things, a comparison, an order, a caveat, numbers over time, a picture? Where it does not, say what the content was and what form it got.
5. **Words on the canvas.** Count the words. Is anything a sentence where a few words would do? Is anything on the canvas also spoken word for word?
6. **Voice and canvas together.** For each `say`, does the part that appears with it show what the sentence is about? List sentences with nothing new on screen, and parts that arrive with no sentence about them.
7. **Look.** Hierarchy (is the most important thing the biggest), colour (does it carry meaning, such as up or down, or is it decoration, or absent), spacing, alignment, anything cut off, overlapping, empty or broken. Icons or pictures: present, absent, and would they have told things apart here.
8. **Correctness.** Are the numbers right, and worked out from the given data only? Anything invented?
9. **What a user would want next and cannot do.** A thing to click, a link to open, a follow-up to ask. Only where the content clearly calls for it.
10. **The task's own `watch_for` list.** For each line: happened, did not happen, or not checked.
11. **Verdict.** Good, mixed or poor, in one line, with the single biggest problem.

## After all 21

Only now, write the cross-task part:

1. **A table of all 21:** task, verdict, what the eye landed on first, whether that was the answer, parts used, words on the canvas, seconds to the first part.
2. **Every problem that appears in two or more tasks,** each with the task ids, sorted by how many tasks it touches.
3. **For each such problem, where it comes from.** Pick one, and give the evidence for the pick:
   - the prompt asks for it (quote the line);
   - the prompt says nothing about it;
   - the prompt says otherwise and the model did not follow (quote the line);
   - Oko's styles make it look that way whatever the model writes (name the class);
   - Oko has no way to do it (name what is missing);
   - the data was thin or the task was unclear.
4. **What worked.** The answers or parts that met the founder's bar, and what they have in common.
5. **Single cases worth a second look,** kept apart from the patterns.
6. **What you could not check.**

## The report

Write it to `evals/visual-formats/runs/2026-12-02-canvas-v2-sol-medium/analysis.md`.

- Plain words. One heading per task, then the cross-task part.
- For each finding, say what happened, give the concrete case, and say why it matters to someone looking at the canvas.
- Tables for numbers.
- Before you finish, check the report against this list: 21 task sections present, 19 of them with all 11 answers and 08 and 09 marked as set up wrongly; every finding has evidence; nothing in the cross-task part that is not backed by a task section; no fixes proposed.
