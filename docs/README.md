# Documentation

New here? Read the [project's README](../README.md) and [Building Oko](BUILDING.md), then pick the part you care about. [Testing](INTEGRATION_TESTING.md) says how each part is checked.

Most pages were written while a part was being built, and carry a date. Some still speak of things that are gone: a conversation panel beside the screen, Codex as the engine, a sandbox for commands. Where a page and the code disagree, the code is right.

## How Oko works

| Topic | Guides |
| --- | --- |
| Agent | [Code ownership](../Sources/Agent/README.md), [prompts](agent/OKO_INSTRUCTIONS.md), [parked prompt items](agent/prompts.parked.md), [memory across chats](agent/MEMORY_SKILL.md), [command execution and background jobs](execution/README.md), [Claude provider](agent/CLAUDE_PROVIDER.md), [requests to the model](oko-harness/REQUEST_PLAN.md), [speed](oko-harness/SPEED.md), [benchmark](oko-harness/benchmark/README.md), [open issues](oko-harness/OPEN_ISSUES.md) |
| Voice | [Shortcuts](voice/COMMAND_OPTION_SHORTCUT.md), [live mode](voice/LIVE_MODE.md), [transcription](voice/LOCAL_STT.md), [speech](voice/LOCAL_TTS.md), [what is read aloud](voice/SPEECH_TEXT_FORMATTING.md), [narration](voice/LIVE_NARRATION.md), [reliability](voice/VOICE_RELIABILITY.md), [turning other apps down](voice/AUDIO_DUCKING.md), [worker packaging](voice/LOCAL_VOICE_PACKAGING.md) |
| Presentation | [Notch and conversation](ui/NOTCH_PANEL.md), [setup](ui/NOTCH_ONBOARDING.md), [Markdown/math](ui/MARKDOWN_MATH.md), [point on screen](oko-present/point/plan.md), [quick actions](oko-present/quick-actions/plan.md), live presentation (how it works, [host events & wait_for](oko-present/live-presentation/host-events-and-wait-for-plan.md)), [Oko alive](oko-alive/README.md) ([canvas spec](oko-alive/canvas.md), [canvas v2 decisions](oko-alive/canvas-v2.md), [canvas look: colour, drawing in, sound](oko-alive/canvas-look.md), [canvas work brief](oko-alive/canvas-work-brief.md), [research: how agents write visual answers](<oko-alive/research/reports/Generative UI formats for agents.md>)) |
| Context and control | [Window context](context/WINDOW_CONTEXT.md) and [its contract](context/SCREEN_CONTEXT_CONTRACT.md), [screenshots](context/SCENE_CAPTURE.md), [iPhone screenshot handoff](context/IPHONE_HANDOFF.md), [open, clipboard and oko actions](host-actions/README.md) ([plan](host-actions/PLAN.md)), [writing at the cursor](quick-composer-insert/README.md), computer use ([API](cua/API.md), [permissions](cua/PERMISSIONS.md), [decisions](cua/DECISIONS.md), [plan](cua/PLAN.md), [integration](cua/MAIN_INTEGRATION.md), [browsers](cua/BROWSER.md), [open issues](cua/OPEN_ISSUES.md), [driver](../ComputerUse/README.md)) |
| Diagnostics | [Capture and inspection](diagnostics/DIAGNOSTICS.md), [a turn of the agent](oko-harness/DIAGNOSTICS.md), [tracing](diagnostics/INTERACTION_TRACING.md), [timing](diagnostics/AGENT_OBSERVABILITY.md), [map](diagnostics/OBSERVABILITY_MAP.html), [viewer](../DeveloperTools/DiagnosticsViewer/README.md), [dashboard plan](diagnostics/DASHBOARD_PLAN.md) |
| Product | [Product](product/PRODUCT.md), [privacy](product/PRIVACY.md), [release readiness](product/LAUNCH_READINESS.md) |
| Next | [Splitting AppCoordinator](APP_COORDINATOR_SPLIT.md), a plan |

## Earlier versions, kept for their reasons

| Topic | Pages |
| --- | --- |
| The whole app | [Architecture](ARCHITECTURE.md): its identifiers, data path and reliability rules still hold. [Decisions](DECISIONS.md) |
| Codex as the engine, until 21 November 2026 | [Implementation](agent/CODEX_IMPLEMENTATION_GUIDE.md), [client design](agent/CODEX_CLIENT_DESIGN.md), [account](agent/CODEX_ACCOUNT.md), [models](agent/CODEX_MODELS.md), [latency](agent/CODEX_LATENCY.md), [atlas](agent/codex/README.md) |
| Its replacement | [Harness build plan](HARNESS_PLAN.md), [conversation history plan](agent/CONVERSATION_HISTORY_PLAN.md) |
| The sandbox for commands | [Requirements](product/PERMISSIONS.md), [implementation](product/PERMISSIONS_IMPLEMENTATION.md) |

## Files on the Mac

Oko keeps its files in `~/.oko`, defined by [AppDirectories](../Sources/AppDirectories.swift): `History`, `diagnostics`, `harness`, `memory`, `permissions`, `providers`, `scratch`, `skills` and `voice-models`. Shell commands start in `scratch` and run with the user's access to the Mac. Folders of earlier versions in `~/Library/Application Support` are left alone.

## Where new pages go

Current behavior belongs in the guide of its part. Raw evidence belongs with its evaluation, linked from a short report: [captures, measurements and scripts](../evaluations/evidence/), [evaluation runs](../evaluations/), and [evals](../evals/README.md), which are run and reviewed by hand, starting with [visual formats](../evals/visual-formats/README.md). When a file moves, its links, runners and fixture paths move with it.
