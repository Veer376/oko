# Runs

One folder per run, named by its date and the questions it answers, such as `2026-11-24-q1-q2/`. A reviewed run is never edited; a re-run gets a new folder.

```text
2026-11-24-q1-q2/
  run.json     model, effort, build, date, formats, tasks and repeats
  prompts/     the exact prompt sent for each format
  answers/     one file per answer, <task>-<format>-<repeat>.json: the text that came back, and when each statement arrived
  key.json     which format is A and which is B in a blind review; open it only after reviewing
  review.md    your filled-in copy of the question's sheet
  REPORT.md    the decision, and why
```
