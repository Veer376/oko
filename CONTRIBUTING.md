# Contributing to Oko

First build Oko as the [README](README.md#build-it) says. `scripts/setup.sh` also prepares everything the tests need.

Oko is under the [GPL, version 3 only](LICENSE). What you contribute comes in under the same licence, `GPL-3.0-only`.

<!-- BEFORE PUBLISHING: say how somebody reports a security problem in private. -->

## Run the tests

```sh
scripts/test-integration.sh all
```

This runs 1,083 Swift tests and 59 Python tests in about 3 minutes on an M5, plus the first build. It needs no account and no permission, and it leaves the Oko you use and its chats alone, because the tests get a home folder of their own. Tests that need a microphone, a model or another app skip themselves, 43 of them today. Each run leaves about 160 tiny settings files in `~/Library/Preferences`, which nothing uses.

To run one group, name it. The first word is that home folder, so keep it:

```sh
TEST_RUNNER_CFFIXED_USER_HOME="$PWD/build/test-home" xcodebuild test -project Oko.xcodeproj -scheme Oko -destination 'platform=macOS' -derivedDataPath build/tests CODE_SIGNING_ALLOWED=NO -only-testing:OkoTests/LiveTurnTests
```

The packages `Island`, `DynamicNotchKit` and `AudioDucking` have tests of their own, and all of them pass:

```sh
swift test --package-path Packages/Island
```

[Tests/README.md](Tests/README.md) says which folder tests what. [Testing](docs/INTEGRATION_TESTING.md) has the checks with a real microphone, real speakers and a signed app.

## What fails today

The run ends with `Failed: signature icons` and `Failed: Swift tests`. Both were there before your change.

**The signature icons.** Some icons in `SignatureIconArtwork.swift` were added by hand, and the generator does not know them. Run `generate-signature-icons.py` only with `--check`, because without it the script removes icons Oko uses.

**Nine Swift tests**, on 22 December 2026:

```text
AgentNarrationAccumulatorTests  testCompletedTextIsComparedAndDeliveredWithoutItsBlocks
CanvasCoordinatorTests          testLiveNativeCanvasLightsWhatTheSpokenSentenceBrought
IslandIntegrationTests          testInsertBurstsCarryTheDestinationAndDoNotAnnounceIntoAnotherTurn
                                testLiveDictationIsNotARequestAndFinalizationHasNoOldForm
                                testOnlyMicrophonePreparationShowsCaptureLoader
OkoActionPresentationTests      testCanvasStatementsCoalesceIntoSingleRowPerCanvasID
OkoAgentRuntimeTests            testFollowUpPreservesRawOutputsButRemovesEarlierCaptureAfterItsFileIsRemoved
SpeechCoordinatorTests          testActualShortcutTapStartsListeningAndSecondPressSendsWithoutStoppingAgent
                                testHarnessVoiceUsesStreamedSpeechAndStopAllowsTheNextAnswer
```

Two more fail now and then: `testSteerAfterLastRequestCompletedBeforeTurnEndsMakesOneMoreRequest` in `OkoAgentRuntimeTests` and `testProgressLightStartsAtTenPercentWithOneBottomStroke` in `VoiceModelInstallerTests`. Any other failure is new. To find out whether the test or the code is wrong in one of these is a good first change.

## Propose a change

1. Before a big change, open an issue and say what you want to change and why. A small fix can come straight as a pull request.
2. Keep one change per pull request. [AGENTS.md](AGENTS.md) has the rules for the code, for people and for agents.
3. Add a test that fails without your change.
4. A change to how Oko looks starts in [Design](Design/README.md), which runs in a browser. The Swift code follows.
5. A change to what Oko tells the model ([prompts.md](Sources/Agent/prompts.md)) needs answers to look at. [The evals](evals/README.md) say how to get them. They use your own ChatGPT plan.
6. Write in the pull request what you checked, what you did not check, and which tests failed.

GitHub runs only a few of the Python checks so far, so please run the tests yourself.

Never add a key, a recording, a picture of your own screen, or a file from `~/.oko`.

If you add code, a font, a sound or a text that somebody else made, say where it is from. Its licence has to fit GPL 3.0, and it needs a line in the [notices](THIRD_PARTY_NOTICES.md).
