# Live progress narration

Voice submissions automatically narrate user-facing assistant commentary and final answers
in item order. Composer submissions remain silent. The Speak button on a completed final
answer replays that answer only. Reasoning summaries, plans, tool output and activity labels
never enter narration, even though the panel groups them with commentary under Working.

## Ownership and ordering

`CodexNarrationAccumulator` in the agent coordinator projects existing structured item events
into message-aware narration. It identifies `agentMessage` metadata before releasing buffered
deltas, preserves turn/item identity, reconciles authoritative completed-only messages and
missing suffixes, and closes each item once. Text already delivered to synthesis cannot be
retracted or repeated when an authoritative final rewrites it. Later items wait for earlier
items to complete. Turn end flushes classified tails and discards unclassified items.

Ordinary and steered turns use this same accumulator. An exact steering input echo excludes
all prior items; a steering RPC acknowledgement alone does not enable narration. Existing
generation and submission guards reject stale callbacks. Final-answer aggregation, history,
compact answer text and first-answer latency milestones retain their final-only semantics.
Raw text/completed-result runners remain compatible without duplicating structured output.

`SpeechCoordinator` uses a fresh formatter/segmenter per message and one serialized provider
session per agent turn. Completion of a message flushes its short tail and provider buffering
without ending the session. The 6,000-character source budget is shared across all messages.
Provider-specific sentence rules, voice/model settings, cancellation and failure handling
remain intact. The ElevenLabs adapter uses a whitespace `flush: true` frame at a message
boundary; local sessions already finish each serialized inference request independently.
No empty end-of-stream frame is sent until turn completion.

Playback schedules complete PCM16 samples even for audio tails shorter than 100 ms. A single
incomplete byte may wait for the next packet. When queued playback drains between messages,
the player publishes inactive and releases ducking without retiring the narration session.
Subsequent audio reacquires playback/ducking; terminal completion retains normal cleanup.
Loading, text buffering and tool-work gaps alone do not keep music attenuated.

## Verification and limits

Deterministic fixtures cover commentary/tool/final ordering, late metadata, completed-only
items, missing suffixes, duplicate completions, rewrites, pre-acknowledgement item delivery,
steering exclusions, voice/composer routing, manual final-only input, message-local formatting,
shared speech budget and simulated playback gaps. Existing cancellation/provider/client
regressions run alongside them. Test players do not prove hardware buffer drain timing.

The screenshot's exact event payload was unavailable. The original source-level cause was
explicit filtering of `phase: commentary` from raw answer text, coupled with assistant-only
steering narration. This change leaves that final-answer text filter intact and gives speech
its own item-aware path rather than mixing progress into stored answers.

Signed acceptance: make a voice request that performs tools and reports progress, hear each
update and then the final answer, replay only the final answer with Speak, verify typed input
stays silent, interrupt with a new recording, and check music restoration during tool gaps.
Live provider behavior, actual sound and screenshot reproduction require listening evidence.

## Validation recorded 28 October 2026

- Automated integration: 563 Swift tests and 14 worker/setup Python tests passed.
- After adding the final pre-acknowledgement and app voice/composer scenarios, the complete
  client/speech suites passed 114 tests. The last steering-compatibility guard was then
  covered by 60 passing accumulator/steering/speech tests. These counts overlap.
- Signed build and installed signature verified with the existing development team; the
  built app contains the system-audio usage description. The idle app was backed up to
  `/private/tmp/Companion-before-live-narration-20261028-212248.app` and relaunched at its
  existing path. No provider selection, model, credentials or TCC settings changed.
- After relaunch, the user reported that the change works. This confirms their tested live
  narration behavior; they did not separately report each acceptance scenario or provider.
  No billed ElevenLabs call was run by the agent. Its whitespace flush behavior follows the
  provider documentation; provider idle-gap behavior and the remaining targeted scenarios
  still need verification. Simulated drain/resume tests do not prove native hardware timing.

Reference: [ElevenLabs flushing and stream lifetime](https://elevenlabs.io/docs/developers/websockets).
