# Building Oko

The [README](../README.md#build-it) has the short version. This page has the rest: who signs the app, what a build does, what it takes, and what to do when it stops.

## Who signs Oko

macOS keeps each permission together with a rule that says which app may use it. The rule comes from the app's signature, so the signature decides how often you are asked.

| You have | Run | The rule names | macOS asks |
| --- | --- | --- | --- |
| an Apple Development certificate | `scripts/setup.sh` | Oko's bundle ID and your certificate | once |
| more than one | `scripts/setup.sh --team ABCDE12345` | the same | once |
| no Apple account | `scripts/setup.sh --no-account` | this exact build | again after every change |

Setup writes its answer into `Configuration/Local.xcconfig`, which git ignores. [The example](../Configuration/Local.xcconfig.example) explains each line. Keep the bundle ID once Oko has its permissions, because under a new one macOS asks for all of them again.

**A certificate from a free account.** In Xcode, open Settings, then Accounts, and add your Apple account. Then choose Manage Certificates, +, Apple Development. Free accounts get provisioning profiles that end after seven days. Oko uses no profile, so that should not matter, but nobody has tried it yet.

**A paid membership** is only needed to give the app to other people. That takes a Developer ID certificate and Apple's notarization.

**If System Settings shows Oko as allowed and Oko still asks**, the entry belongs to an older build. `tccutil reset All <your bundle ID>` makes macOS forget the old answers.

Checked on 22 December 2026 by reading the signatures of several builds: with a certificate the rule stayed the same, and without one every build had its own. The permission windows themselves were not tried.

## What a build does

```text
scripts/setup.sh
  ├─ the Mac and its tools           checked, never installed
  ├─ Configuration/Local.xcconfig    who signs
  ├─ ComputerUse/tools               a copy of Rust for the driver alone
  ├─ ComputerUse/vendor              the driver's source, at the commit in sources.lock.json
  ├─ ComputerUse/build/native        the driver, and a record of its source and hash
  └─ Oko.xcodeproj                   written from project.yml

Xcode compiles Oko and adds to Oko.app/Contents
  ├─ Helpers/OkoScriptHost           runs the agent's JavaScript for computer use
  ├─ Helpers/cua-driver              clicks and types
  ├─ Helpers/ParakeetWorker.app      speech to text    ┐ a package of their own,
  ├─ Helpers/PhononWorker.app        text to speech    ┘ in Workers/Speech
  └─ Resources/CanvasWeb             the page Oko draws on, packed by Node.js
```

- `Oko.xcodeproj` is generated. Change `project.yml` and run `SWIFT_DETERMINISTIC_HASHING=1 xcodegen generate --spec project.yml`, or your change is lost the next time somebody does. The variable keeps XcodeGen from writing two groups of files in a random order.
- The build refuses a driver whose source commit, uncommitted changes or hash differ from the record. After a change to `ComputerUse/sources.lock.json`, run `scripts/setup.sh` again.
- Every version is fixed: the Swift packages in `Package.resolved`, the libraries of the drawing page by hash in `Design/present/canvas/bundle.mjs`. After you change one, bring the [licence notices](../THIRD_PARTY_NOTICES.md#when-a-version-changes) up to date.

## What it takes

| Step | Time | Download | Disk |
| --- | --- | --- | --- |
| `scripts/setup.sh`, the first time | 3 to 4 minutes | 235 MB | 2.3 GB in `ComputerUse/` |
| The first build | 5 minutes | at most 600 MB | 1.9 GB in `build/`, 0.6 GB in `~/Library/Caches` |
| The first start | not measured | 768 MB of voice models | the same, in `~/.oko` |

Measured on 22 December 2026 in a fresh clone with an empty home folder, on an M5 with macOS 27.0.1 and Xcode 27.3. Other builds ran on that Mac at the same time.

## Give it another name

`APP_DISPLAY_NAME` in [Brand.xcconfig](../Configuration/Brand.xcconfig) is the name people see, in the app and on the website. To try another one:

```sh
xcodebuild -project Oko.xcodeproj -scheme Oko -configuration Release \
  APP_DISPLAY_NAME="Candidate Name" build
```

The app and the agent read it as `CFBundleDisplayName`, and a script that packs the app can read it from the built `Contents/Info.plist`. Everything else keeps its name: `Oko.app`, the executable, the bundle ID, the signature, the preferences and the folders on disk.

## Only a Claude key

At the first start Oko asks for a ChatGPT sign-in, and that step cannot be skipped. The field for a Claude key is in Settings, which opens only when the first start is done. Until that is fixed, save the key where Settings would save it. Copy the key, then run this before you start Oko for the first time:

```sh
mkdir -p -m 700 ~/.oko/providers
(umask 077; pbpaste > ~/.oko/providers/claude-api-key)
```

Oko should then find Claude's models and accept that step as done. This was read in the code and not tried.

## Where Oko keeps its files

Everything is in `~/.oko`: chats, memories, sign-in, voice models and the log. All copies of Oko on a Mac use this one folder, whatever their name or bundle ID, and they all listen to ⌘⌥. So quit an installed Oko before you start your own build. Only the choices in Settings are separate, because macOS keeps them by bundle ID.

## When it stops

| It says | What to do |
| --- | --- |
| `No "Mac Development" signing certificate matching team ID "none yet, run scripts/setup.sh"` | Run `scripts/setup.sh`. `Configuration/Local.xcconfig` is missing |
| `Node.js not found` | Install Node.js, or set `OKO_NODE` in `Configuration/Local.xcconfig` |
| `build/native/manifest.json` is missing, or the driver "differs" | Run `scripts/setup.sh` again. It builds the driver anew |
