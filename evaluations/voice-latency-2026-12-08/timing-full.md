# Oko voice latency · 8 December 2026

**Installed Release, India, Apple Silicon.** Key release to playback start was **12.70 s median / 32.92 s p90** across 173 measured responses. The fastest was **2.25 s**. Zero met one second. First synthesized PCM arrived at **12.66 / 32.87 s**. The logs have neither the acoustic end of the user's speech nor sound at the ear. Playback start is the closest measured endpoint. Metadata cannot grade whether the first phrase answered the question.

1. **Screenshot, no tool invoked** was the fastest observed path at **5.41 / 9.84 s** (74). Plain, image-free voice had **zero classifiable samples**.
2. **Tool turns** took **19.00 / 41.53 s** (92). On 72 matched playback turns with hosted search before first text, subtracting its recorded intervals gives an optimistic **7.07 / 14.22 s**, versus **19.11 / 41.53 s** on those exact turns. The logs cannot establish which searches an answer could omit.
3. **Local overlap** can recover tens to hundreds of milliseconds. Even removing the entire measured first-request preparation gives **12.22 / 33.13 s** versus **12.51 / 33.52 s** on its 166 paired turns. The biggest block is first send to first returned text at **11.31 / 31.96 s**, including any intervening tool calls. It accounts for a median **91%** of time to playback on the same 166 pairs.

## Installed build and sample

The active diagnostics root is [~/.oko/diagnostics](/Users/aryaveer/.oko/diagnostics). The older Application Support directories contain November data. The current app sets its home-relative root in [AppDirectories.swift](/Users/aryaveer/Projects/mac-voice-companion/Sources/AppDirectories.swift:5) and names the diagnostics directory and ledger in [DiagnosticStore.swift](/Users/aryaveer/Projects/mac-voice-companion/Sources/Diagnostics/DiagnosticStore.swift:21). Full events rotate at seven days or 16 MiB, the selected ledger at 90 days or 32 MiB. The live writer snapshot had zero dropped records, write failures, encoding failures and rotation failures. It reported 507 dropped **content bytes**, a different counter. [Writer snapshot](/Users/aryaveer/.oko/diagnostics/status.json)

The installed bundle ID is `dev.macvoicecompanion.prototype`. The plist has no marketing version, build number or Git revision. The arm64 Mach-O image UUID is `99C3B78A-DFAD-3C6E-8215-5A0CCF96940F`, matching the diagnostic build. Its executable SHA-256 is `b69807ce5def5a4740d1147142095e427408ada53eb91fc537322e99e08233ab`, identical to the local **Release** product. DerivedData identifies this repository's Xcode project. The Release binary timestamp is **4 Dec 13:16:11 IST**. The checkout reflog records a switch back to **main at 995ce2a1** at 13:09:57. This supports the branch attribution, but an unstamped executable cannot establish a clean commit or rule out uncommitted inputs. [Installed plist](/Applications/Oko.app/Contents/Info.plist) · [Matched build metadata](/private/tmp/oko-release-derived-data/info.plist)

The fixed seven-day window ends **8 Dec 00:23 IST**, exclusive. Across nine executable UUIDs, 300 interactions recorded a final transcript and 287 also had a turn summary. Of these, 274 completed, seven failed and six were cancelled. Detailed events survived from **3 Dec 21:46 IST**. For the installed executable, 211 interactions had an explicit talk-key press, 206 a release, 193 a final transcript, 183 a summary, 182 a first request and 173 both release and playback. These detailed key turns span **4–8 Dec IST**. Earlier ledger-only turns can supply call statistics but lack enough markers for key-to-audio. Eighteen of the 287 weekly summary turns had a manual-start marker and 76 lacked a retained start gesture. The installed-key cohort excludes both categories. No trials were sent.

**Reading the tables.** Cells are **median / p90 (available pairs)**. Time is milliseconds. Empty cells have no matching observations. Failures and interruptions contribute their observed stages. Missing playback is never counted as zero. Unknown includes seven key-to-playback measurements without a same-interaction summary. Some steers resume a different run. The query does not borrow its metadata to impute their model or tool type. “Tools” means any recorded function or hosted search over the turn. “Image only” means at least one image on the first call and zero tools invoked. All 84 installed-key image-only requests had a window capture. All 182 classifiable installed first requests contained one image, including the tool turns. Tool definitions in a request do not count as invocations.

## Installed talk-key turns

| ms, bytes or tokens | All | Plain | Image only | Tools | Unknown |
|---|---:|---:|---:|---:|---:|
| Mic | 186/245 (201) | — | 187/240 (84) | 187/244 (98) | 178/441 (19) |
| Listening | 569/1,042 (193) | — | 573/984 (83) | 594/1,189 (96) | 354/576 (14) |
| STT | 287/530 (193) | — | 254/530 (84) | 311/535 (98) | 135/326 (11) |
| Prep | 250/414 (182) | — | 255/416 (84) | 248/400 (98) | — |
| JSON | 5/11 (183) | — | 5/10 (84) | 6/11 (98) | 56/56 (1) |
| SendText | 11,311/31,964 (175) | — | 4,382/8,909 (77) | 18,134/39,381 (98) | — |
| Call1Text | 8,718/29,442 (144) | — | 4,382/8,909 (77) | 17,761/35,831 (67) | — |
| Phrase | 40/160 (166) | — | 62/179 (74) | 24/144 (92) | — |
| TTS | 160/236 (173) | — | 144/209 (74) | 173/293 (92) | 58/179 (7) |
| PCM | 12,664/32,865 (173) | — | 5,350/9,791 (74) | 18,948/41,477 (92) | 16,619/24,901 (7) |
| Play | 12,703/32,924 (173) | — | 5,406/9,843 (74) | 18,998/41,530 (92) | 16,663/24,950 (7) |

| ms, bytes or tokens | All | Plain | Image only | Tools | Unknown |
|---|---:|---:|---:|---:|---:|
| Request | 694,424/1,039,897 (182) | — | 674,286/1,036,515 (84) | 734,087/1,040,915 (98) | — |
| Images | 1/1 (182) | — | 1/1 (84) | 1/1 (98) | — |
| NewImages | 1/1 (183) | — | 1/1 (84) | 1/1 (98) | 1/1 (1) |
| JPEG | 184,930/247,382 (183) | — | 174,888/243,616 (84) | 188,132/256,062 (98) | 237,120/237,120 (1) |
| ImageURL | 246,161/329,973 (182) | — | 233,207/324,845 (84) | 250,865/341,218 (98) | — |
| Calls | 1/2 (182) | — | 1/1 (84) | 1/3 (98) | — |
| WireSum | 879,494/1,637,641 (182) | — | 674,286/1,041,117 (84) | 961,132/2,484,222 (98) | — |
| Input | 67,167/121,665 (168) | — | 60,414/118,595 (76) | 71,153/122,568 (92) | — |
| Cached | 49,920/115,482 (168) | — | 49,408/113,920 (76) | 50,432/115,789 (92) | — |
| Reason | 40/322 (168) | — | 0/76 (76) | 84/430 (92) | — |
| Output | 162/761 (168) | — | 71/304 (76) | 289/991 (92) | — |
| AllInput | 87,782/132,016 (174) | — | 60,633/121,105 (77) | 102,801/226,572 (97) | — |
| AllCached | 53,888/125,082 (174) | — | 49,024/113,843 (77) | 55,424/211,149 (97) | — |
| AllReason | 40/335 (174) | — | 0/75 (77) | 90/479 (97) | — |
| AllOutput | 207/969 (174) | — | 72/303 (77) | 362/1,254 (97) | — |

**Mic** is the first positive capture callback that makes the notch eligible to show listening. **Listening** is the published voice phase supplying its literal title. Neither event timestamps a painted frame. **STT** ends at the published final transcript. **Prep** spans harness entry to its first model call, including **JSON**, the first body serialization. **SendText** runs from the first call's local send callback to the first observed text delta on any call. **Call1Text** requires text on the first call. These use text visible to the client. Hidden tokens have no first-token timestamp. **Phrase** reconstructs the first text delta's app-clock time from its terminal model event and offsets, then subtracts it from the phrase-ready event. This is a millisecond-scale estimate. The separate app-published token marker can occur *after* the first phrase (24 installed pairs), so substituting it changes the measure. **TTS** starts at first phrase send. **PCM** and **Play** start at key release. TTS session initialization runs concurrently with the model. [Notch projection](/Users/aryaveer/Projects/mac-voice-companion/Sources/Presentation/IslandActivitySource.swift:30) · [Voice state](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Transcription/StreamingVoiceController.swift:20) · [Request metering](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnDiagnostics.swift:212) · [First PCM](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/SpeechCoordinator.swift:314) · [Playback callback](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/StreamingPCMPlayer.swift:485)

**Request sizes.** Request is serialized body bytes before the WebSocket envelope, including history, instructions, tools and inline images. WireSum is the sum of those body sizes across calls, excluding protocol overhead and transport retransmissions. JPEG is the turn's encoded image byte field. ImageURL is bytes of the inline image URL strings, including base64, on the first request. Images includes every image in that request. NewImages is the turn input counter. Steers can update the image sample and encoding fields during a turn. WireSum is a logical payload total; its name does not imply a wire capture. Exact network bytes and dimensions of every re-sent historical or tool image are unavailable. The installed summary image samples contained **182 window images at 1280×832** and **one attachment at 591×1280**. Across all 287 weekly summaries there were 267 and 20 respectively. Input/Cached/Reason/Output are provider-reported **first-call** tokens. All-prefixed fields are **summed turn usage**. The reasoning count is a subset of output when reported as such by the provider. Older history can contribute cached tokens again on each call. Missing usage is excluded. [Counting code](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnDiagnostics.swift:128)

### By model and reasoning effort

| ms, bytes or tokens | ? ? | gpt-6.2-sol high | gpt-6.2-sol low |
|---|---:|---:|---:|
| Mic | 176/468 (18) | 172/242 (72) | 190/243 (111) |
| Listening | 352/577 (13) | 632/1,162 (69) | 568/972 (111) |
| STT | 134/340 (10) | 291/660 (72) | 301/462 (111) |
| Prep | — | 256/423 (72) | 248/359 (110) |
| JSON | — | 2/7 (72) | 7/12 (111) |
| SendText | — | 11,702/44,502 (66) | 11,017/27,657 (109) |
| Call1Text | — | 11,040/33,636 (54) | 7,348/24,321 (90) |
| Phrase | — | 19/77 (64) | 72/183 (102) |
| TTS | 58/179 (7) | 168/232 (64) | 160/239 (102) |
| PCM | 16,619/24,901 (7) | 13,428/46,006 (64) | 11,822/28,405 (102) |
| Play | 16,663/24,950 (7) | 13,480/46,058 (64) | 11,891/28,462 (102) |

| ms, bytes or tokens | ? ? | gpt-6.2-sol high | gpt-6.2-sol low |
|---|---:|---:|---:|
| Request | — | 468,316/649,825 (72) | 936,696/1,052,314 (110) |
| Images | — | 1/1 (72) | 1/1 (110) |
| NewImages | — | 1/1 (72) | 1/1 (111) |
| JPEG | — | 190,472/243,659 (72) | 184,088/254,658 (111) |
| ImageURL | — | 253,987/324,903 (72) | 245,257/339,697 (110) |
| Calls | — | 1/2 (72) | 1/2 (110) |
| WireSum | — | 504,229/1,001,715 (72) | 970,408/2,041,858 (110) |
| Input | — | 36,748/65,167 (64) | 99,016/126,896 (104) |
| Cached | — | 25,728/52,378 (64) | 83,712/120,730 (104) |
| Reason | — | 105/532 (64) | 0/125 (104) |
| Output | — | 202/1,229 (64) | 147/498 (104) |
| AllInput | — | 44,366/87,800 (65) | 106,673/133,176 (109) |
| AllCached | — | 31,616/60,570 (65) | 86,656/127,206 (109) |
| AllReason | — | 186/589 (65) | 0/125 (109) |
| AllOutput | — | 311/1,453 (65) | 186/518 (109) |

## Transport and tool time

| ms, bytes or tokens | First socket call |
|---|---:|
| Connected | 19/36 (179) |
| Send | 29/42 (179) |
| Frame | 360/733 (179) |
| Created | 1,295/2,211 (179) |
| PostCreated | 7,172/28,342 (143) |
| Pre | 1,816/2,998 (167) |
| Total | 8,476/33,904 (167) |

These are first-call socket measurements. Connected starts at call entry and includes authorization, socket preparation and envelope work. Send spans the connected callback to completion of the local WebSocket send. Frame and Created start at that send and end at first received frame and `response.created` respectively. PostCreated ends at first text on that same call. Pre and Total are **provider-reported** pre-inference and total durations; they overlap client measurements and Total extends past first audio on some turns. Oko's instrumentation cannot isolate on-wire upload, India RTT, provider queue, prefill, safety processing or hidden reasoning duration. Pre-inference includes more than queueing. The 143 PostCreated samples can include hosted searches. Of 182 installed first-call records, 174 reused a socket, five used a fresh socket, two used HTTP and one omitted connection metadata. On HTTP the app may mark send at headers when the sent notification is missing. Credentials and billing identity are absent from the timing records. [Transport definitions, checked 8 Dec](/Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/DIAGNOSTICS.md) · [Socket send](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift:170) · [HTTP send](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelClient.swift:197)

Of 98 installed tool turns, 71 used only hosted search, 20 only functions and seven both. In 77 turns, at least one timed hosted search overlapped the pre-text interval. Their **non-overlapping search time** was **11.18 / 28.28 s**. Of 175 turns with send-to-text timing, 31 first returned text on a later call. From the initial send to the send of that text-bearing call was **12.38 / 40.55 s**. The summed time *between* calls on those 31 was **0.118 / 12.24 s**. The remainder includes earlier model calls. A tool classified anywhere in the turn may run after speech begins. Only the clipped search statistic explicitly attributes time before text. [Model-event instrumentation](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnDiagnostics.swift:224)

## Comparison with 18 November

| Stage | 18 Nov supplied | Installed median | Interpretation |
|---|---:|---:|---|
| Release → final transcript | 135 ms | 287 ms | 152 ms slower in the current sample. Today's Parakeet buffers PCM during the hold and decodes the whole clip at finish. |
| Request build | 120–380 ms | 250 ms whole prep; 5 ms JSON only | Broad preparation is within the old range. The older baseline does not separate serialization, so a 5 ms versus 120 ms speedup cannot be inferred. |
| Request → first word | 7.6 s | 11.31 s first send → returned text; 11.52 s working → app token | Slower on these real turns. Model, history, effort, search and question mix differ. |
| First token → first phrase | 423 ms | ~40 ms raw text → phrase; 30 ms signed app marker → phrase | Much shorter by either current marker. |
| TTS → first PCM | 82 ms | 160 ms | 78 ms slower, using first phrase send as today's start. |
| Release → first audio | 9.1 s | 12.66 s PCM; 12.70 s playback | Roughly 3.6 s slower at the median. |

The old **~250 ms network** and **~280 ms pre-inference** came from warm, trivial probes. The current first-frame delay is **360 ms** and reported pre-inference on these real requests is **1,816 ms**. First-frame delay contains server work, so it cannot refresh the India network figure. No bare greeting, priority-tier or alternate-route experiment was run. The 18 Nov real-turn figures are the supplied baseline; the project record corroborates 7.6 s and documents the separate trivial-prompt experiment. [18 Nov speed notes](/Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/SPEED.md:16) · [18 Nov route benchmark](/Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md)

## Opportunities ranked by measured leverage

These estimates subtract a measured interval from each matched playback turn before computing percentiles. They assume all other work stays constant. They are bounds on the specified work, not measured performance of a new build. Evidence for all options is first-party Oko diagnostics from 4–8 Dec 2026 and local source checked 8 Dec. Swift effort is an engineering estimate.

### 1. Avoid or defer a hosted search when the first useful answer is already known

On 72 playback turns with measured search before first text, removing the entire search interval moves **19.11 / 41.53 s to 7.07 / 14.22 s**. An early answer that still requires a search has no measured counterfactual. In particular, a spoken acknowledgement does not establish that the question was answered. The observed screenshot/no-tool path is **5.41 / 9.84 s**, a separate cohort with easier or different requests. **Cost and fit:** zero new integration fees assumed, potentially fewer provider calls on the user's ChatGPT route; Apple Silicon, India, screenshots and tools remain supported. No new provider or terms acceptance is involved in changing local request/tool policy. Current contract permissibility was not independently verified. **Effort:** moderate for routing or early narration plus answer-quality evaluation. Omitting necessary current facts or speaking before a tool confirms a result can produce a wrong answer. Search duration alone cannot select safe turns. [OkoAgentRuntime.swift L371](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:371) · [HarnessTurnDiagnostics.swift L224](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnDiagnostics.swift:224)

### 2. Prepare known request inputs during the key hold

The key was held **4.26 / 16.64 s**. Stage and encode the already-captured pixels while the person speaks, parallelize configuration/catalog/workspace preparation, and bind the final transcript and current state at release. Moving only JPEG encoding gives **12.45 / 33.43 s**, versus **12.51 / 33.52 s** on 166 pairs. Eliminating the entire broad prep interval gives an optimistic **12.22 / 33.13 s**. These estimates overlap. Earlier *remote* context upload or prefill is a separate implementation: today's socket check sends no screenshot prefix. Its first-audio time cannot be estimated reliably from the logs. **Cost and fit:** local-only overlap adds no billable requests on the existing ChatGPT route; same India path, Apple Silicon, vision and tools. A remote prefix may consume plan usage even for a cancelled gesture, and its price and current sign-in support are unverified. **Terms:** no new external use for local prep; speculative early transmission changes when screen data leaves the Mac and needs separate route and consent validation. **Effort:** small to moderate for JPEG reuse, moderate for invalidation across active threads, steering, workspace and model changes. [AppCoordinator.swift L1120](/Users/aryaveer/Projects/mac-voice-companion/Sources/AppCoordinator.swift:1120) · [HarnessTurnInput.swift L34](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnInput.swift:34) · [OkoAgentRuntime.swift L242](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:242) · [18–20 Nov prefix proposal and deferral](/Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/SPEED.md)

### 3. Decode completed speech segments during the hold

Audio delivery is streamed, but the current Parakeet channel appends PCM in memory and invokes recognition once at finish. Flush to final transcript was **199 / 402 ms**. Subtracting that *entire* interval from the 173 matched turns gives **12.45 / 32.68 s**, versus **12.70 / 32.92 s**. A real incremental decoder must still reconcile the final audio tail. **Cost and fit:** additional on-device computation, no extra paid API requests or new service terms. Works on the present sign-in route in India with the same vision and tool support. **Effort:** moderate to high for segmented decoding and stable final-word reconciliation. Repeated partial passes can increase CPU load or revise words that change the user's intent. [ParakeetTranscriber.swift L17](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Transcription/ParakeetTranscriber.swift:17) · [StreamingVoiceController.swift L125](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Transcription/StreamingVoiceController.swift:125)

### 4. Prepare the audio output engine while waiting for the model

First PCM to playback took **51 / 66 ms**. Removing that entire interval gives **12.66 / 32.87 s** on 173 turns. The actual gain will be smaller because PCM conversion and scheduling still need samples. Phonon startup already overlaps model work and finished before the phrase was ready in **173/173** matched responses. **Cost and fit:** local Apple Silicon audio work, no additional provider charge or new service terms, compatible with the existing ChatGPT account, India route, vision and tools. **Effort:** small to moderate. A held audio engine must honor output-device changes, interruption, privacy and cancellation. [SpeechCoordinator.swift L320](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/SpeechCoordinator.swift:320) · [StreamingPCMPlayer.swift L430](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/StreamingPCMPlayer.swift:430)

## Post-release dependency audit

Values are installed-key median / p90. A containing interval bounds the work where its owner logs no independent timer. They cannot be added across overlapping intervals.

| Work on the voice path | What can overlap and what must wait | Measured interval and source |
|---|---|---|
| Capture, stop, drain, final WAV and buffered PCM | Resampling and streaming PCM already start while held. Maintain contiguous PCM/span metadata during capture to avoid rebuilding the full WAV at stop. The last tap callback, converter tail and authoritative stop need the release. Connection/PCM sending already overlap capture; drain the final tail before recognition. | Release → engine stopped **20/25 ms**, release → drain **62/97 ms**, drain → flush **7/51 ms**. WAV-only cost unavailable. [MicrophoneCapture.swift L193](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Capture/MicrophoneCapture.swift:193) · [MicrophoneCapture.swift L452](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Capture/MicrophoneCapture.swift:452) · [StreamingVoiceController.swift L125](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Transcription/StreamingVoiceController.swift:125) |
| Parakeet recognition | Whole-recording inference starts after the tail. Decode stable prefixes while held only if the final tail can revise the hypothesis. A speculative model call from a partial transcript additionally risks wasting inference or acting on the wrong request. | Flush → final **199/402 ms**, including worker release and publication. No logged time-to-stable-prefix or valid end-to-end estimate for speculative answers. [ParakeetTranscriber.swift L41](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Transcription/ParakeetTranscriber.swift:41) |
| Screen capture, AX, attachment lease, composer handoff | Screen and AX already start concurrently at press. Finish independent image staging/encoding then. The current transcript handler still joins the attachment task and any composer finalization; correct invocation, current draft and attachment ownership must be rechecked. | Final → accepted **7/19 ms** including all handoff work. Local queue **0/0 ms**. Capture time before release is not an extra post-release cost. [NativeWindowContext.swift L61](/Users/aryaveer/Projects/mac-voice-companion/Sources/Context/NativeWindowContext.swift:61) · [InvocationContextLease.swift L51](/Users/aryaveer/Projects/mac-voice-companion/Sources/Context/InvocationContextLease.swift:51) · [AppCoordinator.swift L1317](/Users/aryaveer/Projects/mac-voice-companion/Sources/AppCoordinator.swift:1317) · [AppCoordinator.swift L1352](/Users/aryaveer/Projects/mac-voice-companion/Sources/AppCoordinator.swift:1352) |
| Retiring run, thread restoration, socket preparation, validation, primary and extra scene resolution | Start independent scene resolutions together; some are already-running leases. Retain or reuse valid prepared state for the same conversation. Revalidate changed workspace and wait for prior tool cleanup before allowing conflicting actions. History load and socket opening are sequential inside runtime preparation and can overlap where authorization and thread identity allow. | Run → context ready **17/74 ms**, combined. Separate cleanup, restore, validation and scene times unavailable. [AgentCoordinator.swift L263](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/AgentCoordinator.swift:263) · [AgentCoordinator.swift L374](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/AgentCoordinator.swift:374) · [AgentCoordinator.swift L395](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/AgentCoordinator.swift:395) · [OkoAgentRuntime.swift L107](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:107) |
| Configuration, skill scan, input images, workspace, prompts, history, body | Snapshot invariant catalog/prompt/history pieces at press. Scan catalog, prepare workspace, resolve configuration and encode independent attachments concurrently. Bind text-dependent skill selection, current canvases, permissions, focus, model and any steer at send. Preserve the ordering of multiple images. | Harness prep **250/414 ms**; JPEG **63/108 ms**; serialization **5/11 ms**. Per-turn residual after subtracting JPEG and JSON **178/308 ms**, collectively; no per-operation counters. Per-turn image encoding can be overwritten on steers. [OkoAgentRuntime.swift L242](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:242) · [OkoAgentRuntime.swift L262](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:262) · [OkoAgentRuntime.swift L306](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:306) · [HarnessTurnInput.swift L34](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnInput.swift:34) · [HarnessHistory.swift L69](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessHistory.swift:69) |
| Request authorization, socket checks, envelope encoding, actual send and remote processing | Authorization and socket preparation already start at press, but the actual request reauthorizes and may await an open or stale-socket check. Reuse valid authorization/connection work across that boundary with invalidation for expiry/account changes. Only stable envelope/prefix fields can be prepared before the final body. Provider prefill while held would require a separately validated continuation protocol. Final question-dependent reasoning still needs the transcript. | First-call socket start → connected callback **19/36 ms**, connected → local send **29/42 ms**. No isolated credential, wire-upload, queueing, prompt-prefill or reasoning time. [ModelSocket.swift L91](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift:91) · [ModelClient.swift L110](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelClient.swift:110) · [ModelSocket.swift L142](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift:142) · [ModelSocket.swift L179](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift:179) |
| History persistence versus event consumption | The stream is created before the initial history writes. Oko awaits thread/user persistence before consuming buffered events. A serialized background writer could overlap consumption while preserving replay, order and crash behavior. Tool-call model items and tool outputs are also persisted inline. Completion-time cleanup/persistence can delay a final-only fallback, while streaming speech can already proceed. | Write durations and buffered-text age are unavailable. This makes the client first-text metric an observation boundary. [OkoAgentRuntime.swift L317](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:317) · [OkoAgentRuntime.swift L349](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:349) · [OkoAgentRuntime.swift L363](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:363) · [OkoAgentRuntime.swift L428](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:428) · [OkoAgentRuntime.swift L460](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:460) |
| Tool batches and subsequent model calls | Narrate an independently justified answer while tools run if the answer permits. Parallelize only independent read-only calls after consent. Commands changing shared state, UI actions and follow-up inference that consumes their results have serial dependencies. | **Zero** installed turns had multiple reported functions in one model call. No measured gain for concurrent local function execution. Hosted search and inter-call time are reported above. [OkoAgentRuntime.swift L454](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:454) · [OkoAgentRuntime.swift L465](/Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift:465) |
| Phrase selection and TTS | Streaming text, structured beats, and TTS preload already overlap generation. Phrase selection requires enough semantically useful text. Phonon uses sentence segmentation. The adaptive 350 ms timer is a different speech policy. Preload could begin at press, but missed no first phrase in this sample. | First text → phrase **~40/160 ms**; TTS startup **253/462 ms**; phrase ready → send **0/17 ms**; phrase send → PCM **160/236 ms**. Session start → PCM **12.07/32.48 s** includes waiting for model text. [AppCoordinator.swift L1258](/Users/aryaveer/Projects/mac-voice-companion/Sources/AppCoordinator.swift:1258) · [PhononSpeechProvider.swift L66](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/PhononSpeechProvider.swift:66) · [SpeechCoordinator.swift L131](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/SpeechCoordinator.swift:131) · [SpeechCoordinator.swift L262](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/SpeechCoordinator.swift:262) |
| Player setup, conversion and first schedule | Prepare output graph and engine during model or TTS work. The first sample buffer, actual scheduling and device latency remain after PCM becomes available. | PCM → player start **51/66 ms**, including setup. Physical onset and downstream device delay unavailable. [SpeechCoordinator.swift L320](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/SpeechCoordinator.swift:320) · [StreamingPCMPlayer.swift L440](/Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/StreamingPCMPlayer.swift:440) |

## Seven-day retained voice summaries

Same stage and size units as above. Timing with a key endpoint still requires that actual key marker; later-only measures can include manual voice. Weekly model-call summaries include older builds. The model label `openai-native` is a redacted fallback label. No model identity can be recovered from it. Reasoning effort is the effective logged selection. Different requests, histories and tools confound comparisons across efforts.

| ms, bytes or tokens | All | Plain | Image only | Tools | Unknown |
|---|---:|---:|---:|---:|---:|
| Mic | 187/245 (193) | — | 188/247 (91) | 187/243 (101) | 190/190 (1) |
| Listening | 580/1,096 (190) | — | 568/995 (90) | 596/1,172 (99) | 556/556 (1) |
| STT | 298/543 (193) | — | 269/544 (91) | 311/537 (101) | 184/184 (1) |
| Prep | 252/436 (286) | — | 255/436 (129) | 250/425 (157) | — |
| JSON | 3/10 (287) | — | 4/10 (129) | 3/10 (157) | 56/56 (1) |
| SendText | 10,982/36,529 (275) | — | 4,364/9,025 (119) | 18,136/48,627 (156) | — |
| Call1Text | 8,215/28,135 (222) | — | 4,364/9,025 (119) | 17,100/36,673 (103) | — |
| Phrase | 37/163 (192) | — | 61/181 (83) | 22/130 (109) | — |
| TTS | 163/234 (192) | — | 145/208 (83) | 173/258 (109) | — |
| PCM | 12,438/33,590 (174) | — | 5,556/10,340 (80) | 18,948/42,674 (94) | — |
| Play | 12,512/33,685 (174) | — | 5,606/10,368 (80) | 18,998/42,727 (94) | — |

| ms, bytes or tokens | All | Plain | Image only | Tools | Unknown |
|---|---:|---:|---:|---:|---:|
| Request | 531,256/1,020,026 (286) | — | 548,973/1,020,356 (129) | 512,959/1,019,736 (157) | — |
| Images | 1/1 (286) | — | 1/1 (129) | 1/1 (157) | — |
| NewImages | 1/1 (287) | — | 1/1 (129) | 1/1 (157) | 1/1 (1) |
| JPEG | 187,941/252,521 (287) | — | 182,759/244,369 (129) | 189,200/255,357 (157) | 237,120/237,120 (1) |
| ImageURL | 250,727/336,749 (286) | — | 243,703/325,848 (129) | 252,567/340,254 (157) | — |
| Calls | 1/2 (286) | — | 1/1 (129) | 1/4 (157) | — |
| WireSum | 626,862/1,360,506 (286) | — | 548,973/1,022,240 (129) | 784,257/2,490,654 (157) | — |
| Input | 49,878/116,849 (269) | — | 37,710/111,045 (118) | 54,555/119,750 (151) | — |
| Cached | 24,960/102,733 (269) | — | 25,728/103,322 (118) | 21,888/102,528 (151) | — |
| Reason | 39/333 (269) | — | 0/106 (118) | 77/431 (151) | — |
| Output | 162/923 (269) | — | 98/412 (118) | 267/993 (151) | — |
| AllInput | 60,196/132,003 (275) | — | 39,478/112,971 (119) | 86,185/222,003 (156) | — |
| AllCached | 30,592/123,059 (275) | — | 25,728/102,886 (119) | 38,208/158,912 (156) | — |
| AllReason | 42/415 (275) | — | 0/106 (119) | 116/529 (156) | — |
| AllOutput | 241/1,094 (275) | — | 99/410 (119) | 416/1,421 (156) | — |

| ms, bytes or tokens | gpt-6.2-sol high | gpt-6.2-sol low | gpt-6.2-sol medium | openai-native high |
|---|---:|---:|---:|---:|
| Mic | 174/245 (82) | 190/243 (111) | — | — |
| Listening | 621/1,162 (79) | 568/972 (111) | — | — |
| STT | 296/660 (82) | 301/462 (111) | — | — |
| Prep | 254/434 (113) | 248/437 (150) | 269/343 (22) | 216/216 (1) |
| JSON | 2/5 (113) | 6/12 (151) | 1/3 (22) | 4/4 (1) |
| SendText | 13,129/60,132 (107) | 9,687/27,677 (147) | 8,844/21,145 (21) | — |
| Call1Text | 9,635/32,781 (77) | 7,028/23,122 (126) | 6,713/22,082 (19) | — |
| Phrase | 20/109 (81) | 67/169 (111) | — | — |
| TTS | 167/228 (81) | 162/237 (111) | — | — |
| PCM | 13,298/46,837 (72) | 11,822/28,405 (102) | — | — |
| Play | 13,345/46,889 (72) | 11,891/28,462 (102) | — | — |

| ms, bytes or tokens | gpt-6.2-sol high | gpt-6.2-sol low | gpt-6.2-sol medium | openai-native high |
|---|---:|---:|---:|---:|
| Request | 436,307/589,898 (113) | 843,776/1,043,216 (150) | 343,350/473,790 (22) | 462,743/462,743 (1) |
| Images | 1/1 (113) | 1/1 (150) | 1/1 (22) | 1/1 (1) |
| NewImages | 1/1 (113) | 1/1 (151) | 1/1 (22) | 1/1 (1) |
| JPEG | 193,277/242,977 (113) | 185,483/252,977 (151) | 198,368/296,197 (22) | 252,838/252,838 (1) |
| ImageURL | 257,807/323,993 (113) | 246,967/337,267 (150) | 264,515/394,954 (22) | 337,143/337,143 (1) |
| Calls | 1/4 (113) | 1/2 (150) | 1/1 (22) | 1/1 (1) |
| WireSum | 497,126/1,318,253 (113) | 905,262/1,982,019 (150) | 366,410/496,586 (22) | 462,743/462,743 (1) |
| Input | 32,750/61,337 (105) | 87,764/123,572 (143) | 24,342/36,857 (21) | — |
| Cached | 21,888/43,648 (105) | 52,608/116,557 (143) | 14,208/25,216 (21) | — |
| Reason | 79/536 (105) | 0/127 (143) | 56/356 (21) | — |
| Output | 187/1,130 (105) | 143/515 (143) | 312/786 (21) | — |
| AllInput | 42,772/142,137 (106) | 96,901/132,166 (148) | 25,309/39,768 (21) | — |
| AllCached | 30,848/105,472 (106) | 55,744/124,774 (148) | 14,208/25,984 (21) | — |
| AllReason | 198/652 (106) | 11/126 (148) | 62/356 (21) | — |
| AllOutput | 432/1,596 (106) | 182/538 (148) | 362/786 (21) | — |

<details>
<summary>Turn type crossed with model and effort, including payloads</summary>

**Installed talk-key interactions**

| ms, bytes or tokens | gpt-6.2-sol high / Image only | gpt-6.2-sol high / Tools | gpt-6.2-sol low / Image only | gpt-6.2-sol low / Tools |
|---|---:|---:|---:|---:|
| Mic | 182/239 (35) | 171/243 (37) | 189/233 (49) | 191/243 (61) |
| Listening | 648/1,096 (34) | 621/1,248 (35) | 568/834 (49) | 579/1,111 (61) |
| STT | 269/633 (35) | 311/660 (37) | 240/471 (49) | 311/456 (61) |
| Prep | 265/421 (35) | 234/435 (37) | 245/365 (49) | 253/352 (61) |
| JSON | 2/7 (35) | 2/6 (37) | 6/12 (49) | 8/11 (61) |
| SendText | 5,103/11,367 (29) | 22,882/64,316 (37) | 4,143/6,515 (48) | 16,658/32,016 (61) |
| Call1Text | 5,103/11,367 (29) | 22,882/53,838 (25) | 4,143/6,515 (48) | 16,324/31,001 (42) |
| Phrase | 22/72 (28) | 16/77 (36) | 80/200 (46) | 56/154 (56) |
| TTS | 158/224 (28) | 172/230 (36) | 129/206 (46) | 176/295 (56) |
| PCM | 5,917/12,865 (28) | 23,891/66,091 (36) | 5,135/7,372 (46) | 17,438/33,670 (56) |
| Play | 5,966/12,924 (28) | 23,944/66,142 (36) | 5,182/7,421 (46) | 17,493/33,727 (56) |

| ms, bytes or tokens | gpt-6.2-sol high / Image only | gpt-6.2-sol high / Tools | gpt-6.2-sol low / Image only | gpt-6.2-sol low / Tools |
|---|---:|---:|---:|---:|
| Request | 458,258/700,047 (35) | 470,867/602,630 (37) | 906,895/1,046,192 (49) | 959,114/1,051,795 (61) |
| Images | 1/1 (35) | 1/1 (37) | 1/1 (49) | 1/1 (61) |
| NewImages | 1/1 (35) | 1/1 (37) | 1/1 (49) | 1/1 (61) |
| JPEG | 165,164/238,666 (35) | 193,337/243,911 (37) | 181,502/245,614 (49) | 184,088/263,259 (61) |
| ImageURL | 220,243/318,246 (35) | 257,807/325,239 (37) | 242,027/327,509 (49) | 245,475/351,035 (61) |
| Calls | 1/1 (35) | 1/4 (37) | 1/1 (49) | 1/3 (61) |
| WireSum | 458,258/700,047 (35) | 534,111/2,012,356 (37) | 906,895/1,057,295 (49) | 1,019,461/2,464,924 (61) |
| Input | 34,336/55,856 (29) | 46,395/69,929 (35) | 89,239/124,875 (47) | 102,801/128,243 (57) |
| Cached | 20,608/45,645 (29) | 26,240/52,301 (35) | 83,840/122,291 (47) | 80,000/119,424 (57) |
| Reason | 38/275 (29) | 237/652 (35) | 0/0 (47) | 45/135 (57) |
| Output | 121/490 (29) | 400/1,389 (35) | 63/169 (47) | 245/599 (57) |
| AllInput | 34,336/55,856 (29) | 57,902/169,850 (36) | 89,384/126,666 (48) | 114,149/230,410 (61) |
| AllCached | 20,608/45,645 (29) | 39,872/143,936 (36) | 83,712/121,958 (48) | 93,312/226,944 (61) |
| AllReason | 38/275 (29) | 332/688 (36) | 0/0 (48) | 44/133 (61) |
| AllOutput | 121/490 (29) | 662/1,688 (36) | 66/186 (48) | 289/625 (61) |

**Seven-day voice summaries**

| ms, bytes or tokens | gpt-6.2-sol high / Image only | gpt-6.2-sol high / Tools | gpt-6.2-sol low / Image only | gpt-6.2-sol low / Tools |
|---|---:|---:|---:|---:|
| Mic | 185/251 (42) | 172/242 (40) | 189/233 (49) | 191/243 (61) |
| Listening | 614/1,142 (41) | 666/1,204 (38) | 568/834 (49) | 579/1,111 (61) |
| STT | 278/654 (42) | 312/655 (40) | 240/471 (49) | 311/456 (61) |
| Prep | 265/417 (51) | 240/458 (62) | 249/451 (67) | 248/384 (83) |
| JSON | 2/5 (51) | 2/5 (62) | 6/11 (67) | 7/11 (83) |
| SendText | 5,566/11,725 (45) | 26,340/75,148 (62) | 3,912/6,580 (65) | 16,324/33,730 (82) |
| Call1Text | 5,566/11,725 (45) | 23,490/52,230 (32) | 3,912/6,580 (65) | 15,615/31,120 (61) |
| Phrase | 26/90 (36) | 17/119 (45) | 80/198 (47) | 43/144 (64) |
| TTS | 158/207 (36) | 170/231 (45) | 130/205 (47) | 176/293 (64) |
| PCM | 6,458/13,762 (34) | 23,891/76,819 (38) | 5,135/7,372 (46) | 17,438/33,670 (56) |
| Play | 6,496/13,814 (34) | 23,944/76,880 (38) | 5,182/7,421 (46) | 17,493/33,727 (56) |

| ms, bytes or tokens | gpt-6.2-sol high / Image only | gpt-6.2-sol high / Tools | gpt-6.2-sol low / Image only | gpt-6.2-sol low / Tools |
|---|---:|---:|---:|---:|
| Request | 415,686/590,297 (51) | 443,398/545,419 (62) | 731,300/1,042,243 (67) | 896,995/1,047,912 (83) |
| Images | 1/1 (51) | 1/1 (62) | 1/1 (67) | 1/1 (83) |
| NewImages | 1/1 (51) | 1/1 (62) | 1/1 (67) | 1/1 (83) |
| JPEG | 178,147/239,923 (51) | 193,551/243,009 (62) | 184,930/238,878 (67) | 186,109/262,972 (83) |
| ImageURL | 237,555/319,923 (51) | 258,575/324,036 (62) | 246,599/318,529 (67) | 248,171/350,652 (83) |
| Calls | 1/1 (51) | 2/6 (62) | 1/1 (67) | 1/3 (83) |
| WireSum | 415,686/590,297 (51) | 597,754/2,937,283 (62) | 731,300/1,043,094 (67) | 964,004/2,179,831 (83) |
| Input | 30,709/51,669 (45) | 37,384/68,449 (60) | 72,312/121,488 (64) | 97,081/124,899 (79) |
| Cached | 23,936/42,624 (45) | 20,864/44,390 (60) | 56,320/117,709 (64) | 50,816/116,403 (79) |
| Reason | 52/287 (45) | 200/679 (60) | 0/0 (64) | 45/168 (79) |
| Output | 128/926 (45) | 304/1,326 (60) | 73/249 (64) | 242/628 (79) |
| AllInput | 30,709/51,669 (45) | 58,092/222,290 (61) | 79,486/123,026 (65) | 106,673/228,671 (83) |
| AllCached | 23,936/42,624 (45) | 39,808/183,424 (61) | 55,936/117,222 (65) | 55,552/199,962 (83) |
| AllReason | 52/287 (45) | 334/854 (61) | 0/0 (65) | 44/164 (83) |
| AllOutput | 128/926 (45) | 919/1,920 (61) | 74/243 (65) | 289/642 (83) |

| ms, bytes or tokens | gpt-6.2-sol medium / Image only | gpt-6.2-sol medium / Tools | openai-native high / Image only |
|---|---:|---:|---:|
| Mic | — | — | — |
| Listening | — | — | — |
| STT | — | — | — |
| Prep | 258/312 (10) | 276/343 (12) | 216/216 (1) |
| JSON | 2/3 (10) | 1/2 (12) | 4/4 (1) |
| SendText | 4,802/5,977 (9) | 13,577/25,362 (12) | — |
| Call1Text | 4,802/5,977 (9) | 16,556/27,048 (10) | — |
| Phrase | — | — | — |
| TTS | — | — | — |
| PCM | — | — | — |
| Play | — | — | — |

| ms, bytes or tokens | gpt-6.2-sol medium / Image only | gpt-6.2-sol medium / Tools | openai-native high / Image only |
|---|---:|---:|---:|
| Request | 366,410/487,918 (10) | 332,839/413,441 (12) | 462,743/462,743 (1) |
| Images | 1/1 (10) | 1/1 (12) | 1/1 (1) |
| NewImages | 1/1 (10) | 1/1 (12) | 1/1 (1) |
| JPEG | 196,356/302,362 (10) | 198,368/264,336 (12) | 252,838/252,838 (1) |
| ImageURL | 261,831/403,173 (10) | 264,515/352,471 (12) | 337,143/337,143 (1) |
| Calls | 1/1 (10) | 1/2 (12) | 1/1 (1) |
| WireSum | 366,410/487,918 (10) | 366,374/655,632 (12) | 462,743/462,743 (1) |
| Input | 17,849/26,943 (9) | 27,474/39,477 (12) | — |
| Cached | 14,208/24,550 (9) | 14,208/25,165 (12) | — |
| Reason | 16/37 (9) | 154/371 (12) | — |
| Output | 131/401 (9) | 490/1,014 (12) | — |
| AllInput | 17,849/26,943 (9) | 35,175/41,482 (12) | — |
| AllCached | 14,208/24,550 (9) | 16,320/25,907 (12) | — |
| AllReason | 16/37 (9) | 154/371 (12) | — |
| AllOutput | 131/401 (9) | 568/1,014 (12) | — |

</details>

## Reproduction

Read-only analysis on 8 Dec 2026. For each metric the unit of observation is one interaction, except that socket submetrics use its first model call. Keys are launch plus sequence for deduplication and launch plus interaction for joining. Each cohort uses all eligible observations inside the fixed window, including interruptions. Local intervals use monotonic elapsed milliseconds. Call offsets align across requests by adding startedAtTurnMS. Missing values are omitted per metric. Percentiles use linear interpolation at (n−1)p and round for display. On a later date retention can remove input segments.

**Build verification commands** (local metadata and hash only):

```sh
plutil -p /Applications/Oko.app/Contents/Info.plist
dwarfdump --uuid /Applications/Oko.app/Contents/MacOS/Oko
shasum -a 256 /Applications/Oko.app/Contents/MacOS/Oko /private/tmp/oko-release-derived-data/Build/Products/Release/Oko.app/Contents/MacOS/Oko
plutil -p /private/tmp/oko-release-derived-data/info.plist
stat -f '%Sm %N' /private/tmp/oko-release-derived-data/Build/Products/Release/Oko.app/Contents/MacOS/Oko
git -C /Users/aryaveer/Projects/mac-voice-companion reflog --date=iso --format='%h %gd %gs' -13
```

The original UUID check read the Mach-O LC_UUID load command directly with Python; the dwarfdump command is its equivalent. Source references above point to the inspected working tree. The timing query below is executable with standard-library Python 3.8+ on macOS. Run it through `python3 -B -` on stdin. It emits the tables and exact in-window segment names. It reads only metadata, never the sessions content store. Input filenames can include an earlier segment solely to recover a launch's executable UUID.

**Verification on 8 Dec.** A second execution reproduced every installed-build stage, payload, model, effort, crossed subgroup and socket table. During the audit Oko rotated away `events-1E2D168C-FFEA-44CC-8926-55BDF02FAF60-00000.jsonl`. The seven-day tables preserve the original 38-segment observation. A rerun against the 37 remaining segments still finds the 287 voice summaries, but pairs 183 releases with summaries instead of the original 193. Exact reconstruction of the older detailed-event cells requires that retired segment. Ledger-based payloads and model usage survive. The analysis did not copy or modify any log.

<details>
<summary>Exact in-window metadata segments under ~/.oko/diagnostics</summary>

```text
events-1E2D168C-FFEA-44CC-8926-55BDF02FAF60-00000.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00000.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00001.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00002.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00003.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00004.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00005.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00006.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00007.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00008.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00009.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00010.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00011.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00012.jsonl
events-32066ABA-EC76-4A3F-B106-12C36415FE76-00013.jsonl
events-38BF9764-A311-4069-9502-E4089AEF25A3-00000.jsonl
ledger-0BC2EF83-340C-4FA8-B395-58C66C513C02-00000.jsonl
ledger-0C2FBB8D-056A-468B-B665-25BD9FB30DC2-00000.jsonl
ledger-0EDD6F6D-8162-4706-AF5A-EBC1F04CF15F-00000.jsonl
ledger-146ABA33-EC0C-47AB-9119-A29F534264DF-00000.jsonl
ledger-1E2D168C-FFEA-44CC-8926-55BDF02FAF60-00000.jsonl
ledger-3026C3CF-88C5-4F01-8223-01DB997E9EBE-00000.jsonl
ledger-32066ABA-EC76-4A3F-B106-12C36415FE76-00000.jsonl
ledger-32066ABA-EC76-4A3F-B106-12C36415FE76-00001.jsonl
ledger-34F9BE1E-9432-47AD-994D-741521F67EFC-00000.jsonl
ledger-38BF9764-A311-4069-9502-E4089AEF25A3-00000.jsonl
ledger-3CDA2BEF-EF1A-4564-B0D2-7F31F52587A2-00000.jsonl
ledger-44650785-13D3-432F-8918-3C269218D042-00000.jsonl
ledger-457940C8-268C-4A29-9650-1E27761F81C0-00000.jsonl
ledger-571DE552-1FD6-4E8D-8A31-010EF0F1FB33-00000.jsonl
ledger-66DFCAB1-3248-4ED3-AAEF-4AC968DC53DE-00000.jsonl
ledger-7C64A0E8-BD54-442B-B67C-9588EC16323E-00000.jsonl
ledger-83BDA845-A692-4D15-8385-99FBB13426B8-00000.jsonl
ledger-940E8DB6-1E2D-40F3-8F4E-90E063557776-00000.jsonl
ledger-9567BA0A-0FE7-408A-97CC-DC5D97A1FCAD-00000.jsonl
ledger-A9F2CA19-DCB1-434E-B2D8-22CEBDB980CD-00000.jsonl
ledger-AD1566AB-5665-45AE-A361-E3737F536BB1-00000.jsonl
ledger-DCBD5DC1-5069-4A42-89B8-3950DDFAF8A1-00000.jsonl
```

</details>

<details>
<summary>Exact aggregation query</summary>

```python
from pathlib import Path
from collections import Counter, defaultdict
import json, math
D=Path.home()/'.oko/diagnostics'
lo,hi='2026-11-30T18:53:00Z','2026-12-07T18:53:00Z'
uuid='99C3B78A-DFAD-3C6E-8215-5A0CCF96940F'
events={}; builds={}; used=set()
for mask in ('ledger-*.jsonl','events-*.jsonl'):
 for f in sorted(D.glob(mask)):
  for line in f.open():
   e=json.loads(line); c=e['context']; L=c['launchID']
   if e['event']=='captureStarted' and e['details'].get('launchKind')=='app':
    builds[L]=e['details']['build'].get('imageUUID')
   if lo<=e['timestamp']<hi:
    events[L,e['sequence']]=e; used.add(f.name)
groups=defaultdict(list)
for (L,_),e in sorted(events.items()):
 if L in builds and (i:=e['context'].get('interactionID')): groups[L,i].append(e)
def sub(a,b): return a-b if a is not None and b is not None else None
rows=[]
for (L,i),es in groups.items():
 by=defaultdict(list)
 for e in es:
  by[e['event']].append(e)
  if e['event']=='voicePhase': by['v'+e['details']['phase']].append(e)
 def t(n): return by[n][0]['elapsedMilliseconds'] if by[n] else None
 def dt(a,b): return sub(t(b),t(a))
 def details(n): return by[n][0]['details'] if by[n] else {}
 key=bool(by['shortcutPressed']); transcript=bool(by['transcriptionCompleted'])
 if not (key or transcript or by['manualStart']): continue
 summ=details('turnSummary'); s=summ.get('turn',{})
 ms=sorted(by['harnessModelCall'],key=lambda e:e['details']['modelCall']['index'])
 calls=[e['details']['modelCall'] for e in ms]
 c=calls[0] if calls and calls[0]['index']==1 else {}
 m=next((m for m in calls if 'firstTextMS' in m),{})
 def at(m,k): return m['startedAtTurnMS']+m[k] if k in m else None
 send=at(c,'sentMS'); first=at(m,'firstTextMS')
 raw=None
 if m:
  term=next(e for e in ms if e['details']['modelCall'] is m)
  raw=term['elapsedMilliseconds']-m['finishedMS']+m['firstTextMS']
 tools=s.get('tools',{}).get('total')
 typ=('Tools' if tools else 'Image only' if c['images'] else 'Plain') if c and tools is not None else 'Unknown'
 a=summ.get('agent',{}); u=c.get('tokens',{}); total=s.get('tokens',{})
 ws=c.get('socketTiming',{}); conn=c.get('connection',{}); prov=ws.get('provider',{})
 frame=min((t(n) for n in ('microphoneCaptureReady','microphoneFramesReceived') if t(n)!=None),default=None)
 r=dict(current=key and builds[L]==uuid,week=bool(transcript and summ),type=typ,
  agent=(a.get('model','?'),a.get('effort','?')),route=conn.get('transport'),reused=conn.get('reused'),
  Mic=sub(frame,t('shortcutPressed')),Listening=dt('shortcutPressed','vlistening'),
  STT=dt('shortcutReleased','transcriptionCompleted'),Prep=s.get('preparationMS'),JSON=s.get('requestBuildMS'),
  SendText=sub(first,send),Call1Text=sub(c.get('firstTextMS'),c.get('sentMS')),
  Phrase=sub(t('speechFirstPhraseReady'),raw),TTS=dt('speechFirstPhraseSendStarted','speechFirstAudio'),
  PCM=dt('shortcutReleased','speechFirstAudio'),Play=dt('shortcutReleased','playbackStarted'),
  Request=c.get('requestBytes'),Images=c.get('images'),NewImages=s.get('input',{}).get('images'),
  ImageURL=c.get('imageBytes'),JPEG=s.get('encodedImageBytes'),
  WireSum=sum(m['requestBytes'] for m in calls) if c else None,
  Calls=len(calls) if c else None,Input=u.get('input'),Cached=u.get('cachedInput'),
  Reason=u.get('reasoningOutput'),Output=u.get('output'),AllInput=total.get('input'),
  AllCached=total.get('cachedInput'),AllReason=total.get('reasoningOutput'),AllOutput=total.get('output'),
  resolutions=[(i['source'],i['width'],i['height']) for i in s.get('harness',{}).get('images',[])],
  Hold=dt('shortcutPressed','shortcutReleased'),Stop=dt('shortcutReleased','microphoneEngineStopped'),
  Drain=dt('shortcutReleased','microphoneCaptureDrained'),Flush=dt('microphoneCaptureDrained','transcriptionBufferedAudioFlushed'),
  Decode=dt('transcriptionBufferedAudioFlushed','transcriptionCompleted'),Handoff=dt('transcriptionCompleted','submissionAccepted'),
  Queue=details('queueWaitEnded').get('durationMS'),Context=dt('runStarted','contextReady'),Encode=s.get('imageEncodeMS'),
  TTSPrep=dt('synthesisStarted','speechPreparationCompleted'),TTSFull=dt('synthesisStarted','speechFirstAudio'),
  PrepLate=sub(t('speechPreparationCompleted'),t('speechFirstPhraseReady')),
  PhraseQ=dt('speechFirstPhraseReady','speechFirstPhraseSendStarted'),Player=dt('speechFirstAudio','playbackStarted'),
  Connected=c.get('connectedMS'),Send=sub(c.get('sentMS'),c.get('connectedMS')),
  Frame=sub(ws.get('firstFrameMS'),ws.get('sentMS')),Created=sub(ws.get('createdMS'),ws.get('sentMS')),
  PostCreated=sub(c.get('firstTextMS'),ws.get('createdMS')),Pre=prov.get('preInferenceMS'),Total=prov.get('totalMS'),
  Published=dt('agentWorking','agentFirstToken'),FirstIndex=m.get('index'),RawApp=dt('agentFirstToken','speechFirstPhraseReady'),
  hosted=any(m['webSearches'] for m in calls),func=any(m['functionCalls'] for m in calls),
  multi=any(m['functionCalls']>1 for m in calls),outcome=summ.get('outcome'),
  released=bool(by['shortcutReleased']),transcript=transcript,manual=bool(by['manualStart']))
 if m and m['index']>1:
  r['LaterSend']=sub(at(m,'sentMS'),send)
  r['Between']=sum(max(0,n['startedAtTurnMS']-b['startedAtTurnMS']-b['finishedMS']) for b,n in zip(calls,calls[1:]) if n['index']<=m['index'])
 if first is not None and send is not None:
  spans=[]
  for call in calls:
   for w in call.get('webSearchIntervals',[]):
    if w.get('finishedMS') is None: continue
    x=max(send,call['startedAtTurnMS']+w['startedMS'])
    y=min(first,call['startedAtTurnMS']+w['finishedMS'])
    if y>x: spans.append((x,y))
  merged=[]
  for x,y in sorted(spans):
   if merged and x<=merged[-1][1]: merged[-1][1]=max(merged[-1][1],y)
   else: merged.append([x,y])
  if merged: r['Web']=sum(y-x for x,y in merged)
 if all(r[k]!=None for k in ('Prep','JSON','Encode')): r['OtherPrep']=r['Prep']-r['JSON']-r['Encode']
 if r['Play'] and r['SendText'] is not None: r['Share']=100*r['SendText']/r['Play']
 for k in ('Web','Prep','Encode','Decode','Player'): r['minus'+k]=sub(r['Play'],r.get(k))
 rows.append(r)
def q(rs,k):
 v=sorted(r[k] for r in rs if r.get(k)!=None and (r[k]>=0 or k=='RawApp'))
 if not v: return '—'
 def pct(p):
  h=(len(v)-1)*p; j=int(h); return v[j]+(v[math.ceil(h)]-v[j])*(h-j)
 return f'{pct(.5):,.0f}/{pct(.9):,.0f} ({len(v)})'
def table(parts,keys):
 return '\n'.join(['| ms, bytes or tokens | '+' | '.join(n for n,_ in parts)+' |','|---|'+'---:|'*len(parts)]+
  ['| '+k+' | '+' | '.join(q(rs,k) for _,rs in parts)+' |' for k in keys.split()])
stage='Mic Listening STT Prep JSON SendText Call1Text Phrase TTS PCM Play'
size='Request Images NewImages JPEG ImageURL Calls WireSum Input Cached Reason Output AllInput AllCached AllReason AllOutput'
extra='Hold Stop Drain Flush Decode Handoff Queue Context Encode OtherPrep TTSPrep PhraseQ TTSFull Player Published RawApp Web LaterSend Between Share'
result={}
for cohort in ['current','week']:
 rs=[r for r in rows if r[cohort]]
 part=[('All',rs)]+[(n,[r for r in rs if r['type']==n]) for n in ('Plain','Image only','Tools','Unknown')]
 models=[(' '.join(n),[r for r in rs if r['agent']==n]) for n in sorted(set(r['agent'] for r in rs))]
 for key,cols in [('type',part),('model',models)]:
  result[cohort+key]=table(cols,stage)+'\n\n'+table(cols,size)
 pairs=[(n+' / '+ty,[r for r in a if r['type']==ty]) for n,a in models for ty in ('Image only','Tools') if any(r['type']==ty for r in a)]
 result[cohort+'cross']='\n\n'.join(table(pairs[i:i+4],stage)+'\n\n'+table(pairs[i:i+4],size) for i in range(0,len(pairs),4))
 result[cohort+'extra']=table([('All',rs)],extra)
 result[cohort+'socket']=table([('First socket call',[r for r in rs if r['route']=='socket'])],'Connected Send Frame Created PostCreated Pre Total')
 result[cohort+'alternatives']={k:(q([r for r in rs if r.get('minus'+k)!=None],'Play'),q(rs,'minus'+k)) for k in ('Web','Prep','Encode','Decode','Player')}
print(json.dumps({'tables':result,'files':sorted(used)}))

# Supplement used to audit coverage, tool counts, and the sub-second target.
from collections import Counter
for label in ('current','week'):
 rs=[r for r in rows if r[label]]
 print(label,len(rs),sum(r['released'] for r in rs),sum(r['transcript'] for r in rs))
 for k in ('outcome','FirstIndex','type','agent'): print(k,Counter(r[k] for r in rs))
 print('transport',Counter((r['route'],r['reused']) for r in rs))
 print('images',Counter(z for r in rs for z in r['resolutions']))
 print('tool types',Counter((r['hosted'],r['func']) for r in rs if r['type']=='Tools'))
 print('multiple function batch',sum(r['multi'] for r in rs))
 v=[r['Play'] for r in rs if r['Play'] is not None]
 print('minimum, under 1000 ms',min(v),sum(x<1000 for x in v))
 print('late preload, observed',sum((r['PrepLate'] or 0)>0 for r in rs),sum(r['PrepLate'] is not None for r in rs))
 print('app token after phrase',sum(r['RawApp'] is not None and r['RawApp']<0 for r in rs))
```

</details>
