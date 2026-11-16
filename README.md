# Oko

Status: a native notch activity surface and **one resizable conversation panel**. The notch uses the black/ink signature, animated eyes and icons, bundled Geist, a conversation reader and the panel's shared draft. The panel includes Account, General, Access and Diagnostics settings. First-run setup is required: saved ChatGPT sign-in is checked before offering login, and both voice models and the required permissions must be ready before normal interaction. See [the current notch/panel contract and evidence](docs/NOTCH_PANEL.md) and [the visual signature](Design/SIGNATURE.md). Signed installed-app and hardware acceptance is recorded separately from automated/fixture checks.

## Purpose

Build a native macOS voice assistant. Hold Command–Option, speak and release to send; or tap it to keep listening and press it again to send. The notch shows real capture, work and playback state without focusing another app. Click it or press Control–Space for the conversation, attachments, queue and composer. Voice-origin requests speak automatically; typed requests use explicit Speak.

Command–Option silences speech and starts capture immediately while the agent and its tools keep running. Release within 250 ms to latch listening on; a longer hold sends on release. While latched, the next press sends immediately. Final transcripts steer an active turn or start a new turn in the same conversation. Control–Option or the Stop button cancels recording, pending handoff, speech and agent work. The modifier monitor polls every 25 ms, so presses/releases entirely between samples can be missed.

Computer use runs through a separately installed MCP backend and signed helper; window context remains an independent feature. Native commands use resource permissions; the selected-app list manages a separate authority boundary. See [permissions and limits](docs/PERMISSIONS_IMPLEMENTATION.md), [privacy data flows](docs/PRIVACY.md) and [computer-use setup and ownership](docs/COMPUTER_USE_MCP.md).

## Project map
- [Product contract](docs/PRODUCT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Computer control: ownership, commands and acceptance](docs/COMPUTER_CONTROL.md)
- [Decisions](docs/DECISIONS.md)
- [Roadmap](docs/ROADMAP.md)
- [Test plan](docs/TEST_PLAN.md)
- [Integration tests and native Mac acceptance checklist](docs/INTEGRATION_TESTING.md)
- [Speech synthesis status and Phonon handoff](docs/LOCAL_TTS.md)
- [Local voice setup and worker packaging](docs/LOCAL_VOICE_PACKAGING.md)
- [Shared spoken-text formatting and streaming limits](docs/SPEECH_TEXT_FORMATTING.md)
- [Voice capture and transcription recovery diagnostics](docs/VOICE_RELIABILITY.md)
- [OpenClicky evaluation](docs/REFERENCE_OPENCLICKY.md)
- [Risks and questions](docs/QUESTIONS.md)
- [M0 shortcut/overlay research](docs/M0_RESEARCH.md)
- [Current Command + Option modifier-only shortcut](docs/COMMAND_OPTION_SHORTCUT.md)
- [Interaction tracing, timeline export and diagnostic logs](docs/INTERACTION_TRACING.md)
- [Correlated diagnostics, manual content capture and bounded agent inspection](docs/DIAGNOSTICS.md)
- [M0 run and manual verification](docs/M0_RUN.md)
- [M1 live transcription — implementation, validation and run guide](docs/M1_IMPLEMENTATION.md)
- [Historical M1 Gemini Live experiments](docs/M1_GEMINI_LIVE.md)
- [M2 Codex App Server agent, UI and test guide](docs/M2_CODEX_INTEGRATION.md)
- [Codex client design, runtime ownership and implementation](docs/CODEX_CLIENT_DESIGN.md)
- [Read the Codex implementation: roles, RPC, lifecycle and streaming](docs/CODEX_IMPLEMENTATION_GUIDE.md)
- [Memory architecture research: OpenAI, Claude Code and OpenClaw](docs/MEMORY_ARCHITECTURE_RESEARCH.md)
- [Oko instruction assembly and response styles](docs/OKO_INSTRUCTIONS.md)
- [Current notch, conversation panel, settings and acceptance](docs/NOTCH_PANEL.md)
- [Historical Paper & Ink implementation record](docs/SIDE_PANEL.md)
- [M1 background voice research](docs/M1_VOICE_RESEARCH.md)
- [M1 same-audio provider benchmarks — Groq/Gemini/Codex](docs/M1_AUDIO_BENCHMARK_2026-10-10.md)
- [Inside Codex — interactive architecture guide](docs/codex/atlas.html)

## Principle
Own the interaction and context boundaries. Keep the agent engine replaceable until experiments establish evidence. Expose a working demo publicly within a bounded seven-day probe; do not confuse a demo with validated product demand.

## Native M0 foundation (implemented)

The `Oko.xcodeproj` is generated from `project.yml` with XcodeGen. The talk shortcut is **Command + Option on either side of the keyboard**, supporting both tap-to-toggle and hold-to-talk with a 250 ms recognition threshold. **Control + Option** stops the interaction. It polls the macOS login session's modifier state rather than installing global keyboard event monitors. No keyboard permission prompt is requested. A Start/Stop recording action in the Oko menu provides a keyboard-independent fallback. Recording has no app-enforced duration limit; release or Stop ends capture. Capture, model loading and inference report separate errors. See the [current shortcut guide](docs/COMMAND_OPTION_SHORTCUT.md).

The native app and [public website](Website/README.md) share the `APP_DISPLAY_NAME` default in [Brand.xcconfig](Configuration/Brand.xcconfig). Override it for a native build:

```sh
xcodebuild -project Oko.xcodeproj -scheme Oko -configuration Release \
  APP_DISPLAY_NAME="Candidate Name" build
```

The app and agent use the resulting `CFBundleDisplayName`. Packaging can read that value from the built `Contents/Info.plist` for installer labels and filenames. The build product remains `Oko.app`; its executable, bundle ID, signing settings, preferences, storage paths and wire identifiers stay stable. The [launch checklist](LAUNCH_CHECKLIST.md) tracks the release bundle ID, website and wordmark separately.

The [design index](Design/README.md) links to the onboarding replica, notch and panel studies, and shared artwork.

### Notch and one conversation panel

- The built-in notched display is preferred. Idle leaves the physical notch bare; active shoulders carry animated eyes and one real activity. Brief events extend horizontally, with the eyes carrying the signal colour.
- Hover uses a 150 ms dwell and 220 ms exit grace. The expansion retains the conversation, selectable answers, request cards and a one-line composer. The reader grows to 296 points and keeps its height while hovered or active. Typing `/` replaces the thread with commands in the same viewport; `/copy` and `/speak` target the last answer. Stop, Steer and Force Stop share the composer's primary button.
- Clicking opens/focuses the panel; Control–Space toggles it. Voice never opens or focuses it. Hiding presentation preserves work, playback and the draft.
- The panel starts at 440 × 620 points, resizes from 360–640 points wide and remembers size/position per display. Only its header drags the window. The gear opens settings over the same editor and reading position.
- Notchless Macs use a stationary top-center activity surface while active and for event notifications; it hides while idle. There is no cursor-follow fallback.

The composer microphone dictates into the existing draft; clicking its waveform finishes capture without submitting. The global talk shortcut retains its existing send-on-completion behavior. See [the panel presence contract](docs/PANEL_PRESENCE.md).

System appearance is the default, with explicit Light/Dark choices; the notch stays black. Portable values live in [Design/tokens.json](Design/tokens.json); deterministic generators produce native tokens, matching [CSS variables](Design/oko.css) and the signature icon paths. The eye engine has a web/native frame parity fixture.

### Voice and reasoning

Voice uses **Parakeet Ultra** for recognition and **Phonon 31M English** for playback on Apple Silicon (macOS 15+). Onboarding prepares the two local models; the app ships both workers and one fixed voice. See [voice setup and packaging](docs/LOCAL_VOICE_PACKAGING.md), [local STT](docs/LOCAL_STT.md), and [local TTS](docs/LOCAL_TTS.md).

Requests share one Codex conversation; new input steers an acknowledged active turn. Historical queue recovery remains explicit. Stop/Force Stop and history retain their existing owners. New conversations use shared Scratch; historical chats retain their folders. The source default now constrains commands through native resource permissions, with This chat / Always grants for additional files, folders and network access. Application/website enforcement and signed acceptance remain separate work. See [permissions implementation and limits](docs/PERMISSIONS_IMPLEMENTATION.md). Codex is the default runtime and uses its own home and ChatGPT sign-in inside Oko. A [Debug-only direct Responses runtime](docs/HARNESS_PLAN.md#2-turn-loop-without-tools) implements streaming, screenshots and an in-memory chat; it has an independent Continue with ChatGPT flow using the public Responses API. Its signed voice/Stop acceptance is pending. Switching models preserves the current chat and draft. Opening the panel prepares the runtime without submitting a prompt. See [the Codex client](docs/CODEX_CLIENT_DESIGN.md) and [model selection](docs/CODEX_MODELS.md).

## Computer Use module

### Native driver ownership — mandatory fork policy

**Only [`Veer376/cua`](https://github.com/Veer376/cua) is the maintained native CUA driver source.** Oko's runtime uses the separately signed `/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local` (`com.trycua.driver.local`), not the upstream official `/Applications/CuaDriver.app` binary. The local driver carries our `select_text` API. Installing upstream's official binary, silently falling back to it, or substituting `tanishqkancharla/cua` is a regression.

See [ComputerUse/README.md](ComputerUse/README.md), [the exact source pin](ComputerUse/sources.lock.json), [runtime installer](ComputerUse/scripts/install-upstream-runtime.py), and [agent contract](ComputerUse/AGENTS.md). Review upstream PRs in our fork, merge/cherry-pick explicitly with history and focused regression tests, pin a reviewed commit and build/sign/test from that source before activating a runtime profile. **Never overwrite a signed driver or running control session just to get a green build.** The old `ComputerUse/patches/native-identity.patch` is archived historical material; it is not silently applied to the new canonical fork.

Native Computer Use source now lives in [`ComputerUse/`](ComputerUse/README.md) in this repository. The Swift `ComputerUseBridge` owns accepted-turn authorization and Stop; the separate TypeScript MCP/JavaScript worker owns execution, and the signed CuaDriver owns macOS input and observation. A shared repository does **not** combine those processes or grant permissions. Build and test the module independently with `cd ComputerUse && npm ci --ignore-scripts && npm run check`. Installed runtime packaging and deployment remain separate operations, with no automatic cutover when source changes.

## Invocation context

Voice context and `/context` send bounded focused-field/selection evidence and the captured window image to Codex on submission. Source identity is selected before presentation; field and image acquisition are independent. `/screenshot` attaches just the window image and its source metadata. Context is historical evidence; existing computer-use tools acquire fresh action references. See [the context contract](docs/WINDOW_CONTEXT.md) and [explicit screenshot behavior](docs/SCENE_CAPTURE.md). Signed capture previously passed for a native text-view fixture and Chrome New Tab. That capture check predates direct image delivery for `/context`.

See [M2 architecture, safety boundaries, verification and manual checklist](docs/M2_CODEX_INTEGRATION.md).

## Draft and conversation ownership

Opening the panel captures nothing. `/context` stages invocation evidence and the available window image; `/screenshot` stages the image alone with its source metadata. File pickers, paste and drop stage immutable copies. Skills apply to the next accepted input only. History, attachments, tool details, previews and native text input remain in the same conversation.

Voice binds the visible conversation draft at shortcut press. When Settings is open, the hidden draft is preserved and voice submits separately. Later presentation changes cannot redirect that recording. Silence, failure or cancellation preserves the bound draft. Hiding presentation never cancels speech/work; explicit Stop does.

See [the current ownership and verification record](docs/NOTCH_PANEL.md). Earlier [M0](docs/M0_RUN.md), [M1](docs/M1_IMPLEMENTATION.md), [M2](docs/M2_CODEX_INTEGRATION.md), [pill](docs/PILL_MAIN_INTEGRATION.md) and [Paper & Ink](docs/SIDE_PANEL.md) documents/images are historical implementation evidence, not the current UI.
