# Oko instructions

Oko uses one response style for typed and spoken requests. [Sources/Agent/prompts.md](../../Sources/Agent/prompts.md) owns identity, task behavior, access guidance, focused-field insertion, opening items for the user and the concise, expressive response style. The first line is the quick answer alone, at most eight words with no sentence attached; it also supplies the compact notch answer line.

[Sources/Agent/Skills/prompts.md](../../Sources/Agent/Skills/prompts.md) owns skill selection and reading guidance. The catalog contributes only generated skill metadata. Explicitly selected skill bodies travel with the user's input; implicit skill and reference reads use `exec_command` with normal resource consent.

## Order of the main prompt

The prompt follows the decisions the model makes, from its situation down to syntax:

```
who Oko is and where it runs
  → What you can do        show · act on screen · open and copy · run commands (foreground or background) · search · operate an app
  → Choose and work        lightest reliable path first; read results; report truthfully
  → Boundaries             confirmation, untrusted content, what `open` refuses, privacy of its workings
  → How to answer          spoken style; speak or show
  → The `oko` language     ways to show and act, canvas rules, call reference, examples
  → Automated wakeups      `<host_event>`: a matched `wait_for` step, a finished background command
```

Each fact has one owner. Tool mechanics stay in the tool's own description, the choice between tools stays here, and detail needed only for complex canvases stays in the canvas skill. The meaning of each runtime key is sent with the runtime facts, not in this cached text. Items waiting on a missing fact are in [parked prompt items](prompts.parked.md).

## Loading and assembly

`AgentPrompts` loads the two bundled Markdown files once per process, renders the opening app name and appends runtime facts: one line of meaning for each key the turn sends, then the JSON (working folder, available host actions, grants and open canvases). Markdown has no frontmatter, section-replacement configuration or voice override. Empty or missing resources fail loading rather than selecting a fallback prompt. `project.yml` copies the files into separate `Agent/` and `Agent/Skills/` resource folders so their identical filenames cannot collide.

Both runtimes receive the same main and skills text. Native Codex receives it through `developerInstructions` on thread creation/resumption. The direct Responses harness sends it through `instructions`, followed by the skill catalog. Workspace and host-action differences are data; they do not select another behavioral prompt. Tool descriptions and argument schemas remain owned by their tools. The harness appends the user's memory list after the skill catalog, read once per chat, and puts the local date and time (`now`) in the runtime context ([memory](MEMORY_SKILL.md)).

**The field the user is typing in** (28 November 2026, Aryaveer). When the user calls Oko with the cursor in a text field, a request about that text is nearly always answered best in the field itself: "correct this" should correct it there, not read a correction aloud. So the rule for `insert_here` is not part of the shared text. It lives in `Sources/Agent/prompts.dictation.md` (since 28 November 2026; the earlier `prompts.insert_here.md`, without dictation, is kept beside it for comparison and not loaded) and is placed at the top of the per-turn `instructions` only in a turn that has an unprotected focused field, the same turns whose `host_actions` list `insert_here`. In every other turn the model is told nothing about writing into a field. Not yet checked against the real model.

Both runtimes list `insert_here` and `open` through `AgentPrompts.hostActions`, which comes from `HostActionKind`. The harness's declared tools are `HarnessTools.definitions`: `exec_command`, `command_job` ([background commands](../execution/README.md#background-commands)), `view_image`, `clipboard`, `open` and `web_search`; insertion travels through host-action block events ([host actions](../host-actions/README.md)). Permissions and actual dispatch remain enforced by Swift.

## Input and history

User text, selected skill bodies and captured context/images remain user input. No separate presentation packet is emitted with a new message or steering input. Recording provenance still controls capture ownership, delivery and narration, but it does not choose another model persona or style.

Old Codex chats can contain versioned `Oko response instructions` or `Companion response instructions` packets. The timeline continues hiding recognized legacy packets. Unknown versions and malformed packets remain visible user text; history is not rewritten.

The repository's `AGENTS.md` governs engineering work and is not automatically loaded by the custom harness. Skills are discovered only from the configured user/workspace roots.

## Verification

Prompt tests check the exact bundled Markdown, common runtime prefix, JSON context, missing/empty resource failures and legacy history filtering. Client/runtime tests verify developer instructions on native start/resume, plain user input on turns/steering, selected-skill inputs and stable continuation prefixes. Recording tests retain cancellation, duplicate suppression, draft routing and input identity coverage without a presentation mode.

Rebuild and relaunch to apply bundled prompt edits. Automated checks establish assembly and lifecycle behavior; model compliance, physical voice quality and native UI acceptance require their own live evidence.
