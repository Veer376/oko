# Live mode: a hands-free conversation

**Double-tap ⌘⌥** and talk. You can release the keys and pause mid-sentence; Oko sends when you have finished, answers, and then listens again, so the conversation goes on without the keys. A tap or hold of ⌘⌥ while it listens sends at once. Holding ⌘⌥ still works as push-to-talk, and a single tap still stops a running answer.

The conversation ends when you say nothing for 8 s after Oko starts listening again, when you tap ⌘⌥ while Oko is answering (Stop) or press Esc, when an answer fails, or when you start an ordinary recording.

Hands-free turns send no screenshot: its upload was the largest wait between the end of speech and the answer (about 0.6 s of it with Claude, measured 18 December). Ask with a hold of ⌘⌥ when the screen matters.

Deciding when you have finished runs on the Mac: Oko's own microphone audio, Parakeet Ultra for the words, and Apple's on-device model to judge whether the request is finished.

## The conversation

```text
double tap ─► listening ─► turn ends (judged or silence) ─► answering
                  ▲                                             │ the answer and its speech finish
                  └─────────── listening again, with a press sound ◄┘
listening: nothing said for 8 s ─► over        answering: Stop, Esc or a failed answer ─► over
```

The microphone stays closed while Oko speaks, so it never hears its own answer; talking over Oko is not supported yet. `AppCoordinator.liveConversation` holds the state (`listening`, `answering`); `scheduleLiveContinuation()` reopens the microphone on the main actor after the callback that finished the answer, once the agent is idle, speech is done and no recording or submission is pending. Drawing that stays on screen does not hold the conversation.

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

Sending is the same path as releasing the keys (`keyUp()`): the recording stops, Parakeet transcribes the whole clip once more (or reuses the pause's text when no audio came after it), and the request goes to the model without a screenshot.

| Piece | Owner | What it does |
| --- | --- | --- |
| [SpeechActivity](../../Sources/Voice/LiveTurn/SpeechActivity.swift) | speech or silence | Loudness per 20 ms against a learned noise floor: speech is 10 dB above it and above -55 dBFS, for two windows in a row. The floor starts no higher than -50 dBFS, falls at once to quieter windows and rises about 1 dB a second. Times are counted in samples (audio time). |
| [TurnJudge](../../Sources/Voice/LiveTurn/TurnJudge.swift) | finished or not | Apple's on-device model with one-word answers (SEND or WAIT), greedy sampling, a fresh session per verdict that is warmed ahead of time. It sees bare lowercase words: punctuation made "Set a timer for 10." look finished. |
| [LiveTurnDetector](../../Sources/Voice/LiveTurn/LiveTurnDetector.swift) | when to send | Joins the two. A verdict that returns after the person spoke again is ignored; the next pause asks again. |
| `StreamingVoiceController.listenHandsFree` | the recording | Feeds the detector the same PCM it sends to Parakeet and asks the channel for the text so far, after the queued audio has reached it. |
| `AppCoordinator.shortcutPressed(doubleTap:)` | the keys | Turns a double tap's recording into a hands-free one (`RecordingGesture.live`) and ends it on the detector's decision or the next press. |
| `AppCoordinator.scheduleLiveContinuation()` | the conversation | Starts the next hands-free recording once the answer and its speech have finished. |

## Measured, and what is not yet

From the 18 December measurements ([live-mode evaluation](../../evaluations/live-mode-2026-12-18/README.md), synthetic voices):

- Parakeet Ultra on all audio so far: 0.7% word errors, 65 ms median a pass.
- Apple judge: 0.3–0.5 s a verdict; on Parakeet's text without punctuation it cut nobody off and made 6 of 30 people wait for the fallback.
- Expected stop → send: about 0.3 s pause + up to 0.2 s for the next audio batch + 0.07 s Parakeet + 0.3–0.5 s judge ≈ 0.7–1.1 s. A WAIT costs up to 2 s.

First in-app turns, 18 December (one real voice, Claude Haiku 5.5 at low effort, with a screenshot): the detector decided 0.70–0.96 s after the last speech; the answer's first word came about 3.8 s after the person stopped. Of that, sending the request took 1.55 s (a new connection to the Claude API plus the 238 KB screenshot), the model 1.19 s. Since then the screenshot is left out of hands-free turns and the connection opens as the recording starts ([Claude provider](../agent/CLAUDE_PROVIDER.md)); the new total is not yet measured.

The trace records `liveListeningStarted` and `liveTurnEnded`; the latter's frame count is the silence waited after the last speech, in 16 kHz frames.

Not built yet: talking over Oko while it speaks (needs echo handling), the "Hey Oko" wake word, and sending speculatively at the pause.
