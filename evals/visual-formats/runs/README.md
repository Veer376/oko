# Runs

One folder per run, named `<date>-<name>`, written by `run.py prepare` and filled by `run.py run`.

| File | What |
| --- | --- |
| `run.json` | The plan: model, effort, spec version, formats, repeats, tasks with their details, screens, the host actions each format offers, and every job |
| `prompts/<format>.md` | The developer prompt each format sent, exactly as sent |
| `key.json` | Which format is A and which is B, for blind review. Open it only after reviewing |
| `answers/<task>-<format>-<repeat>.json` | One answer each |
| `voice/` | Each spoken sentence in Oko's Phonon voice (`<hash>.m4a`) and `index.json` (sentence → clip, seconds). Written by `voice.py` when a run finishes; the viewer plays it and times sentences by it |
| `review.json` | Your verdicts, saved by the viewer |
| `analysis-prompt.md`, `analysis.md` | When a run is analysed by an agent: the brief it was given, and its report |

## Which prompt each run sent

An answer's file name says its format (`08-mermaid-1.json`), and `prompts/<format>.md` beside it is what that answer was sent. The four Mermaid prompts are byte-identical.

| Run | Answers | Prompt sent |
| --- | --- | --- |
| `2026-11-24-all51-html-sol` | 51 `html` | [prompts/html.md](2026-11-24-all51-html-sol/prompts/html.md): Mermaid + `html()` with `add()` by `#id` |
| `2026-11-24-baseline2-html-vs-mermaid` | 10 `html` | [prompts/html.md](2026-11-24-baseline2-html-vs-mermaid/prompts/html.md): the earlier html, one HTML part only |
| | 10 `mermaid` | [prompts/mermaid.md](2026-11-24-baseline2-html-vs-mermaid/prompts/mermaid.md) |
| `2026-11-24-baseline2-sol` | 10 `mermaid` | [prompts/mermaid.md](2026-11-24-baseline2-sol/prompts/mermaid.md) |
| `2026-11-24-baseline-sol` | 10 `mermaid` | [prompts/mermaid.md](2026-11-24-baseline-sol/prompts/mermaid.md) |
| `2026-11-24-words-md-vs-html` | 16 `mermaid` | [prompts/mermaid.md](2026-11-24-words-md-vs-html/prompts/mermaid.md) |
| | 16 `mermaid-html` | [prompts/mermaid-html.md](2026-11-24-words-md-vs-html/prompts/mermaid-html.md): Mermaid with HTML card text (retired) |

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
