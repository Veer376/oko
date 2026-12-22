# Evals

Experiments that give the model the same tasks in different ways and compare what comes back. Each one answers a design question with evidence before anything is built in Swift.

[evaluations/](../evaluations/) is the archive of earlier benchmark runs and captured evidence, and stays as it is. New evals go here.

| Eval | Question | Status |
| --- | --- | --- |
| [Visual formats](visual-formats/README.md) | What should the model write when Oko builds a visual while it talks? | Canvas functions built; no live run yet |
| [Canvas v2 tasks](canvas-v2/README.md) | Does each canvas change make the same twenty-one questions look and sound better? | 2 Dec: 21 answers on gpt-6.2-sol medium, drawn into sheets and reviewed by Claude (6 good, 9 mixed, 4 poor); not yet by the founder. Tasks 08 and 09 were sent with the wrong screen. 2 Dec: the [format test](canvas-v2/page-format/README.md), five ways of writing a canvas on 19 tasks at low effort: all written as reliably as today's, the shorter ones about 10% shorter |
| [Dictation intent](dictation-intent/README.md) | With the cursor in a field, can the agent tell dictation from a request, so `insert_here` doubles as dictation? | 28 Nov: with a one-line dictation rule, intent right 100% (51 tasks) and 99% (40 held-out tasks), against 90% and 92% for the shipped guidance |
| [Host tools latency](host-tools/README.md) | How much later does the user hear the answer when opening and copying are function tools rather than `oko` actions? | 10 Dec: +3.3 s to first speech (2.35 → 5.67 s, 15 jobs per arm), from the second request; the action itself lands at the same time; speaking the line written before the call would bring it back to 2.44 s |
| [Screenshot quality](screenshot-quality/README.md) | Does the model read and point as well when the window screenshot is sent at JPEG quality 60 in place of 80? | 28 Nov: no loss at 60 on made-up screens (reading 32 of 32 against 30 of 32, pointing 16 of 16 both); picture 23% smaller; not yet checked on real screens. Continued as a benchmark: [screenshot size](../docs/oko-harness/benchmark/screenshot-size/README.md) |

## Layout

Each eval has its own folder:

```text
<eval>/
  README.md   the question, what's compared, the order of runs, predictions and decisions
  formats/    the prompt text for each way of asking, one file each
  tasks/      what the user says, what the model is given, what a good answer looks like
  screens/    the made-up screenshots the tasks are sent with
  runs/       one folder per run, kept as it was reviewed, with your review.json
  viewer/     the page you review in
```

## How a run works

1. **Run.** Each task goes through Oko's harness and sign-in with one format's prompt. The answer is saved exactly as it came back, with the time each statement arrived. Nothing is scored automatically.
2. **View.** Each answer is drawn the way Oko would show it, over its screen, and can be replayed at the pace it arrived.
3. **Review.** You go through the answers in the viewer, which says what to check, and mark each one. Your verdicts are saved in the run's folder.
4. **Decide.** The decision and its reason go into the eval's README and into the design doc the eval answers.

## Rules

- Everything compared in one run uses the same model, effort, tasks and day, with the order rotated.
- Each format gets the same shared instructions and the same worked examples.
- Formats test what would actually be built: one spec, followed by the prompt, the viewer and the app.
- Data and screens are made up. Nothing uses real accounts, the live screen or personal files.
- Predictions are written down before the run.
- A reviewed run is never edited. A re-run gets a new folder.
- The runner uses Oko's sign-in, so your Oko has to be quit while it runs.
