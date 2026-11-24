You're analysing one run of Oko's visual formats eval comparing the `html` format **without** the canvas skill (`html`) against **with** the bundled canvas skill (`html+skill`). Oko is a native macOS voice agent. It answers out loud and can draw canvases, small panels beside the user's work, by writing statements in ```` ```oko ```` blocks: `say("…")`, `canvas(…)`, `card(…)`, `chart(…)`, `diagram(…)`, `html(…)`, `add(…)`, `remove(…)`, and screen marks such as `ring` and `arrow`. Each part appears while the sentence before it is spoken.

## Read first

- `evals/visual-formats/README.md`: what the eval is and how answers are recorded.
- `evals/visual-formats/runs/README.md`: the answer JSON (events, `partialStatement`, `skillRead`, usage, timings).
- `Resources/Skills/canvas/SKILL.md`: the bundled canvas skill advertised to the `html+skill` arm.
- `evals/visual-formats/formats/html.md`: the format prompt. The exact prompts sent are `runs/2026-11-24-p6-all51-html-skill-vs-noskill/prompts/html.md` and `prompts/html+skill.md`.
- `Design/present/canvas/html.js`, `Design/present/canvas/render.js`, `Design/present/canvas/motion.js`, and `Design/present/canvas/spec.json`: how `html()`, `add()`, `remove()`, and Oko's motion behave.
- `evals/visual-formats/tasks/*.json`: each task, with what a good answer shows. Ignore `tasks/user-facing-tasks/` and `tasks/drafts/`.

## The run

`evals/visual-formats/runs/2026-11-24-p6-all51-html-skill-vs-noskill`: all 51 tasks, `html` vs. `html+skill`, `gpt-6.2-sol` at low effort, one pass each (102 jobs).

- **`html` (without-skill arm):** `prompts.md` + `formats/html.md` + `Skills/prompts.md`, with no `Skill catalog (data)` block and bundled skill reads disabled.
- **`html+skill` (with-skill arm):** identical prompt plus `Skill catalog (data):` listing the bundled `canvas` skill (`Resources/Skills/canvas/SKILL.md`), with read-only access to bundled skill files via `exec_command`.

## Comparisons

- Primary comparison is paired within this run: `html` vs. `html+skill` on the same 51 tasks, same model (`gpt-6.2-sol`), same effort (`low`).
- Prior baseline on the same model without P7 / canvas skill: `runs/2026-11-24-all51-html-sol`.

## Tools

- **Tokens:** `usage.outputTokens`, `usage.inputTokens`, `usage.cachedInputTokens`, and `usage.reasoningTokens` in each answer are what the model billed. To split an answer into parts, count each statement's `raw` text with tiktoken `o200k_base`.
- **Skill reads:** check `skillRead` and `toolCall` events in each answer JSON (`ms`, `path`, `allowed`, `bytes`).
- **Voice waits & streaming:** `node` can import `Design/present/canvas/timeline.js`. Compare recorded `partialStatement` timings and real Phonon voice audio (`voice/index.json`) for first sound, first part, voice waits, and wait seconds.
- **Off-spec statements:** `node Design/present/canvas/check.mjs <answer.json>…`
- **Seeing answers:** run `python3 evals/visual-formats/serve.py`, open `http://127.0.0.1:4178/` and pick the run (use `key.json` if reviewing blind).

## Questions

Answer each under its own heading, with numbers and the task ids behind them.

1. **Skill triggering & latency (`html+skill` arm):**
   - On which tasks did the model read `canvas/SKILL.md`, and on which did it skip it?
   - Did it follow the skill's trigger rule (read before `html()` for animations/pictures; skip for cards, charts, diagrams, screen marks, or speech-only)? Count true positives, false positives (read when no `html()` was used), and false negatives (wrote `html()` without reading the skill).
   - How much time (`ms`) and how many input/reasoning/output tokens did reading the skill add before first sound and first part?
2. **HTML opening size & voice pacing (`html` vs. `html+skill`):**
   - Compare opening `html()` character counts (target in skill: under ~600 chars) and `add()` chunk sizes (target: under ~300 chars).
   - Compare first sound, first part, voice waits, and total wait seconds using real Phonon audio and recorded partial statements.
3. **Contract adherence & motion quality (`html` vs. `html+skill`):**
   - Compare use of Oko's tokens/classes vs. raw colours/fonts/transitions/animations.
   - Compare `<p id="cap">` captions, `#id` updates, `add(to: "c.p:#id")`, `remove(at: ...)`, and SVG `viewBox` sizing (`388` on a `420` canvas).
   - Count off-spec statements (`check.mjs`), sanitized-away tags/properties, missing targets, and broken visuals.
4. **Modality routing & token budget (`html` vs. `html+skill`):**
   - Compare part counts (`html`, `card`, `chart`, `diagram`, `remove`) and total output/reasoning tokens per task and in aggregate.
   - Did the skill improve routing (fewer unnecessary `html()` parts where `card`/`chart`/`diagram` fits)?
5. **Blind visual & animation verdict:**
   - Across the tasks that used `html()` (especially `19`, `21`, `23`, `26`, `46`, `51`), where did `html+skill` produce clearly better visuals or animations, where was it worse, and where was it a tie?
6. **Anything else** you notice that we haven't asked about (e.g., refused tool calls, prompt/skill wording gaps to feed back to design).

## How to write it

- Change no file in the repository except your report, `evals/visual-formats/runs/2026-11-24-p6-all51-html-skill-vs-noskill/analysis.md`.
- Use plain words. For each finding, give the task id, arm, and concrete numbers or statements, and say why it matters. Use tables for numbers.
- Keep what you measured apart from what you think.
