# Runs

One folder per run, named `<date>-<name>`, written by `run.py prepare` and filled by `run.py run`.

| File | What |
| --- | --- |
| `run.json` | The plan: model, effort, spec version, formats, repeats, tasks with their details, screens, the host actions each format offers, and every job |
| `prompts/<format>.md` | The developer prompt each format sent, exactly as sent |
| `key.json` | Which format is A and which is B, for blind review. Open it only after reviewing |
| `answers/<task>-<format>-<repeat>.json` | One answer each |
| `review.json` | Your verdicts, saved by the viewer |
| `analysis-prompt.md`, `analysis.md` | When a run is analysed by an agent: the brief it was given, and its report |

## An answer

```json
{
  "task": "08", "format": "canvas", "repeat": 1, "model": "gpt-6-luna", "effort": "low",
  "firstTextMS": 2610, "firstStatementMS": 2930, "totalMS": 11420,
  "usage": { "inputTokens": 5210, "outputTokens": 480, "reasoningTokens": 0, "cachedInputTokens": 0 },
  "answerText": "Down 19 percent.\n\n",
  "events": [
    { "ms": 2610, "type": "text", "text": "Down 19 percent.\n\n" },
    { "ms": 2611, "type": "spoken", "text": "Down 19 percent." },
    { "ms": 2930, "type": "statement", "index": 0, "block": 0, "source": "answer", "raw": "say(\"Here is gold over the last year.\")" },
    { "ms": 9800, "type": "blockEnd", "block": 0, "closed": true, "source": "answer" }
  ],
  "error": null
}
```

Event types:
- `text`: answer prose as it streamed, with `oko` blocks removed.
- `spoken`: what Oko's speech makes of that prose.
- `statement`: one complete `oko` statement. `source` is `answer`, or `commentary` for a block Oko ignores.
- `blockEnd`: whether the block was closed.
- `commentary`: text from a commentary message.
- `toolCall`, `request` and `activity`: a tool the model asked for, the follow-up request after it, and other activity such as a web search.

Times are milliseconds after the job's first request. A reviewed run is never edited; a changed prompt or task gets a new run.
