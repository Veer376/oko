# Live mode: a hands-free conversation

**Press ⌘⌥ once** and talk. Oko sends when you have finished, answers, and listens again, so the conversation goes on without the keys. The microphone stays on while Oko answers: say something and its voice begins to fade at once; if you said words, it stops and listens to them, and if it was only a noise, its voice comes back and goes on.

| To | Do |
| --- | --- |
| send now | press ⌘⌥ while it listens |
| cut in | talk, or say "stop" |
| leave | press ⌘⌥ while Oko answers or before saying anything, use Stop, or say nothing for a minute |

A failed answer or an ordinary recording also ends the conversation. Holding ⌘⌥ asks one question, as push-to-talk. The press that starts a conversation never stops work Oko is doing; what is said next joins it. Extra taps within 1.5 s of a press that counted do nothing. Oko's clicks play at half their volume inside a conversation, because they come with every turn. How a press is read: [voice shortcuts](COMMAND_OPTION_SHORTCUT.md).

Every turn is sent with a picture of the screen, as a held question is: see [what Oko sees](#what-oko-sees).

```text
one press ─► listening ─► the turn ends ─► answering ─► the answer and its speech finish ─► listening again
                 ▲                             │ a voice ─► Oko fades ─► the words
                 └──────── a person's ◄────────┴── nobody's ─► Oko goes on
```

`AppCoordinator.liveConversation` holds the state (`listening`, `answering`). `scheduleLiveContinuation()` starts the next listening once the agent is idle, speech is done and nothing is being recorded or sent. Drawing that stays on screen does not hold the conversation.

## One microphone for the whole conversation

A conversation's first turn, like push-to-talk, uses the plain microphone. When that turn is sent, [ConversationMicrophone](../../Sources/Voice/Capture/ConversationMicrophone.swift) opens one stream in the background and keeps it open until the conversation ends. Every later turn is a stretch of that stream, so nothing opens or closes between turns and no first word is lost. Opening takes about a second, in which Oko is still thinking.

| Output | Microphone | Why |
| --- | --- | --- |
| speakers | Apple's voice-processing unit | removes what the Mac plays, Oko's voice included |
| headphones | the plain unit | there is no echo; voice processing between a built-in microphone and Bluetooth headphones gave recordings without words |

A Bluetooth speaker looks like headphones to macOS. If Oko reads its own words twice there, that output gets the voice-processing unit from the next answer on.

Rules that are easy to break, all measured on 21 December ([NativeConversationAudioStream](../../Sources/Voice/Capture/ConversationAudioStream.swift)):

- From creation to disposal, the voice-processing unit makes every other microphone client in the app about 36 dB quieter, and a second input unit does not open at all. So no other recording runs beside it, and it cannot be prepared during the first turn.
- Creating it takes 0.6–1.1 s and disposing of it 0.1–0.5 s, each blocking its thread. None of it runs on the main actor.
- Its speaker side needs a source, so it plays silence. Without one macOS reports an I/O fault on every cycle.
- **No gain may change by itself.** The loudness of a voice is what tells the person at the Mac from others in the room. macOS's automatic gain, on by default in this unit, moved between +3 and +40 dB within one conversation and made both equally loud; with it off a voice comes through at a steady +24 dB. Oko's own boost is left out for the same reason. Parakeet reads voices down to -60 dBFS as well as loud ones.
- The plain microphone delivers a voice about 12 dB louder. Both are put on one scale (`MicrophoneScale`), so what Oko learned about a voice in one turn holds in the next. The first turn is boosted for the words, and passes its loudness from before the boost along.
- It lowers other sound by 4 dB while open, the least macOS allows. Oko does not lower other apps itself meanwhile.

## Talking over Oko

[TalkOverDetector](../../Sources/Voice/LiveTurn/TalkOverDetector.swift) hears every chunk while Oko answers.

```text
0.12 s of voice within 0.2 s, about as loud as the person was ─► Oko's voice begins to fade
   0.3 s of quiet ─► Parakeet reads all of it ─┬─ no words, or only Oko's own ─► its voice comes back
                                               └─ any others ──────────────────► Oko stops and listens
   still talking ─► read again every 0.4 s; any word from after the fade is a person's

Oko's voice   full ─ 0.1 s ─► -8 dB ─ 0.5 s ─► silent, and waits there
                                   nobody ─► full again within 0.15 s, from where it is
```

- **The fade.** Oko speaks on while its voice falls evenly in decibels, and is silent about when the words have been read. If they are not, it keeps its place in silence. What it said softly is not repeated. An answer that has not begun to speak waits instead. [SpeechFade](../../Sources/Voice/Speech/SpeechFade.swift) works on the audio itself, so a busy app cannot make the level jump or lose a word.

- **How loud.** At most 8 dB softer than the person usually is, and never more than -34 dBFS; -40 dBFS while they have not been heard. So someone 12 dB quieter, across the room, does not count.
- **Whose words.** What is left of Oko's voice can still be read as words. [OwnVoice](../../Sources/Voice/LiveTurn/OwnVoice.swift) compares them with what Oko has been given to say: when every neighbouring pair is found there, with about a third of the letters different at most, they are Oko's. One word alone must be one of Oko's exactly, and not loud, so "stop" is a person. Oko can be heard for 0.75 s after it noticed the voice: the fade, and 0.25 s until the room is still. From then on any word is a person's, whatever it says.
- **False alarms get rarer.** A noise that made Oko fade has to be louder to do so again in that answer; Oko's own voice, for the rest of the conversation. Its first 1.5 s of speaking ask for -30 dBFS, because echo cancellation is still finding its place. None of this ever asks for more than the person's own loudness. Once it has read its own words three times, it no longer fades first and speaks on until it has read someone else's.
- **On headphones** nothing removes typing, so Oko always reads the words first and speaks on through noises.
- **Nothing is lost.** The next recording begins 0.15 s before the first loud sound.
- Not decided after 4 s, its voice comes back by itself.

Cutting in stops the speech, not the answer: the new words reach the turn in progress, as when ⌘⌥ is held during an answer. Words spoken while the last turn is still being sent wait for it.

## What Oko sees

Each turn carries the screen as it was when the person fell quiet, not as they began: they may have changed the window while talking.

```text
press ─ captured ─ talking ─ pause of 0.3 s ─ captured again ─┬─ the turn ends (0.6 s or later) ─► sent with it
                                 ▲                            └─ they go on ─┐      the earlier picture is deleted
                                 └───────────────────────────────────────────┘
```

- **Haiku 5.5 answers later with a picture:** its first word came 0.6 s later on ordinary questions (1.0 s without one, 1.7 s with), because it then thinks first more often. The picture itself costs less than 0.1 s ([measured](../oko-harness/benchmark/screenshot-size/README.md#claude-haiku-55)).
- **The capture adds no wait of its own.** It took about 0.15 s, and the turn never ends sooner than 0.3 s after it began. Words that are ready wait 0.5 s for it at most; then the turn goes without it. `AppCoordinator.lookAtScreen()` starts it, told by `LiveTurnDetector.onPause`.
- **Nothing is captured while nobody talks.** Only a voice the detector takes for the person's has pauses.
- **Sent by a press**, without a pause: the capture starts as the keys go down, unless there is one from the last second.
- **One picture in the chat.** The newest turn carries its picture; earlier ones become notes the model can open again with `view_image` ([why](../oko-harness/benchmark/screenshot-size/OLD_PICTURES.md)).
- **The same rules as a held question**: the Screen Recording permission, protected fields, 1024 px. Pointing at the screen and writing at the cursor work from the same capture.

## How a turn ends

[LiveTurnDetector](../../Sources/Voice/LiveTurn/LiveTurnDetector.swift) reads the words at each pause of 0.3 s. A pause is not silence, which a room with other people in it never has: it is when nothing comes near the loudness of the person's own voice any more ([SpeechActivity](../../Sources/Voice/LiveTurn/SpeechActivity.swift)). How the words end ([RequestEnding](../../Sources/Voice/LiveTurn/RequestEnding.swift)) sets how long the pause has to last:

| The words so far | Pause needed |
| --- | --- |
| "What does the red line mean?" | 0.6 s |
| "Open the second tab." | 0.9 s |
| "Set a timer for 10.", "Hey." | 1.2 s |
| "Open Safari and search for" | 2 s |
| none: a cough, typing | the turn goes on |

The nearer the rest of the room comes to the person's loudness, the longer the pause has to be. After words that break off, both waits add up, because the person may only have gone on softer.

| Everything else stays below the person by | 20 dB | 16 dB | 12 dB | 9 dB | 6 dB | 4 dB |
| --- | --- | --- | --- | --- | --- | --- |
| The pause lasts at least | – | 1 s | 1.5 s | 2.2 s | 3.5 s | 6 s |

- **The person's loudness** is what the loudest 0.6 s of their speech reach. Oko remembers it for their last 10 turns, also between conversations, until it is quit. The middle one is how loud they usually are, and a voice opens a turn only within 8 dB of that (`PersonsVoice`).
- **Someone who moved away.** On the built-in microphone, when nobody has reached that for 5 s, any voice from -45 dBFS up may be theirs, and what was said in those 5 s counts. The price: someone else who talks near the Mac is then heard too. On other microphones the 8 dB stay, because nothing else keeps the room out there.
- **Another kind of microphone** (built-in or not) starts over: the same voice arrives at another level.
- **Nobody at the Mac.** Into the built-in microphone, a voice fainter than -45 dBFS is never the person's. How loud a near voice is on other microphones is not known, so there any voice that stands out of the room may be.
- **What is sent** is the person's part: up to 0.4 s after their last loud sound and, once their voice is known, from 3 s before their first.
- **Limits.** 20 s of sound without one breath (0.3 s in which everything stays 9 dB below the person), or two minutes in all, ends the turn and sends it. A minute without the person ends the conversation. Words that take over 3 s to read count as unsure.

None of these is certain. In 452 of the founder's requests a question was the end 64% of the time and a statement 48%. Short waits are still right, because ending early costs little: the answer takes about a second to be heard, and a person who goes on before then only adds to the request.

`LiveMode.turnJudge` also asks Apple's on-device model ([TurnJudge](../../Sources/Voice/LiveTurn/TurnJudge.swift)); a SEND ends the turn at once and anything else waits for 2 s. It is off: at pauses in the recordings of 18 December it was right 24 to 26 times in 30 and took 0.3–0.5 s a verdict.

Sending is the same path as releasing the keys (`keyUp()`). The words already read at the pause are the request. A turn sent with the keys is read as a whole.

## Switches

Set with `defaults write <bundle ID> <key> -bool YES|NO`, where the bundle ID is the `OKO_BUNDLE_ID` of your `Configuration/Local.xcconfig`; deleting the key restores the default.

| Key | Default | Read at |
| --- | --- | --- |
| `LiveMode.listenWhileAnswering` | on | each send |
| `LiveMode.turnJudge` | off | each listening |

## Seeing what happened

The trace records `liveListeningStarted`, `liveTurnEnded` (its frame count is the quiet waited, in 16 kHz frames) and `liveInterrupted`. The diagnostics journal records `conversationMicrophoneOpened`, `…Closed` and `…Failed` with their duration and devices, one `liveTurn` event for each turn that ended by itself (why, the wait, the part sent, how loud the person was and the pause the room asked for), one `liveScreen` event for each turn sent (whether a picture went along, how long the finished words waited for it, and how old it was), and one `talkOver` event for each decision: what it was (`began`, `person`, `ownVoice`, `noWords`), its level, the level needed, its length and the number of words. `listened` sums up each answer, so a voice that was missed can be explained.

## Measured, and not yet

21 December, MacBook speakers and microphone at 25–75% volume, as the level six of ten 20 ms windows hold:

- A person talking over Oko: -22 dBFS (one real sentence). Oko would have noticed it 0.12 s after its first loud sound and read it correctly 0.67 s in.
- What is left of Oko's voice: at most -47 dBFS in 28 of 29 takes, -42 in the other. After someone else had talked in the room, its next sentence came back at -31 dBFS.
- Parakeet reads a sentence in about 80 ms, and in about 280 ms after a minute of quiet before it. Its process stops 30 s after its last reading; starting it again adds about 0.4 s.

**With other voices in the room.** The founder's first real conversation, on 21 December, failed: Oko listened for up to four and a half minutes, and voices that were not talking to it cut almost every answer. Whose they were is not known; someone nearby, a TV or a video all look the same in the journal. Both failures came from macOS's automatic gain and from waiting for silence. Since then, in 52 simulated echoey rooms with family talk, a TV or one other speaker, run through the app's detector and transcriber (seconds from the last word to the send):

| Others are quieter by | quiet room | 18 dB | 12 dB | 8 dB | 4 dB |
| --- | --- | --- | --- | --- | --- |
| Sent after | 0.6–0.9 | 0.9–1.5 | 1.4–3.4 | 2.1–5.9 | mostly not by itself: press ⌘⌥ |
| They interrupt an answer | – | no | no | yes | yes |

Requests of 45 s in the same rooms, 8 to 18 dB louder than the others, were never cut short (50 of them) and were sent 0.7–8 s after the last word.

**What others say can still get into the request.** Two computer voices mixed at known levels and read by Parakeet:

- At the same moment, 4 dB or more quieter than the person: only the person's words. 6 dB louder: the other's words instead.
- In the person's pauses: the other's words as well, all of them at 18 dB quieter and 14 of 18 at 30 dB.
- 12 dB louder for 1.5 s in mid-sentence (simulated): taken for the person, so the request can be sent before they finish.

**How well the ending shows that someone will go on.** 20 half and 20 whole sentences in 4 computer voices, read by Parakeet: `RequestEnding` took all 80 whole ones as finished and gave 66 of the 80 half ones a longer wait. Apple's model judged 79 and 75 of them right, in about 0.8 s each.

In the founder's room those voices reached -48 to -61 dBFS. When nobody at the Mac spoke, Oko answered them, which is why the built-in microphone has its lower limit.

Waiting for the person instead of for silence can cut in on someone whose loudness wanders. In 10 minutes of one person talking on and on that never happened with swings of 3 dB, and 13 times with 5 dB. Someone who talks as loudly at the Mac as the person still counts as them; telling them apart needs the sound of the voice, not its loudness.

`scripts/test-integration.sh native-mic` speaks a sentence from the Mac and fails if that is heard as a person. It skips where the room is not quiet beforehand.

With Bluetooth headphones, the plain microphone opened in 70 ms, none of Oko's voice came back, and words stopped the answer 1.2 s after they began.

**With a real person at the Mac.** The founder's test on the evening of 21 December, 18 turns:

- Sent 0.60–1.24 s after the last word. The answer was heard 4.5 s after it on average, 3.2 s of that the model (13 spoken answers).
- All 8 interruptions were given way to, about 0.6 s after they began: 3 while Oko spoke, 5 before it had said a word. Oko still paused at once then, without a fade. In its 13 spoken answers Oko never stopped for itself.
- The first question measured -45 dBFS, exactly the lower limit, on the plain microphone. The later ones had a median of -33.

**How much one person's loudness varies.** 67 of the founder's turns in 7 conversations on 21 and 22 December, from the journal, without the first turn of each and one loud word: -36 dBFS in the middle, 3 dB of standard deviation, and at most 7.6 dB softer than the middle of the ten before. So 8 dB is just enough for them and still well short of the 12 dB that someone across the room is softer. What the next turn would have met, had each been preceded by one loud word at -15 dBFS (57 turns with ten before them):

| Oko goes by | the last turn | the average of 10 | the middle of 10 |
| --- | --- | --- | --- |
| Turns too soft for it | 52 | 2 | 0 |

It went by the last turn until 22 December, when after one loud word the next sentence stopped Oko's voice but was never sent. The journal holds only the turns Oko did hear, so what it missed before is not in these numbers. The first turn of a conversation, on the plain microphone, was up to 12 dB softer than the later ones.

**With music.** A song from the Mac's own speakers came back at -68 dBFS at most (volume 19%), so Oko does not hear it. From another device it counts as any other voice. In a simulated room a song 12 dB quieter than the person changed nothing; one as loud as them cut answers and was sent as a request.

**The fade**, rendered without a sound: -8 dB after 0.1 s, silent after 0.5 s, no 10 ms that take away more than a tenth of the voice, and afterwards the next sample at the old level. On the MacBook's own output, at volume 0, the same.

Not measured: other Macs, and how well a person's words are read while Oko is still fading under them.

Not built: a short spoken acknowledgement at the send, the "Hey Oko" wake word, and sending at the pause before the turn has ended.
