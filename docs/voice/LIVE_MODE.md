# Live mode: a hands-free conversation

**Double-tap ⌘⌥** and talk. Oko sends when you have finished, answers, and listens again, so the conversation goes on without the keys. The microphone stays on while Oko answers: say something and Oko goes quiet at once; if you said words, it listens to them, and if it was only a noise, it goes on from the same word.

| To | Do |
| --- | --- |
| send now | tap or hold ⌘⌥ while it listens |
| cut in | talk, or say "stop" |
| leave | tap ⌘⌥ while Oko answers, tap before saying anything, press Esc, or say nothing for a minute |

A failed answer or an ordinary recording also ends the conversation. Holding ⌘⌥ still works as push-to-talk.

Hands-free turns send no screenshot: its upload was the largest wait before the answer (about 0.6 s of it with Claude, measured 18 December). Ask with a hold of ⌘⌥ when the screen matters.

```text
double tap ─► listening ─► the turn ends ─► answering ─► the answer and its speech finish ─► listening again
                  ▲                             │ a voice ─► Oko pauses ─► the words
                  └──────── a person's ◄────────┴── nobody's ─► Oko goes on
```

`AppCoordinator.liveConversation` holds the state (`listening`, `answering`). `scheduleLiveContinuation()` starts the next listening once the agent is idle, speech is done and nothing is being recorded or sent. Drawing that stays on screen does not hold the conversation.

## One microphone for the whole conversation

A conversation's first turn, like push-to-talk, uses the plain microphone. When that turn is sent, [ConversationMicrophone](../../Sources/Voice/Capture/ConversationMicrophone.swift) opens one stream in the background and keeps it open until the conversation ends. Every later turn is a stretch of that stream, so nothing opens or closes between turns and no first word is lost. Opening takes about a second, in which Oko is still thinking.

| Output | Microphone | Why |
| --- | --- | --- |
| speakers | Apple's voice-processing unit | removes what the Mac plays, Oko's voice included |
| headphones | the plain unit, with push-to-talk's boost | there is no echo; voice processing between a built-in microphone and Bluetooth headphones gave recordings without words |

A Bluetooth speaker looks like headphones to macOS. If Oko reads its own words twice there, that output gets the voice-processing unit from the next answer on.

Rules that are easy to break, all measured on 21 December ([NativeConversationAudioStream](../../Sources/Voice/Capture/ConversationAudioStream.swift)):

- From creation to disposal, the voice-processing unit makes every other microphone client in the app about 36 dB quieter, and a second input unit does not open at all. So no other recording runs beside it, and it cannot be prepared during the first turn.
- Creating it takes 0.6–1.1 s and disposing of it 0.1–0.5 s, each blocking its thread. None of it runs on the main actor.
- Its speaker side needs a source, so it plays silence. Without one macOS reports an I/O fault on every cycle.
- Its audio is not boosted. Boosting it also raises what is left of Oko's voice, which then passes for a person.
- It lowers other sound by 4 dB while open, the least macOS allows. Oko does not lower other apps itself meanwhile.

## Talking over Oko

[TalkOverDetector](../../Sources/Voice/LiveTurn/TalkOverDetector.swift) hears every chunk while Oko answers.

```text
0.12 s of voice within 0.2 s, at -40 dBFS or more ─► Oko pauses
   0.3 s of quiet ─► Parakeet reads all of it ─┬─ no words, or only Oko's own ─► Oko goes on from the same word
                                               └─ any others ──────────────────► Oko stops and listens
   still talking ─► read again every 0.4 s; any word from after the pause is a person's
```

- **Whose words.** What is left of Oko's voice can still be read as words. [OwnVoice](../../Sources/Voice/LiveTurn/OwnVoice.swift) compares them with what Oko has been given to say: when every neighbouring pair is found there, with about a third of the letters different at most, they are Oko's. One word alone must be one of Oko's exactly, and not loud, so "stop" is a person.
- **False alarms get rarer.** A noise that paused Oko has to be louder to do so again in that answer; Oko's own voice, for the rest of the conversation. Its first 1.5 s of speaking ask for -30 dBFS, because echo cancellation is still finding its place. Once it has read its own words three times, it stops pausing first and speaks on until it has read someone else's.
- **On headphones** nothing removes typing, so Oko always reads the words first and speaks on through noises.
- **Nothing is lost.** The next recording begins 0.15 s before the first loud sound.
- A pause nobody ends ends by itself after 4 s.

Cutting in stops the speech, not the answer: the new words reach the turn in progress, as when ⌘⌥ is held during an answer. Words spoken while the last turn is still being sent wait for it.

## How a turn ends

[LiveTurnDetector](../../Sources/Voice/LiveTurn/LiveTurnDetector.swift) reads the words at each pause of 0.3 s. How they end ([RequestEnding](../../Sources/Voice/LiveTurn/RequestEnding.swift)) sets the quiet that ends the turn:

| The words so far | Quiet needed |
| --- | --- |
| "What does the red line mean?" | 0.6 s |
| "Open the second tab." | 0.9 s |
| "Set a timer for 10.", "Hey." | 1.2 s |
| "Open Safari and search for" | 2 s |
| none: a cough, typing | the turn goes on |

None of these is certain. In 452 of the founder's requests a question was the end 64% of the time and a statement 48%. Short waits are still right, because ending early costs little: the answer takes about a second to be heard, and a person who goes on before then only adds to the request.

`LiveMode.turnJudge` also asks Apple's on-device model ([TurnJudge](../../Sources/Voice/LiveTurn/TurnJudge.swift)); a SEND ends the turn at once and anything else waits for 2 s. It is off: at pauses in the recordings of 18 December it was right 24 to 26 times in 30 and took 0.3–0.5 s a verdict.

Sending is the same path as releasing the keys (`keyUp()`): Parakeet transcribes the whole recording once more, and the request goes to the model without a screenshot.

## Switches

Set with `defaults write dev.macvoicecompanion.prototype <key> -bool YES|NO`; deleting the key restores the default.

| Key | Default | Read at |
| --- | --- | --- |
| `LiveMode.listenWhileAnswering` | on | each send |
| `LiveMode.turnJudge` | off | each listening |

## Seeing what happened

The trace records `liveListeningStarted`, `liveTurnEnded` (its frame count is the quiet waited, in 16 kHz frames) and `liveInterrupted`. The diagnostics journal records `conversationMicrophoneOpened`, `…Closed` and `…Failed` with their duration and devices, and one `talkOver` event for each decision: what it was (`began`, `person`, `ownVoice`, `noWords`), its level, the level needed, its length and the number of words. `listened` sums up each answer, so a voice that was missed can be explained.

## Measured, and not yet

21 December, MacBook speakers and microphone at 25–75% volume, as the level six of ten 20 ms windows hold:

- A person talking over Oko: -22 dBFS (one real sentence). Oko would have paused 0.12 s after its first loud sound and read it correctly 0.67 s in.
- What is left of Oko's voice: at most -47 dBFS in 28 of 29 takes, -42 in the other. After someone else had talked in the room, its next sentence came back at -31 dBFS.
- Parakeet reads a sentence in about 80 ms, and in about 280 ms after a minute of quiet before it. Its process stops 30 s after its last reading; starting it again adds about 0.4 s.

`scripts/test-integration.sh native-mic` speaks a sentence from the Mac and fails if that is heard as a person. It skips where the room is not quiet beforehand.

Not measured: a whole conversation with a real person on this build, headphones on real hardware, other Macs and rooms, and the wait from the end of speech to the first sound of the answer.

Not built: a short spoken acknowledgement at the send, the "Hey Oko" wake word, and sending at the pause before the turn has ended.
