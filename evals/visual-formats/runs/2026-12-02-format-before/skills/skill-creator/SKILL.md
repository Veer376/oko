---
name: skill-creator
description: Create, update, or suggest reusable user skills stored in ~/.oko/skills. Use when the user asks to create, edit, or package a reusable workflow into a skill, or when a repeated multi-step workflow is worth proposing as a reusable skill. Do not use for one-off tasks or project-specific configuration that should stay in a repository.
---

# Skill Creator

Build concise, durable, reusable skills for Oko in `~/.oko/skills/<skill-name>/`.

## When to Suggest a Skill

If the user completes or repeats a multi-step workflow that would clearly save time in future turns, briefly suggest turning it into a reusable skill in `~/.oko/skills/<skill-name>/`. Never create or edit a skill unsolicited—show the proposed name, scope, and behavior, and wait for explicit confirmation before writing.

## Semantic Guardian Gate (Mandatory Before Creating or Editing)

Instructions are easy to corrupt; a single over-specific line cascades into a maintenance loop. Apply all five checks before writing or editing any skill:

1. **Require a concrete reason.** State the exact reason before editing: *"The change is needed because: [specific broken behavior, wrong output, or recurring workflow]."* If the reason is vague ("make it cleaner", "add more detail"), stop and ask the user to be specific.
2. **Classify the change:**
   - **Script bug** (wrong output, crash) → allowed.
   - **Semantic error** (wrong logic, stale reference, contradiction) → allowed.
   - **Generalization improvement** (removes a hardcoded assumption so it works across more inputs) → allowed only if it passes Step 3.
   - **Specificity addition** (hardcodes project-specific values or narrows scope) → **block**; keep it in project config, session state, or user input.
   - **Scope creep** (adds responsibility the skill doesn't own) → **block**.
3. **Generalization test (for new rules or edits):** Ask *"Does this rule hold true across every context this skill could apply to?"* Test against at least three meaningfully different scenarios from the domain. If it fails even one, keep it dynamic (runtime question or project state), not hardcoded in the skill.
4. **Ownership check:** Verify the instruction does not already belong to another skill, Oko's built-in prompts, or a project file. Redirect to the right owner instead of duplicating.
5. **Hard rules:**
   - **One reason, one change.** Break multi-reason edits apart and evaluate separately; no "while we're here" edits.
   - **Move toward generalization, never away from it.**
   - **Fewer words is better.** Prefer removing text over adding it; apply the deletion test (if removing a line leaves the workflow equally clear and safe, delete it).
   - **Encode the current contract, not decision history.** State the accepted behavior positively; omit rejected alternatives or prior discussion unless a negative rule prevents a real recurring failure.

## Where Skills Live & Sandbox Rules

- Save user skills in **`~/.oko/skills/<skill-name>/`** unless the user explicitly specifies another directory.
- Built-in Oko skills live inside `Oko.app/Contents/Resources/Skills` and are read-only; never edit the app bundle.
- To create or update a skill with `exec_command`, request write access to `~/.oko/skills` via `resources` (write). Never touch `~/.oko/harness` or `~/.oko/permissions`.

## Skill Structure & Progressive Disclosure

Every skill folder is named after the skill (lowercase letters, digits, hyphens; under 64 characters; short action-oriented name):

```text
~/.oko/skills/<skill-name>/
├── SKILL.md            # Required: YAML frontmatter + concise entrypoint
├── scripts/            # Optional: deterministic helpers for repeated operations
├── references/         # Optional: conditional schemas, API docs, or mode guides
├── assets/             # Optional: templates or files copied into generated output
└── agents/openai.yaml  # Optional: UI metadata or explicit-only invocation policy
```

Design for three-stage disclosure:
1. **Frontmatter (`name`, `description`):** Always loaded for skill selection. Keep `description` concise and discriminating—state what the skill does, when it applies, and a clear boundary for when it should not activate.
2. **`SKILL.md` body:** Loaded only when the skill is used. Keep it as short as the task permits while retaining essential workflow, tool choices, real constraints, and links to supporting references.
3. **Supporting resources:** Create `scripts/`, `references/`, or `assets/` only when their concrete benefit justifies them. Link each reference from `SKILL.md` and explain when to read it. Avoid auxiliary files (`README.md`, changelogs, copied manuals).

## Invocation Policy

- Keep automatic skill discovery enabled by default.
- Only set explicit-only invocation (`$skill-name`) when the user explicitly requests it, by adding `agents/openai.yaml`:
  ```yaml
  policy:
    allow_implicit_invocation: false
  ```
- Never infer explicit-only mode just because a skill performs sensitive actions—keep it discoverable and require user confirmation immediately before the actual mutation.

## Author, Verify & Review

1. Draft `SKILL.md` (and any needed scripts/references) cleanly with no placeholder text.
2. If updating an existing skill, check for an existing `~/.oko/skills/<skill-name>/SKILL.md` first and preserve unrelated policy/metadata fields.
3. Validate:
   - Confirm valid YAML frontmatter with exact single `name` and `description` fields (<= 128 KB `SKILL.md`, no symlinks escaping the skill root).
   - Run any new or changed scripts on a real sample input to verify observable behavior.
   - Re-read `SKILL.md` top to bottom and apply the Semantic Guardian deletion test.
4. Present the exact saved path and a concise summary (or diff) for the user to review.
