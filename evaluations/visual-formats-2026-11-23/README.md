# Visual formats, first runs (23 November 2026)

The first live runs of the [visual formats eval](../../evals/visual-formats/README.md), kept as evidence. They tested formats that have since been replaced by the canvas functions, so the current viewer doesn't draw them.

Both runs used gpt-6-luna at low effort through Oko's harness.

| Folder | What ran |
| --- | --- |
| `q1-q2/` | 13 tasks × 4 formats (coordinates, SVG, whole HTML, HTML in pieces) × 3 repeats: 156 answers |
| `collective/` | 30 tasks × 1 repeat with all three formats offered at once and no worked examples |

Each folder has the assembled `prompts/`, `run.json` and one JSON file per answer, with the time each statement arrived.

## What they showed

- **Time to the first drawn part (median):** coordinates 4.2 s, HTML in pieces 9.8 s, whole HTML 12.8 s, SVG 13.0 s. The first spoken line arrived at about 3 s in every format. Every first HTML piece began with a `<style>` block, a median of 1,149 characters before anything could appear.
- **Output tokens (median):** coordinates 479, HTML in pieces 515, SVG 672, whole HTML 721.
- **Placement:** a rough check, which guesses character widths, found a likely layout break in 11 of the 33 coordinate answers: text cut off in a fixed-height box, past the edge, or over other text.
- **Combined menu without examples:** most tasks that needed a visual came back as plain text; 2 of 30 answers drew one.

## Limits

- The runner offered tools but never ran them, and it didn't record tool calls or text the model wrote in "commentary" messages. In about 10 answers of the first run and 7 of the second, most of the billed output wasn't recorded, so we can't tell what those answers were. Oko itself ignores blocks in commentary messages.
- Nothing here was reviewed by hand.
