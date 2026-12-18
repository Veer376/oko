# Live mode: a hands-free conversation

**Double-tap ⌘⌥** and talk. You can release the keys and pause mid-sentence; Oko sends when you have finished, answers, and then listens again, so the conversation goes on without the keys. The microphone stays on while Oko answers: start talking and Oko goes quiet and listens. A tap or hold of ⌘⌥ while it listens sends at once. Holding ⌘⌥ still works as push-to-talk, and a single tap still stops a running answer.

The conversation ends when you say nothing for 8 s after Oko starts listening again, when two turns in a row hold no words, when you tap ⌘⌥ while Oko is answering (Stop) or press Esc, when an answer fails, or when you start an ordinary recording.

Hands-free turns send no screenshot: its upload was the largest wait between the end of speech and the answer (about 0.6 s of it with Claude, measured 18 December). Ask with a hold of ⌘⌥ when the screen matters.

Deciding when you have finished runs on the Mac: Oko's own microphone audio, Parakeet Ultra for the words, and Apple's on-device model to judge whether the request is finished.

## The conversation

```text
double tap ─► listening ─► turn ends (judged or silence) ─► answering
                  ▲                                             │ the answer and its speech finish,
                  │                                             │ or the person talks over them
                  └─────────────────── listening again ◄────────┘
listening: nothing said for 8 s ─► over        answering: Stop, Esc or a failed answer ─► over
```

`AppCoordinator.liveConversation` holds the state (`listening`, `answering`). `scheduleLiveContinuation()` starts the next listening on the main actor after the callback that finished the answer, once the agent is idle, speech is done and no recording or submission is pending; it plays the press sound. Drawing that stays on screen does not hold the conversation.

## Talking over Oko

```text
turn sent ─► echo-cancelled microphone opens (standby) ─► Oko thinks, then speaks
                 │ 20 ms loudness windows of what is left after Oko's own voice is removed
                 │ talking: 0.16 s within 0.3 s at -45 dBFS or more
                 ▼
             Parakeet: the talking so far, from 0.6 s before it was confirmed (latest 4 s)
                 │ fewer than two words ─────────────► wait for the next 0.2 s
                 │ a stretch of what Oko is saying ──► ignored (liveOwnVoiceIgnored)
                 ▼ other words
             Oko's speech stops ─► the same microphone becomes the next recording,
                                   starting 0.6 s before the talking was confirmed
```

From a hands-free turn's send until the conversation ends, one microphone stays open ([ConversationMicrophone](../../Sources/Voice/Capture/ConversationMicrophone.swift)). It is Apple's voice-processing unit, which removes from the microphone what the Mac is playing. While Oko answers it stands by and watches for a person's voice ([SpeechOnset](../../Sources/Voice/LiveTurn/SpeechOnset.swift)). The next recording, whether the person cut in or the answer simply finished, continues from that open microphone: closing one and opening another takes 0.1–0.3 s, which is a person's first word. When nobody cut in, the recording begins with the last 0.3 s heard.

Echo cancellation does not remove all of Oko's voice. In the first real conversation on MacBook speakers (18 December), Oko cut itself off twice, each time about 0.6 s into a sentence, and sent its own words back as the person's: "Hey then" for its "Hey there!", and "I can explain" from its answer. So talking over the answer counts only once its words are known ([OwnVoice](../../Sources/Voice/LiveTurn/OwnVoice.swift)). Every pair of neighbouring words heard must appear in what Oko has handed its voice this turn, with at most a third of the letters different, for the talking to be Oko's own. One word alone is too little to tell a misheard echo from a person, so a lone "stop" waits for the next word; tap ⌘⌥ to stop at once. The check adds about 0.1 s for Parakeet, and more while the first words are still under two. Parakeet serves one session at a time, so a check waits for the last turn's final transcript, and the next recording waits for a running check.

While that microphone is open, Oko does not lower other apps' audio itself: Apple's voice processing does, and Oko's own lowering failed within about a second beside it, at every send and every spoken answer.

Cutting in stops Oko's speech at once and does not stop the answer itself. The new words reach the turn in progress, exactly as when ⌘⌥ is held during an answer. No sound plays, because the person is talking. Talking while the previous turn's words are still being transcribed or sent starts nothing; the microphone keeps reporting for as long as the person talks, so the interruption takes effect as soon as the answer is under way.

A conversation's first turn and every push-to-talk recording still use the plain microphone. The two never run together: while the voice-processing unit is open, macOS gives every other client of the microphone a much quieter signal.

To compare a conversation without it, `defaults write dev.macvoicecompanion.prototype LiveMode.listenWhileAnswering -bool NO` keeps the microphone closed while Oko answers, from the next send; deleting the key turns it back on.

Measured on 18 December (MacBook speakers at 25% volume, nobody talking, a 7 s spoken sentence): the plain microphone heard the sentence at a median of -37 dBFS, and the turn detector counted 6.2 s of it as speech. Echo-cancelled, the level stayed at the room's own, with blips of at most -39 dBFS that reached -45 dBFS in 2 of 350 windows. `scripts/test-integration.sh native-mic` repeats this in the app's own microphone path: it speaks a sentence from the Mac and fails if that is heard as a person.

Not measured: louder speaker volumes, other rooms and microphones, and whether macOS lowers Oko's speech while that microphone is open (it is asked to lower other audio as little as it can). Echo that Parakeet mishears badly, or a number Oko writes as digits and says as words, can still pass for a person.

## How a turn ends

```text
double tap ─► recording (as for a hold) ─► keys up, still recording
   frames every 200 ms ─► SpeechActivity (20 ms loudness windows)
   pause ≥ 0.3 s after speech ─► Parakeet: all audio so far ─► Apple judge
        SEND, no speech since ─────────────────────────────► send (judged)
        WAIT, or no verdict ───────────────────────────────► keep listening
   silence ≥ 2 s after speech ─────────────────────────────► send (silence)
   no Apple model on this Mac: silence ≥ 1.2 s ────────────► send (silence)
   8 s heard, under 0.25 s of it speech ───────────────────► stop quietly (nothing said)
```

To compare without the Apple judge, `defaults write dev.macvoicecompanion.prototype LiveMode.turnJudge -bool NO` ends every turn on 1.2 s of silence, from the next listening; deleting the key turns it back on.

Sending is the same path as releasing the keys (`keyUp()`): the recording stops, Parakeet transcribes the whole clip once more (or reuses the pause's text when no audio came after it), and the request goes to the model without a screenshot.

| Piece | Owner | What it does |
| --- | --- | --- |
| [SpeechActivity](../../Sources/Voice/LiveTurn/SpeechActivity.swift) | speech or silence | Loudness per 20 ms against a learned noise floor: speech is 10 dB above it and above -55 dBFS, for two windows in a row. The floor starts no higher than -50 dBFS, falls at once to quieter windows and rises about 1 dB a second. Times are counted in samples (audio time). |
| [TurnJudge](../../Sources/Voice/LiveTurn/TurnJudge.swift) | finished or not | Apple's on-device model with one-word answers (SEND or WAIT), greedy sampling, a fresh session per verdict that is warmed ahead of time. It sees bare lowercase words: punctuation made "Set a timer for 10." look finished. |
| [LiveTurnDetector](../../Sources/Voice/LiveTurn/LiveTurnDetector.swift) | when to send | Joins the two. A verdict that returns after the person spoke again is ignored; the next pause asks again. |
| `StreamingVoiceController.listenHandsFree` | the recording | Feeds the detector the same PCM it sends to Parakeet and asks the channel for the text so far, after the queued audio has reached it. |
| `AppCoordinator.shortcutPressed(doubleTap:)` | the keys | Turns a double tap's recording into a hands-free one (`RecordingGesture.live`) and ends it on the detector's decision or the next press. |
| `AppCoordinator.scheduleLiveContinuation()` | the conversation | Starts the next hands-free recording once the answer and its speech have finished. |
| [ConversationMicrophone](../../Sources/Voice/Capture/ConversationMicrophone.swift) | the open microphone | Stands by, echo-cancelled, while Oko answers; becomes the next recording with the audio it already heard. |
| [SpeechOnset](../../Sources/Voice/LiveTurn/SpeechOnset.swift) | a person over Oko's voice | 8 of the last 15 windows at -45 dBFS or more. |
| [OwnVoice](../../Sources/Voice/LiveTurn/OwnVoice.swift) | a person, not Oko's echo | Every pair of heard words must run along what Oko is saying for the talking to be Oko's own. |
| `StreamingVoiceController.standBy(saying:onHeard:)` | the check | Transcribes the talking over the answer in a Parakeet session between recordings and reports a person once. |
| `AppCoordinator.interruptedBySpeech()` | cutting in | Stops the speech and starts the next hands-free recording. |

## Measured, and what is not yet

From the 18 December measurements ([live-mode evaluation](../../evaluations/live-mode-2026-12-18/README.md), synthetic voices):

- Parakeet Ultra on all audio so far: 0.7% word errors, 65 ms median a pass.
- Apple judge: 0.3–0.5 s a verdict; on Parakeet's text without punctuation it cut nobody off and made 6 of 30 people wait for the fallback.
- Expected stop → send: about 0.3 s pause + up to 0.2 s for the next audio batch + 0.07 s Parakeet + 0.3–0.5 s judge ≈ 0.7–1.1 s. A WAIT costs up to 2 s.

First in-app turns, 18 December (one real voice, Claude Haiku 5.5 at low effort, with a screenshot): the detector decided 0.70–0.96 s after the last speech; the answer's first word came about 3.8 s after the person stopped. Of that, sending the request took 1.55 s (a new connection to the Claude API plus the 238 KB screenshot), the model 1.19 s. Since then the screenshot is left out of hands-free turns and the connection opens as the recording starts ([Claude provider](../agent/CLAUDE_PROVIDER.md)); the new total is not yet measured.

The trace records `liveListeningStarted` and `liveTurnEnded`; the latter's frame count is the silence waited after the last speech, in 16 kHz frames. A turn that began with the person cutting in also records `liveInterrupted`; one that then ends in `transcriptionNoSpeech` was a false alarm.

Not built yet: a short spoken acknowledgement at the send, the "Hey Oko" wake word, and sending speculatively at the pause.
