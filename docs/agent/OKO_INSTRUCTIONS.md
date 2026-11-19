# Oko instructions

Oko uses one response style for typed and spoken requests. [Sources/Agent/prompts.md](../../Sources/Agent/prompts.md) owns identity, task behavior, access guidance, focused-field insertion, opening items for the user and the concise, expressive response style. The first line is the quick answer alone, at most eight words with no sentence attached; it also supplies the compact notch answer line.

[Sources/Agent/Skills/prompts.md](../../Sources/Agent/Skills/prompts.md) owns skill selection and reading guidance. The catalog contributes only generated skill metadata. Explicitly selected skill bodies travel with the user's input; implicit skill and reference reads use `exec_command` with normal resource consent.

## Loading and assembly

`AgentPrompts` loads the two bundled Markdown files once per process, renders the opening app name and appends JSON runtime facts: the working folder and available host actions. Markdown has no frontmatter, section-replacement configuration or voice override. Empty or missing resources fail loading rather than selecting a fallback prompt. `project.yml` copies the files into separate `Agent/` and `Agent/Skills/` resource folders so their identical filenames cannot collide.

Both runtimes receive the same main and skills text. Native Codex receives it through `developerInstructions` on thread creation/resumption. The direct Responses harness sends it through `instructions`, followed by the skill catalog. Workspace and host-action differences are data; they do not select another behavioral prompt. Tool descriptions and argument schemas remain owned by their tools.

Both runtimes list `insert_here` and `open` through `AgentPrompts.hostActions`, which comes from `HostActionKind`. The harness's declared tools are `exec_command` and `web_search`; insertion and opening travel through host-action block events ([host actions](../host-actions/README.md)). Permissions and actual dispatch remain enforced by Swift.

## Input and history

User text, selected skill bodies and captured context/images remain user input. No separate presentation packet is emitted with a new message or steering input. Recording provenance still controls capture ownership, delivery and narration, but it does not choose another model persona or style.

Old Codex chats can contain versioned `Oko response instructions` or `Companion response instructions` packets. The timeline continues hiding recognized legacy packets. Unknown versions and malformed packets remain visible user text; history is not rewritten.

The repository's `AGENTS.md` governs engineering work and is not automatically loaded by the custom harness. Skills are discovered only from the configured user/workspace roots.

## Verification

Prompt tests check the exact bundled Markdown, common runtime prefix, JSON context, missing/empty resource failures and legacy history filtering. Client/runtime tests verify developer instructions on native start/resume, plain user input on turns/steering, selected-skill inputs and stable continuation prefixes. Recording tests retain cancellation, duplicate suppression, draft routing and input identity coverage without a presentation mode.

Rebuild and relaunch to apply bundled prompt edits. Automated checks establish assembly and lifecycle behavior; model compliance, physical voice quality and native UI acceptance require their own live evidence.
