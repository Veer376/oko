# Canvas P6 Prep — Bundled Skill Packaging & Eval Skill Catalog

Date: 2026-11-24
Branch: `canvas-eng` (rebased cleanly onto `visual-formats-canvas` `df1620b8`)

## What Changed

1. **Folder reference for `Resources/Skills` (`project.yml`, `Oko.xcodeproj/project.pbxproj`, `Tests/Agent/SkillCatalogTests.swift`)**:
   - Excluded `Skills` from the flat `Resources` group in `project.yml` and added `- path: Resources/Skills` with `type: folder` and `buildPhase: resources` (matching `HarnessSandbox` and `HarnessSandboxLicenses`).
   - Regenerated `Oko.xcodeproj` with `xcodegen generate --spec project.yml`; verified `project.pbxproj` registers `Resources/Skills` as `lastKnownFileType = folder` and does not flatten `SKILL.md` into the bundle root.
   - Added `SkillCatalogTests.testBundledCanvasSkillIsPresentInAppBundleAndListedBySkillCatalog()` to assert `Bundle.main` contains `Contents/Resources/Skills/canvas/SKILL.md` and `SkillCatalog` lists `canvas` (`scope == "bundled"`, `enabled == true`) in `snapshot.prompt`.

2. **Skill catalog in eval prompts & `exec_command` read support (`evals/visual-formats/run.py`, `Tests/Evals/VisualFormatEvalTests.swift`)**:
   - Added `bundled_skill_catalog()` and `include_skill_catalog` to `assemble_prompt()` in `run.py`, appending `\n\nSkill catalog (data):\n<compact sorted-keys JSON>` with the bundled `canvas` skill's `name`, `description`, and resolved `path`—matching `SkillCatalog.Snapshot.prompt` and `OkoAgentRuntime.swift`.
   - Added `--skill {none,with,both}` to `run.py prepare`:
     - `--skill none` (default): without-skill arm; omits `Skill catalog (data)` and sets `withSkill: false` on jobs.
     - `--skill with`: with-skill arm; appends `Skill catalog (data)` and sets `withSkill: true`.
     - `--skill both`: prepares both `<fmt>` (without-skill) and `<fmt>+skill` (with-skill) arms side by side in one run.
   - Updated `VisualFormatEvalTests.serveBundledSkillRead` to also read `exec_command`'s `"cmd"` JSON argument (in addition to `"path"`, `"file_path"`, and `"command"`), gated `skillsRoot` off when `job.withSkill == false`, and added unit test coverage for `exec_command` `{"cmd":"cat '...'"}`.

## Verified

- `xcodegen generate --spec project.yml`: **PASSED**; `Oko.xcodeproj/project.pbxproj` has `lastKnownFileType = folder` for `Resources/Skills` and zero flattened `SKILL.md in Resources` entries (`PBXPROJ_FOLDER_REF_OK`).
- Built app bundle (`Oko.app`): **PASSED**; `Contents/Resources/Skills/canvas/SKILL.md` is present (`9646` bytes) and `Contents/Resources/SKILL.md` does not exist (`BUNDLE_LAYOUT_OK`).
- `xcodebuild test`: **7/7 passed, 0 failures**:
  - `SkillCatalogTests`: **6/6 passed**, including `testBundledCanvasSkillIsPresentInAppBundleAndListedBySkillCatalog` (`0.004s`, confirms `SkillCatalog` discovers `canvas` with `scope == "bundled"`, `enabled == true`, and includes it in `snapshot.prompt`).
  - `VisualFormatEvalTests/testServeBundledSkillReadAllowsOnlyBundledSkillFiles`: **1/1 passed** (`0.003s`, confirms `read_file` and `exec_command` `"cmd"` reads under `Skills/`, refusing outside paths and shell chaining).
- `run.py prepare --name tmp-p6-prep-verify --formats html --tasks 04 --repeats 1 --skill both`: **PASSED** (`check.mjs` passed on both `html.md` and `html+skill.md`; `html.md` has no `Skill catalog (data)` line; `html+skill.md` appends the exact `Skill catalog (data):\n[{"description":...,"name":"canvas","path":".../Resources/Skills/canvas/SKILL.md"}]` block; `run.json` records `withSkill: false` vs `true`).

## Open

- None; ready for P6 live runs (asking user to confirm scope & quit their running Oko before launching).

## For design

- None.
