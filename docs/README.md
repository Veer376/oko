# Documentation

Current implementation guides are grouped by subsystem. [Architecture](ARCHITECTURE.md), [engineering decisions](DECISIONS.md), and [testing and Mac acceptance](INTEGRATION_TESTING.md) are the main entry points.

| Topic | Guides |
| --- | --- |
| Agent | [Code ownership](../Sources/Agent/README.md), [prompts](agent/OKO_INSTRUCTIONS.md), [parked prompt items](agent/prompts.parked.md), [memory across chats](agent/MEMORY_SKILL.md), [command execution and background jobs](execution/README.md), [Codex implementation](agent/CODEX_IMPLEMENTATION_GUIDE.md), [models](agent/CODEX_MODELS.md), [Claude provider](agent/CLAUDE_PROVIDER.md) |
| Voice | [Shortcuts](voice/COMMAND_OPTION_SHORTCUT.md), [live mode](voice/LIVE_MODE.md), [transcription](voice/LOCAL_STT.md), [speech](voice/LOCAL_TTS.md), [worker packaging](voice/LOCAL_VOICE_PACKAGING.md) |
| Presentation | [Notch and panel](ui/NOTCH_PANEL.md), [setup](ui/NOTCH_ONBOARDING.md), [Markdown/math](ui/MARKDOWN_MATH.md), [point on screen](oko-present/point/plan.md), [quick actions](oko-present/quick-actions/plan.md), [host events and wait_for](oko-present/live-presentation/host-events-and-wait-for-plan.md), [Oko alive (in design)](oko-alive/README.md) ([canvas spec](oko-alive/canvas.md), [canvas v2 decisions](oko-alive/canvas-v2.md), [research: how agents write visual answers](<oko-alive/research/reports/Generative UI formats for agents.md>), [canvas look: colour, drawing in, sound](oko-alive/canvas-look.md), [canvas work brief](oko-alive/canvas-work-brief.md)) |
| Context and control | [Window context](context/WINDOW_CONTEXT.md), [screenshots](context/SCENE_CAPTURE.md), [iPhone screenshot handoff](context/IPHONE_HANDOFF.md), [computer use](computer-use/COMPUTER_CONTROL.md), [open, clipboard and oko actions](host-actions/README.md), [native rewrite](cua/PLAN.md), [browser control context](cua/BROWSER.md) |
| Diagnostics | [Capture and inspection](diagnostics/DIAGNOSTICS.md), [timing](diagnostics/AGENT_OBSERVABILITY.md), [viewer](../DeveloperTools/DiagnosticsViewer/README.md), [dashboard plan](diagnostics/DASHBOARD_PLAN.md) |
| Product and access | [Product](product/PRODUCT.md), [privacy](product/PRIVACY.md), [resource permissions](product/PERMISSIONS_IMPLEMENTATION.md), [release readiness](product/LAUNCH_READINESS.md) |

App-owned files use `~/Library/Application Support/Oko/`, defined by [AppDirectories](../Sources/AppDirectories.swift). Its subfolders are `Scratch`, `Codex`, `Harness`, `Permissions`, `Diagnostics`, and `VoiceModels`. Shell commands start in `Scratch` and run with the user’s macOS access. No data is migrated from the previous `MacVoiceCompanion` root; existing files remain untouched. Existing voice models already use the Oko path.

[Oko harness](oko-harness/benchmark/README.md) and [quick composer insertion](quick-composer-insert/README.md) are maintained independently. Their directory contents and existing entry paths are preserved. The [harness build plan](HARNESS_PLAN.md) remains at its stable location.

[History](history/) contains completed briefs, old milestones, research, and dated investigations; it is not the current implementation contract. [Evaluation evidence](../evaluations/evidence/) retains captures, measurements, and reproduction scripts. Existing evaluation runs remain under [evaluations](../evaluations/). [Evals](../evals/README.md) holds design evals that are run and reviewed by hand, starting with [visual formats](../evals/visual-formats/README.md).

Current behavior belongs in the relevant subsystem guide; dated records belong in history. Raw evidence belongs with its evaluation, linked from a short report. Changes to file locations include their links, runners, and fixture paths.
