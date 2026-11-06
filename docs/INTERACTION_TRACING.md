# Per-interaction lifecycle tracing

This documents the original schema v1 implementation. The running app now persists schema v2 segments through the shared [diagnostic store](DIAGNOSTICS.md), with different retention and explicit opt-in content capture. Historical v1 files remain readable; the in-memory trace/copy interface still works.

This is a follow-up to the shortcut reliability fix `0a1443a`, which itself
references the original Command+Option shortcut commit `b574b4a`.

## Why it exists

The shortcut's polling counters and optional Codex stage logging previously
had no shared correlation ID. When the pill displayed *Preparing mic*, there
was no single timeline that identified whether the shortcut was recognized,
microphone permission returned, CoreAudio started, real samples arrived, Gemini
connected, transcription finished, or Codex began responding.

Each user request now receives an opaque **interaction ID**. Consecutive turns
share a **conversation ID** until **New conversation** is pressed. Events
contain wall-clock timestamps, elapsed monotonic milliseconds, sequence
numbers, an allowlisted event name, and optional typed error category.

An illustrative timeline (not a captured recording):

```text
+000000ms · interactionStarted
+000001ms · shortcutPressed
+000002ms · voicePreparing
+000003ms · transcriptionConnecting
+000004ms · microphonePermissionChecking
+000005ms · microphonePermissionGranted
+000007ms · microphoneEngineStarting
+000102ms · microphoneEngineStarted
+000297ms · microphoneFirstFrames
+000320ms · microphoneFirstSignal
+000700ms · transcriptionConnected
+001050ms · transcriptionFirstInterim
+003650ms · shortcutReleased
+003650ms · transcriptionFinalizing
+003651ms · microphoneEngineStopped
+004100ms · transcriptionCompleted
+004101ms · codexSubmitted
+004200ms · codexWorking
+005000ms · codexFirstToken
+006100ms · codexCompleted
+006101ms · interactionCompleted
```

Actual event ordering and duration depend on network, hardware and permissions.
Events are recorded by the main-actor state owner, not the real-time audio tap.

## Reading the logs

In the Companion menu, select **Copy latest interaction trace** to copy the
latest request's timeline, or **Reveal diagnostic logs** to open the directory.

The persistent structured JSONL files are:

`~/Library/Application Support/MacVoiceCompanion/Diagnostics/interactions.jsonl`

`~/Library/Application Support/MacVoiceCompanion/Diagnostics/interactions.previous.jsonl`

The writer rotates at approximately 512 KiB per file, retaining about 1 MiB
total. Directory permissions are `0700`, file permissions `0600`.
The in-memory buffer retains the latest 500 records. Delete the two files to
clear persisted diagnostics; new events will create a fresh file.

There is also a startup **shortcutPollingStarted** marker. If no chord ever
fires, inspect the menu's live modifier status, polling sample counter and
recognized chord counter. The 25-ms polls are intentionally **not** written
to disk: high-frequency logging would add noise and unnecessary I/O.

## Privacy and reliability

The logger **never records** audio, typed or spoken text, transcripts, prompts,
Codex responses, credentials, file paths, URLs or arbitrary server errors.
Its data model only accepts enumerated lifecycle events and safe failure codes.
Nothing is uploaded. Disk operations run on a dedicated serial background
queue; the CoreAudio real-time callback is never burdened with logging.

Automated tests cover per-session ordering, per-conversation correlation,
monotonic timing, log rotation, file permissions, privacy guardrails and event
emission by fake Gemini, Groq and Codex sessions. Real physical keyboard and
microphone testing is still separate.
