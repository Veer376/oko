# Speech scenarios

The table separates current behavior from proposed voice cues. The cues are design notes, not implemented behavior.

| Scenario | Today | Proposed speech |
| --- | --- | --- |
| Agent asks a blocking question | The request card shows questions and choices; the tool waits for the UI reply. | “I need your input to continue.” For one short question, read it aloud; leave choices and longer forms in the card. Announce once per request. |
| Agent requests permission | The approval card shows the requested access and collects a decision. | “I need your permission to continue.” Name the access type or a safe display label when useful; keep commands, paths, and approval controls in the card. Never grant access from the cue. |
| Permission denied or request dismissed | The runtime handles the outcome; the request itself has no spoken cue. | Give a short consequence only if it matters: “I can’t open that folder without access.” Don’t repeatedly ask for the same permission. |
| Agent or tool error | A terminal agent failure stops narration and shows a notice. An assistant’s own explanation can be spoken normally. | For a terminal failure, say what couldn’t finish in plain language if speech is available. Keep raw errors in the panel; let recoverable tool failures pass unless they affect the result. |
| TTS fails, times out, or audio output breaks | Playback stops, queued speech is discarded, and the panel shows a warning. | Keep the warning in the UI. Don’t send an error announcement through the failed speech path. |
| Unsupported or mixed language | There is no language gate; the English Phonon pack gets the formatted text. A rejection can appear as a generic synthesis failure. | When support is known to be missing, show a language-specific notice and preserve the original text. Don’t infer a language problem from a generic failure or silently switch providers. |
| Synthesis or playback falls behind | Text queues in order; the audio queue is bounded separately. Neither checks how current the content is. | Drop superseded progress narration, especially when the result is ready. Keep substantive answer text in order. |
| User interrupts, steers, or changes conversation | Push-to-talk and accepted steering stop old speech. Updated voice narration waits for Codex’s matching input echo. | Clear superseded text and audio; reject late output from the old session. |
| Table, incomplete markup, or length limit | Formatting can hold text, replace large tables with a cue, or stop a message when previously emitted text would change. The turn has a 6,000-character speech budget. | For live tables, say “The table is in the conversation” once recognized, then resume after the table. Keep long or omitted content available in the panel. |
| Empty or non-speakable reply | Nothing plays. | Stay silent unless the user needs to act. |

Question and permission cues should take priority over queued progress when the user needs to act, and expire if the request is resolved, cancelled, or belongs to a previous turn. The card remains the source of truth for the question, scope, and decision.

See [spoken response formatting](docs/voice/SPEECH_TEXT_FORMATTING.md) for formatter behavior and regression tests.
