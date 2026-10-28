# Experimental local speech providers

Updated October 27, 2026. The Speech picker offers **Chatterbox 4-bit**, **Kokoro BF16**, **Chatterbox Nano CPU** and ElevenLabs. All local providers remain experimental. Existing saved values are preserved; new preferences still default to Chatterbox 4-bit. Kokoro has five English preset voices (Heart/Bella/Adam American; Emma/George British), persisted separately. Nano uses its bundled default voice. Provider/voice changes stop current speech and retire the old local model. Local failure leaves the text answer available without automatic fallback.

Before provider-specific phrase planning, the shared [spoken response formatter](SPEECH_TEXT_FORMATTING.md) converts Markdown into speech text. It preserves raw panel/history text and selected provider settings. Local inference limits, cancellation, and warm-worker ownership remain with their existing owners.

## Audio and memory ownership

Automatic speech includes assistant progress commentary for voice requests; completed-answer
Speak replays only that answer. Message boundaries flush phrasing without ending the turn's
provider session. Composer requests remain silent. See [live narration](LIVE_NARRATION.md).

The app owns one `LocalSpeechRuntime`; immutable provider adapters share it, and each spoken answer leases its worker through `SpeechTextSession`. Connecting alone allocates no model or playback engine. When an accepted voice request becomes the active Codex request, the narration coordinator prepares the local model alongside Codex connection/context preparation and response generation. Queued requests, shortcut presses, silent recordings and composer requests without automatic narration do not trigger preloading. Manual playback remains lazy. Preparation launches the bundled Python worker and eagerly loads the selected cached model and voice; it sends no synthesis text or audio. If preparation has expired, first speakable text loads it again. No model download or dependency installation occurs during an interaction.

Chatterbox Turbo and Nano retain the shared bounded sentence/clause policy. It does **not** use ElevenLabs' adaptive 350 ms partial flush. Sentence boundaries are preferred; substantial clauses (at least 40 scalars, leaving at least 24 for continuation) can stream without waiting for the full reply. A punctuation-free answer can release its first forced phrase after 160 stable scalars, retaining at least 40 scalars beyond the bounded input; subsequent forced phrases retain the original 240-scalar lookahead. Complete sentences and substantial clauses still take priority, and unstable tokens stay buffered. Final-only inputs rebalance the last two pieces rather than leaving a tiny artificial tail. Stable token-prefix cleanup handles split URLs, decimal punctuation and fenced code; the existing 6,000-character turn budget remains.

Turbo and Nano model calls stay within **120 Unicode scalars including normalized punctuation**. Forced payloads reserve a scalar for continuation punctuation. Typed sentence/clause/forced-continuation/final boundaries reach the session and private worker protocol; continuation fragments use commas instead of silently acquiring full stops. The worker validates the actual upstream-normalized input too. Pathological unbroken tokens retain a scalar-bounded hard-cut fallback. This improves boundary selection; independent generation calls still do not share linguistic context or guarantee seamless prosody.

Kokoro now uses **complete-sentence delivery**, with no comma/clause/word-count flush or artificial continuation punctuation. It streams each completed sentence while later text continues arriving, and retains an unpunctuated remainder until completion. The runtime forwards each sentence intact instead of splitting it again at 120 scalars. There is still a bounded 6,000-scalar speech projection and 64 KiB command envelope; these are transport/text bounds, not a phoneme capacity claim. The Python frontend validates one complete span of **at most 510 phoneme characters** before inference, applying the normal English phoneme substitutions. Inference uses the checked phoneme entry point, avoiding the pipeline's implicit chunking/truncation. Oversized sentences stop narration with an explicit capacity warning and leave the full answer available; there is no automatic fallback or silent truncation. Very long sentences therefore remain a truthful limitation. Existing sentence detection is punctuation/abbreviation based, not a full grammar parser.

Provider adapters/configuration live under `Sources/Voice/Chatterbox`, `Sources/Voice/Kokoro`, `Sources/Voice/ChatterboxNano` and `Sources/Voice/ElevenLabs`. `Sources/Voice/Local` owns the shared runtime and process transport; `Sources/Speech/BoundedSpeechPhrasePlanner.swift` owns common bounded phrasing. Bundled Python backends mirror provider folders under `Resources/Voice` and share `local_speech_protocol.py`. Resource lookup works in both the source layout and the flattened app bundle.

Turbo retains native MLX `generate(stream=True, streaming_interval=0.5, split_pattern=None)`. Kokoro synthesizes one intact sentence and Nano one bounded phrase before returning PCM; packetizing it does not make inference native streaming. Later phrases arrive progressively, without waiting for the whole answer. Kokoro explicitly selects its architecture, casts all model parameters and its voice tensor to BF16, and retains a 256 MiB maximum MLX allocator cache. This is not a total process RAM limit. Turbo also applies that cache bound and preserves its existing between-phrase cache clearing. Nano is official CPU inference with four intra-op and one inter-op thread; no incompatible Nano MLX conversion or quantized alternative is substituted. Supported Nano expression tags already present in narration can reach the model; no tags or style instructions are injected.

Python converts finite waveform samples into 24 kHz mono PCM16, in packets of at most 2,400 samples. Each packet waits for an acknowledgement after the native player accepts it. The existing 24-second playback queue therefore applies backpressure all the way to synthesis. There is one inference at a time, no whole-answer audio accumulation, and no WAV/text files. Dependency/progress stderr is drained without persistence; stdout carries only bounded protocol frames. Content is not logged.

On natural **playback drain**, the session returns the worker warm and starts a **60-second idle timer**. The next speakable phrase cancels that timer and reuses the model. Preparation also starts a 60-second idle deadline once the model is ready (or refreshes it when reusing a warm model). Waiting for Codex therefore cannot pin weights indefinitely: expiry unloads the worker while preserving the waiting speech session; later text can cold-load it. Preparation and synthesis run serially on the same session, so buffered answer text joins the prepared worker without a second launch or competing protocol reads. A final answer with no speakable content cancels and unloads any prepared model. Cancelled/failed sessions do not retain a new model. Shortcut interruption, Stop speech, provider changes, Reset, sleep/reset and Quit terminate the worker. Interruption after synthesis but before playback drain also terminates it. Hiding/expanding conversation content does not cancel speech.

Stop first invalidates the session and stops native playback; child cleanup never blocks MainActor. The owner sends SIGTERM, escalates to SIGKILL after one second if necessary, and waits for Foundation's termination callback plus pipe cleanup. Replacement launch waits for retirement, so two model workers cannot overlap. Every suspension checks the lease/cancellation before accepting audio or acknowledging a packet. A parent-death watcher exits the Python worker if Companion crashes. Quit joins outstanding cleanup. Process exit releases process-owned allocations; macOS file/driver caches can remain reclaimable.

Turbo worker reads retain their 30-second load and 15-second packet-progress bounds. Kokoro/Nano use separate 60-second model-loading and 30-second packet-progress bounds. Local providers disable the coordinator's remote 12-second first-audio watchdog so queued text cannot time out while weights are preparing; the worker owns those deadlines. ElevenLabs retains its existing 12-second watchdog, and the shared synthesis-stall watchdog remains. These are failure guards, not performance targets. Worker lifecycle/model-ready/reaped events use a connection identity in ordinary speech metadata; no user text, PCM or stderr is included.

First-phrase readiness, preload completion, first-send start, local inference dispatch and first validated packet now have once-per-turn diagnostic milestones. Playback/interaction and local request/worker UUIDs correlate the stages without capturing content. Dispatch-to-packet still combines frontend, inference and pipe work; player start is not measured first audible sound. The [26 October controlled comparison](evidence/tts-startup-2026-10-26/README.md) isolates the shorter initial lookahead: warm Kokoro first PCM fell from 3.436 to 2.401 seconds for a synthetic long unpunctuated passage, while the sentence case was essentially unchanged. This is not a replay of actual Codex timing or signed listening acceptance.

## Development prerequisites

Apple Silicon is required for the MLX providers. Python/model provisioning is explicit development setup, separate from inference and app launch. The Swift deployment target remains macOS 14.

Run `python3 scripts/voice/setup.py all` (or `kokoro` / `nano`) with `uv` installed. It provisions pinned Python 3.11.15 environments and pinned model snapshots under `~/Library/Application Support/Companion/Speech/{kokoro,nano}/{python,model}`. Dependency pins are in `scripts/voice/*-requirements.txt`; the installation records its model revision. It does not start or replace Companion. It is not a distribution/onboarding solution, and should not update a runtime while that provider is in use.

- Kokoro: `mlx-audio==0.5.9`, model `mlx-community/Kokoro-82M-bf16` revision `a71e4d38b236d968966a2002c4c895dbd12b1c3c`. The published weights are FP32 despite the repository name; the worker explicitly converts model/voice tensors to BF16 and verifies the model parameter dtypes. It accepts only the five installed English presets. Runtime/model path overrides: `COMPANION_KOKORO_PYTHON`, `COMPANION_KOKORO_MODEL`.
- Nano: official Chatterbox code commit `5de7a54aa4e5e2baadb0182dde554908b48b85c2` (`chatterbox-tts==0.1.7`, Torch 2.6.0), model `ResembleAI/chatterbox-nano` revision `71ccd1d0081b430592cea481f4307e764e07bc64`. Runtime/model overrides: `COMPANION_NANO_PYTHON`, `COMPANION_NANO_MODEL`.
- Existing Turbo setup is preserved: Python.org `/Library/Frameworks/Python.framework/Versions/3.14/bin/python3`, MLX Audio 0.5.9, cached `mlx-community/chatterbox-turbo-4bit` revision `c63817725071d7b5269c7b558772d6e8cbf59cec`. Existing overrides: `COMPANION_TTS_PYTHON`, `COMPANION_CHATTERBOX_MODEL`.

Workers enforce offline Hugging Face/Transformers operation. Missing/incompatible assets produce a selected-local-runtime error, never a microphone-permission error or another provider call. Stable Application Support paths replace audition `/tmp` paths for Kokoro/Nano. Production runtime packaging, installation recovery and onboarding remain deferred.

## Historical measurement evidence and validation

Before integration, three fresh-process tests with cached weights measured imports/startup 0.16–0.27 seconds, eager model/voice/tokenizer loading 0.96–1.88 seconds, launch-to-first-PCM 1.41–3.04 seconds, and already-loaded first PCM 0.27–0.28 seconds. These are generated samples, not audible latency, and not reboot-cold disk/Metal caches.

A single 69-word whole-input streaming test generated 24.1 seconds of audio in 35.6 seconds, with an 8.35 GB macOS peak footprint. Externally dividing that input into five 64–104-character phrases generated 22.2 seconds in 15.0 seconds, with a 3.83 GB peak footprint. Output duration differed; these are indicative individual tests, not statistical throughput/quality guarantees. Short-run resident memory was about 1.05–1.16 GB while the macOS peak footprint was about 2.84 GB. RSS, MLX allocations and footprint describe different accounting domains and must not be added. This implementation chooses the short-phrase path; it does not promise a fixed RAM ceiling.

Deterministic subprocess tests run through:

```sh
scripts/test-integration.sh automated
```

They cover preparation without synthesis, idle expiry before text, cancellation/shutdown during preparation, buffered-text cancellation and replacement, empty input, phrase bounds, ordered PCM/acknowledgement backpressure, warm reuse, cancellation during loading/packet delivery, stale idle timers, malformed/oversized frames, wrong request identity, dependency failure, process exit, stalled/termination-resistant workers, stderr flooding, natural completion versus interruption, shutdown and reaping. Idle tests inject a controlled deadline rather than relying on a 60-second wall-clock assertion.

Explicit real cached-model verification (audio discarded; no microphone, speakers or paid provider):

```sh
scripts/test-integration.sh local-speech
```

The opt-in check exercises real Python/MLX through the Swift adapter, first PCM, same-process reuse, actual idle retirement with a shortened test timer, and cancellation during real streamed audio. Signed-app audible quality, output-device/Bluetooth behavior, rapid shortcut interactions and actual 60-second idle memory recovery require separate live acceptance. No running app is replaced by these test commands.

### Verified implementation checks

The automated integration suite passed **212 tests**, including 11 local-worker fixture tests. An initial run failed the existing native-panel positioning assertion by one pixel; the complete rerun passed without changing panel code. Two real cached-model Swift/Python smoke runs passed: first PCM 2.98–3.31 seconds cold and 0.29–0.58 seconds warm, with warm-worker reuse, timed retirement and cancellation. Those individual smoke timings include subprocess/IPC overhead and are not a controlled latency benchmark. Final focused component tests passed (26); unsigned Release compilation passed. Python syntax, shell syntax and diff-whitespace checks passed. Signed playback/hardware acceptance remains pending; the running app was not installed or relaunched.

### Preload increment verification

Active-request preloading passed the automated integration suite (219 tests), including six new deterministic preparation/coordinator cases. The real cached-model smoke test also passed with explicit preparation before synthesis, zero PCM during preparation, same-worker reuse, timed retirement and interruption cleanup. No worker remained after the check. These checks do not measure end-to-end Codex-to-audible latency; signed-app acceptance remains pending and no running app was replaced.

User acceptance update (October 15, 2026): the user reports that TTS is working. This confirms basic playback in their test; route/build details and exhaustive Bluetooth, cancellation, latency and idle-memory cases were not specified. Retain those targeted acceptance checks.

### Continuity increment — 20 October 2026

The earlier generic partial-flush behavior is superseded by bounded clause planning above. Real cached-model preparation/streaming/reuse/idle/cancellation smoke passed with the renamed bundled worker and normalized-input validation. Four Python worker protocol tests passed. Fixed synthetic-text before/after samples were generated offline with identical model/voice/settings and seed; the shorter case changes two independently finalized fragments into one bounded sentence. Samples concatenate generated PCM, without simulating native playback gaps, and are not a blinded quality study. Longer sentences still require forced boundaries and listening validation. Full signed-app audible/Bluetooth acceptance and pressure-correlated memory work remain open. The running app has not been replaced.

Details and sample locations: [L01_SPEECH_DIAGNOSIS.md](L01_SPEECH_DIAGNOSIS.md).

Final verification for this increment: **277 automated Swift integration tests and four Python worker tests passed**; focused speech baseline checks passed (46 tests), the real-model lifecycle smoke passed, and unsigned Release built successfully. The final integration run includes streamed list cleanup retaining word separators, quoted endings, Unicode limits and the prior lifecycle coverage. Logs are `/private/tmp/companion-continuity-integration-verified.log`, `/private/tmp/companion-continuity-real-model.log` and `/private/tmp/companion-continuity-release-verified.log`. No benchmark or test worker remained after the process check. Phrase plans, sample metadata and an opt-in renderer are in [evidence/tts-continuity-2026-10-20](evidence/tts-continuity-2026-10-20/).

The unchanged input cap is not a claim of unchanged peak RAM: fuller phrases can cost more than prematurely flushed fragments within the same bound. Resource optimization remains subsequent work. Listening feedback and installed-app acceptance remain pending; this source was not installed or relaunched.

Listening update: the user reported no clear difference in the short fixed-text A/B trial. A longer passage pair was provided for comparison without raising the inference cap. Audible improvement is not yet established.

Further listener feedback: the longer A/B passage also had no clear improvement and both versions remained problematic. Naturalness acceptance is not met. A same-text non-streaming comparison was prepared to investigate MLX streaming versus model/voice quality, without changing production mode or raising the inference cap.

## Provider benchmark and integration — 20 October 2026

The [20 October MLX benchmark](evidence/tts-mlx-2026-10-20/README.md) compares Kokoro CPU, MLX FP32, explicit BF16 and mixed 4-bit, Nano CPU, and this Turbo checkpoint in batch/native-streaming modes. It retains pinned environments/revisions, 120-scalar actual-planner fixtures, memory/pressure timelines and listening samples. Nano MLX failed architecture compatibility preflight; no model substitution or custom port was attempted. The benchmark itself changed no app behavior. The user subsequently reported no clear BF16/4-bit quality difference and authorized integration with BF16. Kokoro BF16 and Nano CPU are now implemented as explicit providers; mixed 4-bit Kokoro and Pocket are excluded. This feedback does not establish artifact-free audio. Signed-app listening remains pending.

An uncapped Kokoro MLX experiment demonstrated excessive allocator-cache retention and critical system pressure. An explicit 256 MiB MLX cache limit kept sampled pressure normal in the repeated suite. The shared MLX worker policy now applies the measured cache bound. This does not establish RAM as the cause of the earlier audible pauses or claim production memory optimization is complete. See the benchmark for separate physical-footprint/RSS/allocator measurements and their limits.

### Integrated-provider verification

The final automated suite passed **283 Swift integration tests and nine Python worker tests**. Five benchmark-helper tests also passed; the actual Swift planner exporter preserved the previously measured phrase fixtures byte-for-byte after its move to shared speech code. Unsigned Release built successfully.

The opt-in file-only `local-providers` test passed all five Kokoro presets, Nano, switching back to Kokoro, timed idle unload and cancellation after the first packet. It used one shared runtime and discarded PCM. The separate existing Turbo real-model test passed preparation, warm reuse, streaming, idle unload and cancellation. The real timer was shortened to one second in these model tests; fixture tests assert the production 30-second interval. Actual signed-app idle memory recovery remains a separate acceptance check.

The initial installed-path smoke failed because the published Kokoro configuration lacks its architecture field and MLX inferred architecture from the neutral directory name `model`. Explicit `model_type="kokoro"` and `model_name_parts=["kokoro"]` fixed this demonstrated cause; the successful smoke used the same normal installation path. A separate guard verifies the installed pinned English frontend before Misaki can attempt its automatic download path; missing assets fail locally.

Logs: `/private/tmp/companion-providers-integration-final.log`, `/private/tmp/companion-providers-live.log`, `/private/tmp/companion-providers-turbo-live.log`, `/private/tmp/companion-providers-release.log`. Pinned development runtimes were provisioned under Application Support. No signed app was installed/relaunched and no audio hardware was used. Listen in the signed build before treating naturalness, device changes or end-to-end latency as accepted.

## Kokoro sentence integrity — 27 October 2026

The reported Firecrawl paragraph now produces three intact sentences for character-streamed, single-split and final-only inputs. In particular, “developer and research indexes” is no longer separated and no comma is invented after “and”. The model, voice, BF16 precision, 256 MiB cache bound, serialized worker, backpressure and one-minute idle retirement are unchanged. This supersedes Kokoro's historical 120-scalar clause policy; Turbo/Nano retain it. Raw A/B output, plans, measured memory/timing, verification and explicit limits: [sentence evidence](evidence/kokoro-sentences-2026-10-27/README.md). No signed app was installed or relaunched for this increment.
