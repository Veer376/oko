# Oko

Oko is a voice assistant that lives in your Mac's notch. Press two keys once and talk, hands-free: it answers aloud, draws while it explains, and stops to listen when you cut in. It can also do the thing for you.

![Oko draws how a rocket reaches orbit: the rocket lifts off, turns, and circles the Earth](docs/media/oko-draws.gif)

*"Show me how a rocket reaches orbit." This is Oko's own drawing, shortened. In the app it speaks while it draws.*

Three things to ask it:

1. Press ⌘⌥ (Command and Option) once, let go, and say **"Show me how a heat pump works."** Oko draws while it explains. Talk over it whenever you like: its voice fades and it listens to you.
2. Look at a chart or an error and ask **"What does this mean?"** Oko sees your screen.
3. Click into a mail and say **"Write that I'll be ten minutes late."** Oko writes it where your cursor is.

| Keys | What they do |
| --- | --- |
| Press ⌘⌥ once, let go, talk | [Live mode](docs/voice/LIVE_MODE.md), a hands-free conversation. Oko notices when you have finished, answers, and listens again |
| Press ⌘⌥ again in live mode | While Oko listens: send now. While it answers, or before you have said anything: leave. A minute of silence ends it too |
| Hold ⌘⌥, talk, let go | Ask just one question |
| Stop, in the notch or in the menu | End what Oko is doing. Outside live mode, the keys only silence its voice |
| ⌃Space | Open the conversation, to read or to type |

With everything you ask by voice, Oko sends the model a picture of your whole screen. [What leaves your Mac](#what-leaves-your-mac-and-what-stays)

## Install it

Paste this into Terminal:

```sh
curl -fsSL https://withoko.com/install.sh | bash
```

**Oko can run commands on your Mac without asking first.** [What that means](#what-leaves-your-mac-and-what-stays)

It downloads the newest release, checks it, puts it into Applications and opens it, without a password. Run the same line again to update: your chats, sign-in and permissions stay. [The script](scripts/install.sh) · [What it does with an Oko you already have](https://withoko.com/download/) · [Releases](https://github.com/Veer376/oko/releases)

Apple has not checked this app: that takes a paid membership, and this project has none yet. So there is no file to download with a browser, because macOS would refuse to open it. If you would rather trust only the source, [build it](#build-it).

**You need**

- A Mac with Apple Silicon (M1 or newer), macOS 15 or newer and 2 GB of free disk space
- One of these for it to think with. You can add the others later:
  - a [Claude API key](https://platform.claude.com/settings/keys). Fastest, and Anthropic bills you for what you use
  - a ChatGPT account. Oko answers through your own plan
  - an [OpenAI API key](https://platform.openai.com/api-keys). OpenAI bills you for what you use

**The first start.** Oko asks for one of the three, downloads two voice models (768 MB), and asks macOS for three permissions: the microphone, Screen Recording, and control of other apps. The last one has a different name in each macOS:

| macOS | Page in System Settings → Privacy & Security | What you do there |
| --- | --- | --- |
| 15 and 26 | Accessibility | Turn Oko on |
| 27.0 to 27.2 | Device Control and Data Access | Turn Oko on |
| 27.3 and newer | System & App Protection Override | Press **+** and choose Oko, then **Override System Protections**. **Choose Apps** instead limits Oko to the apps you pick |

On macOS 27.3 and newer, Oko may be missing from the Screen Recording list too. Press the top **+** there and choose it. Oko keeps the steps for both beside System Settings until you are done. We follow Apple's description and what other apps report for 27.3; we have not run Oko on it yet.

## Build it

You need Xcode 27 (version 27.3 needs macOS 26.6 or newer), 8 GB of free disk space, and XcodeGen and Node.js 18 or newer: `brew install xcodegen node`

```sh
git clone https://github.com/Veer376/oko.git
cd oko
scripts/setup.sh
```

The last command checks your Mac, says what is missing and how to get it, and prepares everything else. It never uses sudo and installs nothing outside this folder. The first time takes 3 to 4 minutes on an M5, because it builds the driver Oko uses to click in other apps.

Then open `Oko.xcodeproj`, choose the Oko scheme and press ⌘R. Or stay in the terminal:

```sh
xcodebuild -project Oko.xcodeproj -scheme Oko -derivedDataPath build/xcode build
open build/xcode/Build/Products/Debug/Oko.app
```

The first build takes about 5 more minutes.

**Who signs it.** macOS remembers Oko's permissions by who signed the app. Setup uses the Apple Development certificate on your Mac, and Xcode makes one from a free Apple account. Without an account, run `scripts/setup.sh --no-account`: Oko still builds, but macOS asks for its permissions again after every build. [More about building](docs/BUILDING.md)

## What leaves your Mac, and what stays

**This goes to Anthropic or OpenAI, whichever model you chose:**

- Your words as text, the chat so far, and the list of things Oko remembers about you.
- **With everything you ask by voice: a picture of your whole screen**, with every window you can see on it. No setting turns this off. In live mode Oko takes it each time you pause, and sends the newest one. A question you type takes no picture.
- With that picture: the title of the window in front, the file or web address it shows, the text of the field you are in, and the text you selected.
- When Oko guides you through steps: a new picture after each step.
- Whatever Oko looks at while it works: the output of its commands, and the files and pictures it opens.

**This stays on your Mac:**

- Your voice. One model on the Mac turns it into text, and another one speaks the answer.
- Your chats with the pictures sent in them, what Oko remembers, your sign-in and keys, and the voice models. All of it is in `~/.oko`. A chat stays there until you delete the folder `~/.oko/History`, because there is no button for it yet.
- A log for finding bugs, also in `~/.oko`. It keeps the text of requests, answers and tool results for up to 24 hours, and times, models and outcomes, without that text, for up to 90 days. Settings has a button that deletes the text.

Oko collects no usage statistics. It gets the voice models from huggingface.co, and its drawings can load pictures from other websites. [The details](docs/product/PRIVACY.md)

> [!WARNING]
> **Oko runs shell commands as you, and nothing asks you first.** It can read, change and delete whatever you can. Its instructions tell the model to confirm before it sends, buys or deletes something, but nothing enforces that. A web page, a mail or anything else it reads can contain words that try to steer it, and Oko cannot reliably tell. [How commands run](docs/execution/README.md)

## What works, and what does not yet

This version has been used on one Mac, an M5 with macOS 27. There it does this:

- Hands-free conversation that you can interrupt
- Drawings while it speaks: marks on your screen, and pages with charts, diagrams and equations
- Answers about what is on your screen. You can also type a question in the notch
- Step-by-step help: it marks the next button and waits until you have clicked it
- Writing into the field you are in, opening apps and websites, web search, and commands that keep running in the background
- Memory across chats, and your own skills in `~/.oko/skills`
- A single click, key press or typed text in the app you are looking at, at most two for each answer. It does not ask first
- Longer work in other apps by itself. This is off until you switch it on in Settings, and it asks for each app

Not yet:

- **Hardly tried on other Macs.** After every release, GitHub installs Oko on macOS 15, 26 and 27, without a notch, and looks whether it opens. Everything after the welcome (sign-in, permissions, talking to it) has only been used on our one Mac.
- **Not tried at all:** building it with a free Apple account.
- **An OpenAI key** was tried with one account. A new account may have limits we have not seen. Oko then shows OpenAI's own message.
- Oko speaks English only.
- If somebody near you talks as loudly as you do, hands-free Oko can take them for you.
- Screenshots you send from an iPhone cross your own network unencrypted. This is off until you switch it on.
- The keys ⌘⌥ cannot be changed.
- Oko does not update itself, and does not say when there is a new version. Run the install line again.

## Find your way in the code

The way of one question:

```text
                                                              ┌─► speech, made on this Mac
you ask ─┬─► microphone ─► text, made on this Mac ─┬─► model ─┼─► marks and drawings
         └─► picture of the screen, selected text ─┘          └─► actions and tools
```

The model is ChatGPT or Claude. Oko speaks, draws and acts while the answer is still arriving, and what a tool returns goes back to the model.

[OkoApp.swift](Sources/OkoApp.swift) starts the app. [AppCoordinator.swift](Sources/AppCoordinator.swift) connects all the parts below. It has grown too long, and there is a [plan to split it](docs/APP_COORDINATOR_SPLIT.md).

| Folder | What is in it | Open this first |
| --- | --- | --- |
| `Sources/Agent` | The conversation with the model, its tools, chats and memory | [OkoAgentRuntime.swift](Sources/Agent/OkoAgentRuntime.swift), then [prompts.md](Sources/Agent/prompts.md) |
| `Sources/Voice` | Microphone, speech to text, when a turn ends, speaking | [LiveTurn/LiveTurnDetector.swift](Sources/Voice/LiveTurn/LiveTurnDetector.swift) |
| `Sources/Stage` | Everything Oko draws, in step with its voice | [StageCoordinator.swift](Sources/Stage/StageCoordinator.swift) |
| `Sources/OkoActions` | What an answer can do besides text: say, ring, click, write | [OkoActionKind.swift](Sources/OkoActions/OkoActionKind.swift) |
| `Sources/Context` | What Oko sees when you ask | [InvocationContextLease.swift](Sources/Context/InvocationContextLease.swift) |
| `Sources/ComputerControl` | Working in other apps by itself | [ComputerUseBridge.swift](Sources/ComputerControl/ComputerUseBridge.swift) |
| `Sources/Presentation` | First start, Settings, the text field | [NotchOnboarding.swift](Sources/Presentation/NotchOnboarding.swift) |
| `Sources/Diagnostics` | The log that stays on the Mac | [DiagnosticStore.swift](Sources/Diagnostics/DiagnosticStore.swift) |
| `Packages/Island` | The notch: its states, eyes and icons | [IslandReducer.swift](Packages/Island/Sources/IslandCore/IslandReducer.swift) |
| `Workers/Speech` | Two small programs that run the voice models | [ParakeetWorker/main.swift](Workers/Speech/Sources/ParakeetWorker/main.swift) |
| `ComputerUse` | Builds the driver that clicks and types | [README.md](ComputerUse/README.md) |
| `Design` | The look, tried out as web pages before it goes into Swift | [README.md](Design/README.md) |
| `Tests`, `evals` | Tests, and questions whose answers are judged by hand | [README.md](Tests/README.md) |
| `docs` | A page for each part | [README.md](docs/README.md) |

**Want to help?** [CONTRIBUTING.md](CONTRIBUTING.md) says how to run the tests and propose a change. The most useful thing right now: install Oko on a Mac we have not tried, and [tell us](https://github.com/Veer376/oko/issues/new/choose) how the first start went.

## Licence

Copyright 2026 Aryaveer. Oko is free software under the [GNU General Public License](LICENSE), version 3 only (`GPL-3.0-only`). You may use, study, change and share it. When you give Oko or a changed version to others, pass on its source code under the same licence. It comes without any warranty.

Parts made by others keep their own licences, listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

If you publish your own version, give it its own name and icon.
