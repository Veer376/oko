# Splitting AppCoordinator

[AppCoordinator.swift](../Sources/AppCoordinator.swift) has 2,317 lines, because it does ten jobs besides its own. This page is the plan to give each of them an owner. Nothing has moved yet.

Its own job is to build the parts of Oko, connect them, and decide what needs several of them: may the person act now, Stop, sleep and wake, quit. About 800 lines are for that, and they stay.

## The ten jobs, in the order to move them

| Step | Job | Lines | New owner | Tests that protect it today |
| --- | --- | --- | --- | --- |
| 1 | The model and how long it thinks: the list, the saved choice, loading | 130 | `ModelChoice` in `Sources/Agent` | `AgentModelSettingsTests`, two in `ModelProviderTests` |
| 2 | The first start: what each step asks for and checks | 280 | `SetupFlow`, next to `NotchOnboarding` | `NotchOnboardingTests` |
| 3 | Pictures from an iPhone: the switch, the code, the window | 80 | `IPhoneHandoff`, next to `IPhoneHandoffServer` | `IPhoneHandoffServerTests` for the settings, none for a picture that arrives |
| 4 | The debug menu that inserts test text | 80 | `ComposerInsertDebug`, next to `ComposerInserter` | none |
| 5 | Showing, deleting and exporting the log | 25 | `Sources/Diagnostics` | none |
| 6 | Messages Oko sends by itself: a guided step was clicked, a job ended | 70 | `HostEvents`, next to `HostEventEnvelope` | `BackgroundCommandWakeupsTests` for a job that ended, none for a click |
| 7 | What the notch shows | 225 | `NotchContent`, next to `IslandActivitySource` | `IslandIntegrationTests` (3 fail today) |
| 8 | Which parts of an answer are spoken | 65 | `AnswerSpeech`, next to `ConversationSpeechPolicy` | `SpeechCoordinatorTests` (2 fail today) |
| 9 | Talking: the keys, recording, the hands-free conversation | 360 | `TalkSession` in `Sources/Voice` | `SpeechCoordinatorTests`, `AgentInstructionTests` |
| 10 | Sending a transcript or a draft, and changing chats | 190 | `ChatSession`, next to the composer | `AgentInstructionTests`, `NotchOnboardingTests` |

Steps 1 to 6 can happen while somebody else works on hands-free mode, because they leave the talking code alone. The first start has a few lines inside that code. They stay there until step 9.

## Do the model choice first

- It has its own state and its own task, and it contains no voice code.
- Only Settings, the composer's menu and two test files use it.
- The first start reads its list in six places, so step 2 becomes simpler.

```text
                 load the list · select · may it change now?
AppCoordinator ──────────────────────────────────────────────► ModelChoice ──► Settings reads it
               ◄──────────────────────────────────────────────
                 changed: new trace, prepare the agent, redraw
```

Three things it does today have no test. Write these tests before anything moves:

1. A list that arrives after a newer request is dropped.
2. Each model gets back the thinking level it had last time.
3. When the chosen model has left the list and sign-in is finished, the first model takes over.

Then move the code as it is, let `SettingsView` read `ModelChoice`, and delete the old properties.

## Rules for every step

1. One job per commit. A commit that moves code changes no behavior.
2. Where the table says "none" or "fail today", write or repair the tests first, in a commit of their own.
3. State moves together with every function that changes it. AppCoordinator keeps no copy.
4. A new owner gets functions or existing types. It never gets AppCoordinator itself.
5. Extensions in more files are no solution: the state stays where it is, and has to give up `private`.

Step 9 is the risky one. Seven fields describe one conversation, and thirteen functions change them. Move it once hands-free mode has settled and the two failing tests are repaired. Its new owner needs one state that says everything, in place of the seven fields.
