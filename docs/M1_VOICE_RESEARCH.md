# M1 voice research — DESIGN ONLY

> **Historical design snapshot, superseded by the user's live-transcription requirement and the implemented M1 prototype.** The recommendation below to defer live previews is no longer current. See [M1 implementation and validation](M1_IMPLEMENTATION.md). Retained to document the investigation and alternatives.

**Status:** Research snapshot, 2026-10-10. No voice code, credentials, microphone capture or billable API calls were changed/run. Supersedes the previous assumption that live speech recognition must be implemented before the first release-to-agent turn.

## Decision for the next implementation

**Do not build continuous live transcription as an initial requirement.** Keep the press-to-talk interaction: key-down → record → key-up → finalize audio → obtain text/agent response. Show recording and processing status immediately, and show a transcript below the pill only if and when a trustworthy transcription is available.

Explore the **direct local-audio → Codex agent** path first. Codex's App Server now declares `localAudio` and `audio` in `turn/start`. We independently generated the v2 JSON schema with installed `codex-cli 0.157.0` and confirmed both input variants. Codex serializes local audio to a data URL before model inference, so file access and privacy still matter. **Unverified:** whether an account-authenticated model accepts the audio input, how long it takes, whether it generates a verbatim transcript and what the user sees while it thinks.

If direct audio fails or doesn't produce a useful transcript, fall back to **Groq Whisper transcription after release → text to agent**. This offers better control over correction, history and models. The Groq API key is present in `~/.config/projects/.env` (value not read into documentation). The application must not ship this developer key.

Live preview remains a future enhancement and should not control the microphone lifecycle or agent runtime choice.

## Primary-source findings

### Codex direct audio

- Current app-server v2 `UserInput` includes `audio { url }` and `localAudio { path }`: https://github.com/openai/codex/blob/main/codex-rs/app-server-protocol/src/protocol/v2/turn.rs
- Local media conversion supports WAV, MP3, M4A, WebM and OGG, with up to 50 MiB input; it reads bytes and creates data URL: https://github.com/openai/codex/blob/main/codex-rs/protocol/src/local_media.rs
- A supported protocol value is **not** proof that an individual model accepts it. Verify with a short synthetic or intentionally supplied recording once implementation/testing is explicitly resumed.
- Direct audio can reduce explicit API hops, but may not be faster if the model must decode audio before reasoning. Real latency measurements are essential.
- Direct model audio cannot be assumed to produce a faithful transcript automatically. If explicit user-visible text, editing or auditable tool commands matter, dedicated ASR remains valuable.

### Groq transcription

- API: `POST https://api.groq.com/openai/v1/audio/transcriptions`, multipart audio file or URL, requires model ID: https://console.groq.com/docs/speech-to-text
- Models: `whisper-large-v3-turbo` (lower price and faster), `whisper-large-v3` (higher accuracy). Multilingual, but model-specific quality must be benchmarked on real accents and proper nouns.
- Groq's documented transcription API accepts completed files, **not a progressive word stream over WebSocket**. Repeated overlapping clip uploads simulate live output but create duplicates, rate pressure and ordering/overlap problems.
- Formats: FLAC, MP3, MP4, MPEG/MPGA, M4A, OGG, WAV, WebM. Use M4A or WAV initially; for shared direct-Codex/Groq trials M4A is compatible with both.
- Limits documented for transcription: 25 MB uploads on free tier, 100 MB on developer tier, with 25 MB maximum attachment size stated; minimum billed length 10 seconds. Check account's actual tier/quotas rather than relying on a headline.
- Rate limits are organization-level and independent dimensions. Groq currently documents 20 RPM/2K RPD/7.2K audio seconds per hour/28.8K seconds per day on free Whisper models. Don't poll chunks aggressively.
- `response_format=json` yields transcript, `verbose_json` yields confidence-related diagnostics and segments; word timestamps can add latency. `language` may reduce latency for known languages; don't force English when speaking Hindi/Hinglish.
- Context prompt is guidance for terms/style, not a substitute for accurate recording. Do not let hallucinated text from silence become an agent command.
- Pricing / limits: https://console.groq.com/docs/speech-to-text and https://console.groq.com/docs/rate-limits

### Apple alternative

- Apple `SpeechAnalyzer`/`SpeechTranscriber` on modern macOS supports local transcription and optionally volatile live results; downloadable language model support is required: https://developer.apple.com/videos/play/wwdc2025/277/
- The older `SFSpeechRecognizer` may require additional Speech Recognition consent and a server-based path unless configured/supported for on-device. Distinguish from separate microphone permission: https://developer.apple.com/documentation/speech/asking-permission-to-use-speech-recognition
- We are **not** implementing any Apple transcription in the next milestone unless Groq and direct Codex both fail our benchmarks.

## Proposed provider boundaries (not code)

`AudioRecorder`: begin(sessionID), audio-level/health events, stopAndFinalize() → immutable `RecordingArtifact` {localURL, type, duration, size, peak/RMS, endReason}; cancelAndDelete().

`TranscriptionProvider`: accepts `RecordingArtifact`; returns `finalTranscript(text, language?, timing?)` or typed failure. Implementations: GroqWhisper or AppleSpeech. It **does not** send agent turns.

`AgentInputPreparation`: chooses `transcribedText` or `audioArtifact` (only if target agent supports audio). `AgentClient` owns model/agent execution including direct Codex audio; no transcriber should secretly execute agent tools.

`VoiceInteractionCoordinator`: sole owner of session IDs, scene association, cancellation, last active request, UI status and retry policy. A provider never manipulates AppKit windows or keyboard focus.

`VoiceStatusPresenter`: read-only pill + bottom transcript/status region, no focus or click capture; any actionable retry/cancel is initiated through the menu or an explicitly interactive view.

Each external operation receives immutable input, a cancellation token and a timeout budget. Do not send the same audio to two services just to hedge latency without explicit authorization.

## Voice state contract

| State | Meaning and UI | Next transitions |
|---|---|---|
| Idle/hidden | No microphone access. | PTT-down → permission check |
| Permission needed | Permission not yet granted; microphone is **not** recording. Show explanatory status immediately. | granted → starting; denied → error |
| Starting microphone | Audio engine initializing; **do not show Listening** yet. | first valid input frames → listening; timeout/error → error |
| Listening | Active audio frames received; show recording dot/elapsed time, not imagined words. | PTT-up → sealing; input interruption → error |
| Sealing | Stop new frames, complete file, validate duration/non-silent sample count/size, detach tap and release mic. | valid → submitting; empty/failed → error |
| Submitting | Audio sent as Codex input or to Groq for transcription. Show “Processing audio…” immediately after release, rather than lingering on Listening. | agent/ASR result → ready; network failure → retryable error |
| Transcript ready | Show actual text beneath pill (only if provider returned it). Direct-audio agent mode may skip this state. | agent process → existing M2 UI |
| Error | Hide recording indicator; show short cause, allow menu-based retry where safe, never misrepresent as still recording. | user acknowledge/reset/new press → idle/starting |
| Cancelled/superseded | No data from older request may mutate active UI, file/recording cleanup bounded. | new press → starting |

**Key UX requirement:** recording only starts visually when microphone frames are actually arriving; if initialization takes too long, status says “Preparing microphone” instead of “Listening.” There are no fake transcript fragments. Errors surface on the first failing callback, not after a long UI timer, and remain visible long enough to understand. The pill stays fully click-through; use menu/popover for actions.

### Timing (design targets to validate, not measurements)

- Key-down-to-first-audio-frame: measure with monotonic clocks; optimize this first. Don't play a ready sound until recording is genuinely ready.
- Key-up-to-sealed-file: target near-immediate local finalization; never let upload begin while the file is still being written.
- File-upload/remote inference: report “Processing audio…” immediately; show progress/timeout rather than indefinite spinner.
- First agent token: compare direct audio vs Groq→agent on identical 2s/10s/30s utterances (cold and warm process, Wi-Fi variation).
- Retry does not start a new microphone recording unless the user explicitly asks. Record and report p50, p90, p95, failures and empty-audio incidents before optimizing.

## Failure matrix and required behavior

**Permission and startup**

1. No `NSMicrophoneUsageDescription` → build-time/static check, never launch an app that crashes on first permission request.
2. Permission never requested → show preflight explanatory state; ask only on intentional PTT.
3. Permission denied/restricted/revoked in System Settings → no engine start; visible error with settings guidance, one clean reset.
4. Hotkey-up while permission sheet still open → cancel pending start, no surprise recording after delayed permission grant.
5. Hotkey tapped for a few milliseconds → no upload of invalid tiny recording; show “Too short, try again.”
6. First audio buffer delayed → remain “Preparing…”; do not give fake waveform/listening signal.
7. Audio hardware absent, device busy, invalid format or zero channels → immediate engine failure and cleanup.
8. Device opens but output is all zeros/very low RMS → detect before sending; advise mic/source test rather than blaming model.
9. Microphone becomes unavailable mid-utterance (Bluetooth headphones removed, user changes input, OS interrupt) → stop/repair safely, do not silently stitch incompatible frames.
10. App goes to sleep, session locks/logs out, app terminates → cancel active recorder, bounded local cleanup on next launch.
11. Two UI paths issue start simultaneously → single recorder rejects or serializes; never create two input taps.
12. Engine configuration changes format/rate/channels during capture → observe `AVAudioEngineConfigurationChange`; safely rebuild or terminate, never retain stale format connections.

**Input/state concurrency**

13. Press twice without key-up → second event ignored, never double-start.
14. Release with no active press → ignored, no phantom upload.
15. Press again during sealing or upload → explicit latest-request policy, cancel old job if possible, generation IDs reject late completions.
16. Previous upload finishes after newer request starts → old result stored/abandoned by ID, never shown as latest.
17. Start and cancel arrive out of order → state machine transitions only on matching request ID.
18. Key-up is swallowed by macOS → bounded hold timeout stops mic and shows interruption, **never silently submits** truncated audio.
19. Long hold exceeds maximum duration/file size → stop and show recording limit; do not upload a partial clip without disclosure.
20. Hotkey fires from Chrome, Finder, full-screen app, multiple displays → target app retains focus, pill is mouse-transparent.
21. Audio status/word transcript grows beyond pill height → text region clamps lines with explicit expand path in menu, never shifts pointer/steals focus.

**ASR/agent routing**

22. Direct Codex audio variant rejected (unsupported model/account) → classify capability failure; only then offer configured transcription provider, never repeatedly send same audio blindly.
23. Direct audio accepted but transcript unavailable → don't fabricate a transcript. Agent might respond normally; distinguish answer from literal speech text.
24. Groq 400/422 (bad input, wrong media, bad parameters) → no automatic repeat; diagnostic category “Unsupported audio”; preserve short-lived local retry artifact if explicitly enabled.
25. Groq 401/403 (missing/invalid key/access) → immediately visible configuration error; never reveal key or raw error headers.
26. Groq 413/file cap or Codex 50 MiB cap → local preflight, no network request; show recording too large.
27. Groq 429/rate limit → read `Retry-After` if present, show retry availability, back off, no rapid blind retry loop.
28. 500/502/503, connection reset, DNS or offline → bounded backoff and timeouts; preserve a user-controlled Retry option, don't get stuck “Processing.”
29. HTTP 200 with empty/malformed/missing `text` → semantic failure, not success. If clip is silent, ask to rerecord.
30. Whisper hallucinates words over silence/background noise → signal analysis before upload, optionally check no-speech metadata; never auto-execute destructive command from suspect transcript.
31. Hinglish, proper names, numbers, technical acronyms and interruptions → quality corpus; don't force an incorrect language.
32. Provider changed during active recording → keep route pinned for that request; new choice affects only the next request.
33. Cancellation while upload in flight → network task can be cancelled; late responses ignored; stale callbacks cannot change app UI.
34. File deleted before Codex snapshots it → retain until ingestion acknowledged; delete after relevant task + TTL.
35. User chooses “retry” after recording → reuse immutable local audio file during controlled retention, no implicit recapture/re-recording.
36. Long speech contains silence, background speaker/music or abrupt stop → do not trim with aggressive VAD in first build; compare transcript against full source.

**Security/privacy/UX**

37. Provider key loaded for local development → never print into logs, source, crash reports or app bundle; Keychain/scoped configuration for distribution.
38. Raw audio sent to Groq or audio-capable agent → explicit privacy disclosure; local filepath doesn't imply local processing.
39. UI maintains mic indicator after real engine stopped → test fails; release/cleanup signal is source of truth.
40. Error displayed only briefly or hidden behind an app → record cause in menu, keep passive capsule visible briefly, allow inspection without stealing foreground focus.
41. Network request unexpectedly slow → show meaningful “Sending…” / “Processing…” statuses and a bounded timeout.
42. User wants to cancel/switch task after release → stop network/request appropriately; distinguish cancellation from speaking interruption (later M2).

## Paper dry-runs — exact event ordering and screen states

### A. Normal two-second request via Groq
`idle → PTT-down → starting (Preparing mic…) → first real audio buffer → listening (Recording…) → PTT-up → sealing → submitting (Transcribing…) → Groq response text → transcript ready → agent input`.

Expected: recording indicator goes away **on release**, not when Groq returns. The raw audio remains available only for the configured short-lived retention/retry window.

### B. Normal two-second request via direct Codex audio
`idle → starting → listening → sealing → submitting (Sending audio…) → Codex turn starts → agent messages stream`.

Expected: unless a transcript is separately produced, the pill displays **agent progress/answer**, not a fabricated recognition transcript. If user-facing verbatim transcript is required, direct-audio alone does not meet that requirement.

### C. Permissions denied
`PTT-down → microphone permission denied → error (Microphone disabled)`.

Expected: no `Listening` transition, no recorded bytes, no network request. A user-initiated next action can open the relevant System Settings page.

### D. Rapid second press while first request uploading
`R1 listening → R1 sealing/upload → R2 press → R1 superseded/cancel requested → R2 starting/listening → R1 HTTP 200 arrives late → ignored for active UI → R2 proceeds`.

Expected: no phantom R1 answer in R2 transcript. Be explicit about whether R1 is cancelled vs tracked as a separate background request; for M1 text-only, latest-wins is a reasonable default.

### E. Key-up never arrives
`starting/listening → max-hold timer → stop input → error (Recording interrupted)`.

Expected: no upload of truncated audio by default. The existing M0 hold-safety timer is a starting point, but M1 must define a separate maximum recording length rather than assume 20 seconds is universally sufficient.

### F. Hardware appears open but no samples
`starting → engine returns started → zero frames/no viable audio → starting timeout/error`; or `listening → 100% digital silence → sealing validation failure`.

Expected: no false success and no chargeable upload of silent audio. This is a **real reported macOS failure**, not theoretical.

### G. AirPods disconnected midway
`listening → AVAudioEngine configuration-change notification → mark input interrupted → stop current engine → error with recorded duration → optionally offer conscious retry`.

Expected: no stale input tap, no deadlock from tearing down engine directly in notification callback, no corrupt mixed-format WAV/M4A.

### H. Groq rejects due to quota
`submitting (Transcribing…) → HTTP 429 arrives → error (Temporarily rate limited) with suggested wait/retry`.

Expected: error is visible **as soon as received**. It cannot be shown before the server sends its response; app should show pending state immediately on upload and impose a reasonable deadline.

### I. Press/release during permission dialog
`PTT-down → pending system permission → PTT-up → cancelled-before-start → grant arrives late → idle`.

Expected: no surprise recording after the permission sheet closes. The next deliberate press may start normally.

### J. Provider returns invented command from silence
`sealing sees silence/high-noise → reject or ask user to rerecord`. If plausible-looking text comes from suspicious audio, it is not automatically sent to an action-capable agent.

Expected: never promote guessed transcriptions into irreversible actions without confirmation. Future agent permissions are separate from the voice pipeline.

## Test architecture for implementation day (no tests added today)

**Pure reducer:** table-driven events over `idle, requestingPermission, starting, listening, sealing, submitting, ready, failed, cancelled`. Assert exactly one active capture; every failure leads to a recoverable state; no late ID changes another request; max-hold interrupt never silently submits.

**Mock recorder:** produce first frame late, no frame, all zeros, changing sample rate, wrong channel count, input unplug, permission flip, engine start throw, stop throw, disk write error and long duration.

**Mock transcript provider / agent adapter:** script 200 text/empty, 400/401/403/413/422/429/500/502/503, timeout, malformed JSON, dropped connection, double-completion, result-after-cancel, model unsupported and retry-after. Assert status and file retention/cleanup.

**Real device suite:** 30 consecutive PTT requests; 20 rapid press/release cycles; 10 press-during-upload; built-in microphone and Bluetooth input; power sleep/wake; app/tab change; no-network; mic permission denial/regrant; multiple displays and fullscreen; voice across English/Hindi/Hinglish and project-specific names.

**Audio quality regression corpus:** short commands, long pauses, whispers, loud speech, clipping, silence, background music, overlapping speakers, first-word-on-hotkey, numbers, acronyms and accented/mixed-language speech. Inspect actual output text and word error issues, not just HTTP 200.

**Performance measurements:** instrument key-down→engine-start, engine-start→first valid sample, key-up→sealed file, upload start→ASR text, direct-audio send→first agent text, and end-to-end first useful response. Measure cold/warm and alternate network conditions; design targets are not performance claims.

**Security tests:** denied permission must produce zero data and zero requests; no API keys or raw audio appear in logs; deleted artifacts cannot be retried; neither Groq nor Codex receives audio before user releases PTT.

## Concrete external bug reports relevant to these tests

- VoiceInk issue #572: ~1-second delayed microphone readiness caused **loss of first words**. https://github.com/Beingpax/VoiceInk/issues/572
- VoiceInk issue #892: UI appeared recording but audio buffer was missing; transcription complained about insufficient audio. https://github.com/Beingpax/VoiceInk/issues/892
- VoiceInk issue #916: verified **all-zero audio files** on real macOS 26/27 setups despite nominal device initialization. https://github.com/Beingpax/VoiceInk/issues/916
- VoiceInk issue #853: aggressive voice-activity detection silently lost much of a long dictated request. https://github.com/Beingpax/VoiceInk/issues/853
- OpenClicky review: event tap stuck-pressed, voice state races, and no engine configuration change handling in earlier builds. https://github.com/jasonkneen/openclicky/blob/main/docs/FULL_SYSTEM_CODE_REVIEW_2026-06.md
- Apple AVAudioEngine: configuration changes **stop and uninitialize** engine; do not deallocate engine synchronously inside internal notification callback. https://developer.apple.com/documentation/avfaudio/avaudioengineconfigurationchangenotification
- Apple: missing `NSMicrophoneUsageDescription` can terminate the app upon microphone capture authorization/use. https://developer.apple.com/documentation/bundleresources/requesting-authorization-for-media-capture-on-macos
- Groq failure taxonomy: 400/401/403/413/422/429/500/502/503, with different retry and user-action policies. https://console.groq.com/docs/errors

## What remains unverified until we explicitly resume experiments

1. Direct `localAudio` round-trip with **the particular supported Codex model/account**, including transcript availability and tool action safety.
2. Groq key success and actual network latency on this Mac (we have not sent any request or read its secret into the transcript).
3. macOS microphone permission/first-buffer stability with the signed app; device configuration is not changed.
4. Chosen audio container and conversion overhead with real short recordings.
5. Actual UI readability in fullscreen/multidisplay and whether transcript below pill is worth its footprint for this user.

**Decision gate:** run one permission-aware, deliberately non-sensitive audio clip against both approved routes; compare first useful text, correctness, stability, quota and errors; then select the V1 input path. Do not prematurely build a live preview pipeline simply for an unmeasured latency concern.
