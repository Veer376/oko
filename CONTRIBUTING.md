# Contributing to Oko

First build Oko as the [README](README.md#build-it) says. `scripts/setup.sh` also prepares everything the tests need.

Oko is under the [GPL, version 3 only](LICENSE). What you contribute comes in under the same licence, `GPL-3.0-only`.

**Looking for something to do?** Take an issue marked [good first issue](https://github.com/Veer376/oko/labels/good%20first%20issue), or something from [what does not work yet](README.md#what-works-and-what-does-not-yet). Say in the issue that you are on it.

**Found a security problem?** Please don't open a public issue. [Security](SECURITY.md) says how to report it privately. How we treat each other is in the [code of conduct](CODE_OF_CONDUCT.md).

## Run the tests

```sh
scripts/test-integration.sh all
```

This runs about 1,100 Swift tests and 60 Python tests in about 3 minutes on an M5, plus the first build. It needs no account and no permission, and it leaves the Oko you use and its chats alone, because the tests get a home folder of their own. Tests that need a microphone, a model or another app skip themselves, 45 of them today. All others pass, so a failure is new. A test that fails gets two more tries, because a few wait for drawing or for a clock. Each run leaves about 160 tiny settings files in `~/Library/Preferences`, which nothing uses.

To run one group, name it. The first word is that home folder, so keep it:

```sh
TEST_RUNNER_CFFIXED_USER_HOME="$PWD/build/test-home" xcodebuild test -project Oko.xcodeproj -scheme Oko -destination 'platform=macOS' -derivedDataPath build/tests CODE_SIGNING_ALLOWED=NO -only-testing:OkoTests/LiveTurnTests
```

> [!WARNING]
> **Do you use Oko on this Mac? Then don't run its tests with ⌘U in Xcode**, or with `xcodebuild` without that first word. They would run in your real home folder and can write an old copy of your chat list over the current one. A chat you just started can then vanish from the list, although its file stays in `~/.oko/History`.

The packages `Island`, `DynamicNotchKit` and `AudioDucking` have tests of their own, and all of them pass:

```sh
swift test --package-path Packages/Island
```

[Tests/README.md](Tests/README.md) says which folder tests what. [Testing](docs/INTEGRATION_TESTING.md) has the checks with a real microphone, real speakers and a signed app.

## Propose a change

1. Before a big change, open an issue and say what you want to change and why. A small fix can come straight as a pull request.
2. Keep one change per pull request. [AGENTS.md](AGENTS.md) has the rules for the code, for people and for agents.
3. Add a test that fails without your change.
4. A change to how Oko looks starts in [Design](Design/README.md), which runs in a browser. The Swift code follows.
5. A change to what Oko tells the model ([prompts.md](Sources/Agent/prompts.md)) needs answers to look at. [The evals](evals/README.md) say how to get them. They use your own ChatGPT plan.
6. Write in the pull request what you checked, and what you did not check.

GitHub builds Oko from a fresh clone and runs the same tests for every pull request that changes code. When this is your first pull request, a maintainer starts that check by hand.

Never add a key, a recording, a picture of your own screen, or a file from `~/.oko`.

If you add code, a font, a sound or a text that somebody else made, say where it is from. Its licence has to fit GPL 3.0, and it needs a line in the [notices](THIRD_PARTY_NOTICES.md).
