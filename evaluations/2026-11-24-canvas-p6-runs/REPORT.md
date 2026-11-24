# Canvas P6 — Live Eval Run (`html` Without Skill vs. With Bundled Canvas Skill)

Date: 2026-11-24
Branch: `canvas-eng` (base: `visual-formats-canvas` `df1620b8` + P6 prep `4dde523`)

## Run Details

- **Run folder**: `evals/visual-formats/runs/2026-11-24-p6-all51-html-skill-vs-noskill`
- **Model & effort**: `gpt-6.2-sol`, `effort: low`, `repeats: 1`
- **Tasks**: All `51` approved tasks (`01`–`51`)
- **Arms**:
  - `html`: without-skill arm (no `Skill catalog (data)` block, bundled skill reads disabled)
  - `html+skill`: with-skill arm (`Skill catalog (data):` advertising bundled `Resources/Skills/canvas/SKILL.md`, read-only access to bundled skill files enabled)
- **Analysis brief**: `evals/visual-formats/runs/2026-11-24-p6-all51-html-skill-vs-noskill/analysis-prompt.md` (per P6 rules, answers were not analysed here)

## Recorded Run Metrics

- **Answers written**: `102 / 102` (`0` errors, `0` ignored commentary statements)
- **Streaming events**: `683` `partialStatement` events recorded across the `102` answers
- **Skill reads (`exec_command` / `skillRead`)**: `4` tool calls total, `4` allowed (`0` denied), all reading `canvas/SKILL.md` (`9,646` bytes) in the `html+skill` arm:
  - `19-html+skill-1.json` at `2,907 ms`
  - `26-html+skill-1.json` at `2,828 ms`
  - `33-html+skill-1.json` at `3,487 ms`
  - `51-html+skill-1.json` at `3,913 ms`
- **Phonon TTS (`voice.py`)**: Completed; `voice/index.json` written with `378` spoken audio entries (`.m4a`, `13 MB` total)

## Open

- The 6 draft animation tasks (`52`–`57`) remain in `evals/visual-formats/tasks/drafts/` awaiting approval before running them as a follow-up P6 batch.
- Analysis of the `102` answers is left to a separate analysis agent using `evals/visual-formats/runs/2026-11-24-p6-all51-html-skill-vs-noskill/analysis-prompt.md`.

## For design

- None; ready for blind review in `evals/visual-formats/serve.py` and handoff to the analysis agent.
