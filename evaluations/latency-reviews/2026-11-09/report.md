# Retained interaction latency — 9 November 2026

Follow-up correction: capturedFrames is a periodically published controller counter. Zero means no audio chunk was published, not proven zero raw samples. See startup-report.md for the corrected short-press interpretation and listening metrics.

All displayed calendar times are IST (UTC+05:30). Analysis is offline and metadata-only; no app actions, hardware tests, network calls, private chat bodies, screenshots or audio were read/replayed.

## Coverage and retention

- Frozen snapshot: 9 November 2026, 23:32:53 IST. Surviving events span 8 November 21:12:51 through 9 November 23:31:04 IST.
- 26,981 events, 131 distinct interaction IDs: 35 microphone-backed shortcut invocations; 82 fixture-like interactions from two repeated test signatures; 11 other started/submitted interactions; two shortcut-monitor records; one left-truncated interaction.
- The two 41-interaction test signatures each have 37 shortcut events, no microphone lifecycle, and millisecond mock completions. Tests/Voice/Speech/SpeechCoordinatorTests.swift and Tests/CompanionInstructionTests.swift exercise this path through the shared trace store. Attribution is strongly source-supported; diagnostics have no explicit test/live marker. Excluded from user latency and failure rates.
- Therefore 109 raw shortcut starts are NOT 109 real user invocations. Real speech coverage is 26/35 (74.3%). Six failed, one was cancelled during agent work, one had speech cancelled before audio, and one was accepted without its own run (steering/handoff context). No speech does not establish task failure.
- YES, historical evidence is automatically deleted. Current DiagnosticLimits: metadata age 7 days, total cap 16 MiB, 1 MiB segments; pruning reserves one segment, targeting 15 MiB of older segments. The byte cap may remove data much sooner than seven days. Snapshot source metadata totaled 14,958,476 bytes. The earliest surviving long-running launch begins at segment 00003 and its first interaction has no start: prior evidence is already absent.
- Current continuous content capture rolls over after one hour or 64 MiB. Closed/incomplete content sessions are pruned after 24 hours or when the 256 MiB pool needs space (reserving a 64 MiB session); active capture is protected. Content includes allowlisted captured text, separate from lifecycle metadata. Current continuous capture explicitly disables raw microphone audio (recordsRawAudio=false); explicit non-continuous diagnostic captures can include converted audio. There is also an explicit delete-content action. None was triggered for this review.
- Conversation transcripts are a separate Codex-owned history. Their presence cannot reconstruct shortcut timing or hardware latency. Sources/Agent/CodexConversationIndex.swift explicitly distinguishes that ownership.
- Native CUA journal: up to two 256 KiB files per runtime, normally four closed runtime directories retained; live/unknown owners may remain longer. Native evidence already has rotation gaps. Six installed-native runtime directories survive, three marked incomplete; the separate default diagnostic directory contains fixture-like runs and was not used for real failure totals.
- Metadata export manifest complete=true, no reader warnings; current launch collection counters are zero. This means the exported surviving prefix was read successfully, NOT that historical retention or every earlier launch was complete. No classified app crash reports were present.

## Measurement definitions

- Start = first recorded shortcutPressed. End = first playbackStarted, meaning the app called player.play() after scheduling audio. This is the closest retained proxy for first speech, not a measurement of audible output at the speaker. speechFirstAudio is the earlier PCM arrival marker.
- Physical key press is not timestamped. Current polling interval is 25 ms and synchronous AppCoordinator work precedes trace creation. Its scheduling delay is unmeasured; do not add a fixed hold threshold. Current code begins provisional recording on press; the 250 ms threshold decides hold versus tap. Older deployed build identity is unavailable.
- Hold here means recording interval from the recorded start to shortcutReleased. In toggle mode this may include latched recording, not continuous physical key depression; the diagnostic event does not distinguish those gestures.
- All intervals use same-launch monotonic elapsedMilliseconds differences, not rounded wall-clock timestamps or absolute observedElapsedMS. First occurrences only: playback may resume multiple times. Late UI/reset events can remain associated for hours and are NOT task duration.
- First speech may be commentary. codexFirstToken/firstAnswerReceived can describe a later final answer and in some traces follow already-started speech; they are not valid universal first-speech endpoints.
- Averages exclude failed/cancelled invocations only where the requested endpoint does not exist; those invocations are retained and reported separately. Percentiles use linear interpolation. These observational cohorts mix tasks and settings and do not establish model or effort causality.

## Time to first playback (26 observed invocations)

| Measure | Mean s | Median s | P90 s | P95 s | Range s |
| --- | ---: | ---: | ---: | ---: | --- |
| Press → playback, including recording | 38.737 | 22.966 | 64.050 | 91.927 | 6.917–271.780 |
| Release → playback | 22.607 | 7.673 | 41.913 | 49.859 | 2.089–268.327 |
| Press → first PCM packet | 38.611 | 22.826 | 63.948 | 91.850 | 6.747–271.472 |

Without only the 271.780 s outlier (25 invocations), press→playback averages 29.415 s (median 20.959 s); release→playback averages 12.778 s (median 6.649 s). This sensitivity view is not the primary result.

## Additive average pipeline (25 fully joined invocations)

One successful steering interaction (0102C4AC) lacks its own codexSubmitted/inputDispatched markers. It remains in the overall 26-invocation speech result but is excluded from this additive decomposition. These phases sum to 39.636 s, a DIFFERENT cohort from the headline mean.

| Sequential phase | Mean s |
| --- | ---: |
| Recording interval, including startup | 16.473 |
| Release → final transcript | 0.184 |
| Transcript → agent submission | 0.014 |
| Submission → input dispatched (remaining worker/context setup) | 0.028 |
| Input dispatched → first speakable phrase (agent/service/tools + phrase policy) | 22.727 |
| First phrase → first PCM packet | 0.085 |
| First PCM packet → playback start | 0.125 |

The dispatch-to-phrase interval is 57.3% of this mean pipeline and approximately 98% of its post-recording time. It cannot be decomposed into pure inference, network, service queue, reasoning, tools and phrase buffering from retained telemetry.

Overlapping work (do NOT add again): microphone first frames average 0.649 s (median 0.568 s) on the 26 spoken traces; transcription connection averages 0.412 s; TTS preparation after connection averages 0.126 s. Cold Codex process-launch→first successful preparation averages 2.293 s across 14 complete connection startups (median 1.933 s, range 0.643–5.740 s), including preparation retries. These are connection-level starts, not 14 extra per-turn delays. Most happen before/during recording. Source starts agent.prepare() before creating the interaction trace, so prewarm events often have a conversation/connection ID and no interaction ID. The measured remaining setup after submission is 0.028 s across 25 spoken turns. Local ASR worker spawning/loading has no separate retained timing span; provider-connect time is the observable combined boundary.

## Daily results

| IST date | Voice attempts | Playback started | Explicit failures | Press→play mean/median s | Release→play mean/median s |
| --- | ---: | ---: | ---: | --- | --- |
| 08 Nov | 12 | 12 | 0 | 41.243 / 14.358 | 29.042 / 5.853 |
| 09 Nov | 23 | 14 | 6 | 36.588 / 34.606 | 17.091 / 11.530 |

Daily differences mix hold duration, tasks, reasoning effort, hardware, and a major outlier; they are not a controlled performance trend.

## Failures, cancellations and outliers

1. **Five zero-frame short recordings, all labelled localInference.** 6064E49D (9 Nov 14:02:45), A3E017C9 (17:45:24), 8117873C (17:45:27), CA0B68E7 (17:49:45), 1A9A7871 (18:24:31). Holds: 0.312, 0.547, 0.266, 0.259, 0.243 s. Failures at +0.354, +0.946, +0.400, +0.516, +0.551 s. Engine stops record capturedFrames=0; no first-frame event. Release occurs before first audio arrives, sometimes almost simultaneously with engine start. That establishes no controller-published audio chunk and misleadingly broad failure classification; it does NOT prove a broken local model or denied permission. Permission is granted. Current source has an empty-capture guard that conflicts with this historical failure path; no per-launch commit provenance establishes the deployed version. No fix was tested.

2. **120-second recording limit:** CAA6DFBF (9 Nov 14:08:52) fails at +120.246 s as recordingLimit without release/submission. Source commit 12b9d68 removes duration limits, but this review does not establish that the running signed app contains that commit or that hardware behavior is fixed.

3. **271.780-second first speech:** D8F0885F (8 Nov 23:25:43). Hold 3.453 s; transcript ready 3.548 s; dispatch 3.593 s; first answer marker 271.273 s; phrase 271.347 s; first audio 271.472 s; playback 271.780 s. The dispatch→phrase interval is 267.754 s. openai-native/high is recorded. No CUA toolReceived event occurs in this invocation. An earlier case review (8 November) traced a reused Responses WebSocket that stalled 260.073 s before OS error 49, then reconnected and produced output about 6.6 s later. Its original fixed findings are preserved. Those exact SQLite rows are no longer retained (verified read-only), so this transport attribution is historical evidence, not independently reverified today. Surviving app metadata confirms the long pre-phrase delay and fast TTS path. The underlying socket/network trigger remains unresolved.

4. **Other important delays:** 88E50116 takes 100.097 s total = 50.133 s recording + 49.964 s after release. BF61A973 takes 60.682 s = 11.136 + 49.546 s. 27928D13 takes 40.022 s = 5.742 + 34.280 s. By contrast 39679F5A takes 67.419 s largely because recording lasts 61.021 s; post-release time is only 6.398 s. The visual and inventory preserve these distinctions.

5. **Long silent agent run then Stop:** DB4833F8 (9 Nov 18:29:12). Hold 2.782 s; dispatch 2.952 s; first tool activity 6.347 s; 18 host CUA tool calls, three host-reported failures (two not_dispatched, one unknown delivery); speech cancelled at 137.061 s and run cancelled at 137.102 s, with no first PCM/phrase/playback. Native journal confirms native refusal, uncertain press_key delivery/provider error, and JS rejection; it also contains caught get_app_state refusals that need not fail the enclosing call. Host Stop/revoke and cleanup are recorded. This is cancellation during prolonged work, not a failed microphone invocation. Actual user goal and UI effects are not independently established.

6. **Two additional no-speech invocations:** 2D43E374 submits and completes but speech is cancelled at +14.472 s before audio; final token comes at +16.627 s. D933BAA1 completes transcription at +3.395 s and is accepted at +3.403 s without a new run, consistent with steering into concurrent work. Retained metadata cannot establish whether its intended spoken response was suppressed or subsumed. Do not count either as a verified model failure.

7. **One nonvoice agent failure:** 5C0E77F0 (9 Nov 23:30:44), ollama-local, fails as codexFailed at +0.137 s before inputDispatched. No retained fixed subtype distinguishes attachment/pre-dispatch preparation, model-adapter validation, or another pre-dispatch exception. No microphone or speech was requested by the trace.

8. **Tool-level reliability differs from turn status:** 12 host tool failures across 111 observed CUA calls (10.8%) in three interactions: 9B9F0740 (3/17), C1CD53BD (6/45), DB4833F8 (3/18). Nine report not_dispatched, three unknown delivery. Two of these interactions ultimately record completed. Error counts are not independent user invocation failures, and successful tool acknowledgments do not prove UI correctness. Installed native journals additionally show caught refused get_app_state operations; correlation/rotation prevent using their raw event count as a user failure rate.

9. **31 native audio-ducking failure events** occur in the earlier long-running launch. These are side-effect/attenuation failures, not 31 failed recordings. They occur with Bluetooth input/output metadata; speech still starts for the corresponding successful invocations. No timing or microphone causal attribution is established.

## Every retained microphone-backed invocation

| ID prefix | IST start | Recording s | First playback s | After release s | Outcome |
| --- | --- | ---: | ---: | ---: | --- |
| 1B5C5C24 | 08 Nov 21:26:07 | 9.330 | 30.728 | 21.398 | playback-started |
| A7634789 | 08 Nov 21:28:27 | 6.714 | 12.021 | 5.307 | playback-started |
| E598164D | 08 Nov 21:29:09 | 10.026 | 12.467 | 2.441 | playback-started |
| EF43643D | 08 Nov 21:30:09 | 7.261 | 9.355 | 2.094 | playback-started |
| BBF2DDFE | 08 Nov 21:30:29 | 4.590 | 8.633 | 4.043 | playback-started |
| 0102C4AC | 08 Nov 21:30:42 | 7.553 | 16.250 | 8.697 | playback-started |
| DFFA3D15 | 08 Nov 21:31:23 | 4.828 | 6.917 | 2.089 | playback-started |
| 5EE77177 | 08 Nov 21:31:59 | 10.176 | 12.406 | 2.230 | playback-started |
| 39679F5A | 08 Nov 21:35:34 | 61.021 | 67.419 | 6.398 | playback-started |
| 05AC7C21 | 08 Nov 21:39:05 | 16.600 | 25.984 | 9.384 | playback-started |
| E5B4760E | 08 Nov 22:17:31 | 4.862 | 20.959 | 16.097 | playback-started |
| D8F0885F | 08 Nov 23:25:43 | 3.453 | 271.780 | 268.327 | playback-started |
| D0DD5433 | 09 Nov 01:14:50 | 34.392 | 43.404 | 9.012 | playback-started |
| E4407990 | 09 Nov 09:41:13 | 4.796 | 18.844 | 14.048 | playback-started |
| F16568B6 | 09 Nov 13:57:57 | 3.527 | 20.164 | 16.637 | playback-started |
| E28EEB80 | 09 Nov 13:59:51 | 47.994 | 54.643 | 6.649 | playback-started |
| 6A0346B0 | 09 Nov 14:01:05 | 19.738 | 24.973 | 5.235 | playback-started |
| 2D43E374 | 09 Nov 14:01:44 | 11.439 | — | — | speech-cancelled-before-audio |
| D933BAA1 | 09 Nov 14:01:58 | 3.299 | — | — | accepted-without-own-run |
| 6064E49D | 09 Nov 14:02:45 | 0.312 | — | — | failed:localInference |
| D18A6D5C | 09 Nov 14:02:46 | 44.091 | 49.752 | 5.661 | playback-started |
| 47E1832A | 09 Nov 14:06:29 | 5.821 | 8.173 | 2.352 | playback-started |
| BF61A973 | 09 Nov 14:06:50 | 11.136 | 60.682 | 49.546 | playback-started |
| CAA6DFBF | 09 Nov 14:08:52 | — | — | — | failed:recordingLimit |
| A3E017C9 | 09 Nov 17:45:24 | 0.547 | — | — | failed:localInference |
| 8117873C | 09 Nov 17:45:27 | 0.266 | — | — | failed:localInference |
| FA5ED96D | 09 Nov 17:45:28 | 4.476 | 8.062 | 3.586 | playback-started |
| 66E0F2EE | 09 Nov 17:46:07 | 8.688 | 12.046 | 3.358 | playback-started |
| CA0B68E7 | 09 Nov 17:49:45 | 0.259 | — | — | failed:localInference |
| 88E50116 | 09 Nov 17:49:47 | 50.133 | 100.097 | 49.964 | playback-started |
| DE909AD9 | 09 Nov 17:52:20 | 27.287 | 42.180 | 14.893 | playback-started |
| 1A9A7871 | 09 Nov 18:24:31 | 0.243 | — | — | failed:localInference |
| 27928D13 | 09 Nov 18:24:33 | 5.742 | 40.022 | 34.280 | playback-started |
| 50489FD3 | 09 Nov 18:25:30 | 5.141 | 29.190 | 24.049 | playback-started |
| DB4833F8 | 09 Nov 18:29:12 | 2.782 | — | — | cancelled-before-speech |

All 131 IDs, including excluded fixtures and partial traces, are preserved in interactions.csv and analysis.json. The frozen metadata and supplemental fixed-enum file make the analysis reproducible without reading content.

## Evidence gaps and next discriminating checks

- Preserve compact per-invocation timing summaries separately from high-volume playback chunk events; otherwise all-time metrics are irrecoverable after rotation. Include live/test origin, press/gesture mode, deployed commit/build, first commentary and first final answer, and terminal outcome. This is a proposal; no retention or instrumentation behavior changed.
- For short-press failures, use a deterministic recorder fixture with start/first-frame/release ordering at 100–1000 ms. Observe session/generation, engine-ready, captured frame count, stop result and selected failure class. Verify empty/cancelled recordings never invoke inference and remain recoverable. Current source guard alone is not deployed acceptance.
- For the large dispatch gap, capture correlated request sent, response headers/first provider event, first reasoning/tool event, first commentary text, phrase enqueue/send, first PCM and playback-start markers. Separate local queue, provider wait and phrase policy; do not label the entire interval model inference.
- Add local ASR process start/model-ready/reuse milestones and stamp worker preparation with invocation correlation without stealing another turn’s context. Keep capture bounded and metadata-only.
- Bring diagnostics.py fixed-enum allowlists into agreement with source: it currently suppresses localInference and newer model/effort labels. This report restores only fixed enums from the exact exported source watermarks; production tooling was not edited.
- Independent audible onset requires a separately authorized signed-output/hardware measurement. Native UI outcome/recovery review requires scoped content/effect evidence; this metadata review cannot assert task success or precise UI cause.

## Verification and source anchors

Re-ran analyze.py against the frozen snapshot; verified cohort totals, first-event selection, same-launch intervals and additive duration identities. The metadata export is marked complete, current health counters are zero, and CUA selection gaps remain explicit. No app build, test suite, model service, hardware capture, signing or TCC change was run. Two new focused cases and one previously authored case are stored in evaluations/interaction-reviews/{6064E49D…,D8F0885F…,DB4833F8…}.

- Sources/Diagnostics/DiagnosticModels.swift (DiagnosticLimits, build identity)
- Sources/Diagnostics/DiagnosticStore.swift (continuous capture, tick, prune)
- Sources/Diagnostics/InteractionTrace.swift (trace lifecycle and legacy rotation)
- Sources/ModifierShortcut.swift; Sources/AppCoordinator.swift (polling, provisional press, recording boundary)
- Sources/Voice/VoiceCaptureLifecycle.swift; Sources/Voice/STT/Core/StreamingVoiceController.swift (release and empty-capture lifecycle)
- Sources/Voice/STT/Local/LocalASRProvider.swift; LocalASRWarmRuntime.swift (worker lifecycle)
- Sources/Agent/CodexAppServer.swift; CodexClient.swift (eager preparation, dispatch, token milestones)
- Sources/Speech/SpeechCoordinator.swift; StreamingPCMPlayer.swift (PCM arrival and playback callback)
- ComputerUse/src/diagnostics/journal.ts; ComputerUse/scripts/diagnostics.py (native evidence and bounded retention)
