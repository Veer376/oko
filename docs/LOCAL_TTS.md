# Experimental local speech — Chatterbox Turbo 4-bit

Implemented October 15, 2026. This is a development experiment behind the existing speech interface, with an explicit Speech provider picker in the menu. New preferences default to **Chatterbox 4-bit · experimental**; ElevenLabs remains selectable. The choice persists. Local failure keeps the text answer available and never silently calls ElevenLabs.

## Audio and memory ownership

The app owns one `LocalSpeechProvider`; each spoken answer leases its worker through `SpeechTextSession`. Connecting alone allocates no model or playback engine. When an accepted voice request becomes the active Codex request, the narration coordinator prepares the local model alongside Codex connection/context preparation and response generation. Queued requests, shortcut presses, silent recordings and composer requests without automatic narration do not trigger preloading. Manual playback remains lazy. Preparation launches the bundled Python worker and eagerly loads the cached 4-bit model and bundled default voice; it sends no synthesis text or audio. If preparation has expired, first speakable text loads it again. No model download or dependency installation occurs during an interaction.

The existing segmenter handles streamed text and Markdown. The local adapter adds a hard **120 Unicode-scalar limit per inference phrase**, including final-only/manual playback and long unbroken tokens. This matters because the shared segmenter has only a soft limit and can emit an entire long sentence. Native MLX `generate(stream=True, streaming_interval=0.5, split_pattern=None)` streams audio within each phrase. The interval represents generated audio, not a latency guarantee. Voice cloning, custom voice UI and automatically inserted expression tags are outside this experiment.

Python converts finite waveform samples into 24 kHz mono PCM16, in packets of at most 2,400 samples. Each packet waits for an acknowledgement after the native player accepts it. The existing 24-second playback queue therefore applies backpressure all the way to synthesis. There is one inference at a time, no whole-answer audio accumulation, and no WAV/text files. Dependency/progress stderr is drained without persistence; stdout carries only bounded protocol frames. Content is not logged.

On natural **playback drain**, the session returns the worker warm and starts a **30-second idle timer**. The next speakable phrase cancels that timer and reuses the model. Preparation also starts a 30-second idle deadline once the model is ready (or refreshes it when reusing a warm model). Waiting for Codex therefore cannot pin weights indefinitely: expiry unloads the worker while preserving the waiting speech session; later text can cold-load it. Preparation and synthesis run serially on the same session, so buffered answer text joins the prepared worker without a second launch or competing protocol reads. An empty/code-only final answer cancels and unloads any prepared model. Cancelled/failed sessions do not retain a new model. Shortcut interruption, Stop speech, provider changes, Reset, sleep/reset and Quit terminate the worker. Interruption after synthesis but before playback drain also terminates it. Hiding/expanding conversation content does not cancel speech.

Stop first invalidates the session and stops native playback; child cleanup never blocks MainActor. The owner sends SIGTERM, escalates to SIGKILL after one second if necessary, and waits for Foundation's termination callback plus pipe cleanup. Replacement launch waits for retirement, so two model workers cannot overlap. Every suspension checks the lease/cancellation before accepting audio or acknowledging a packet. A parent-death watcher exits the Python worker if Companion crashes. Quit joins outstanding cleanup. Process exit releases process-owned allocations; macOS file/driver caches can remain reclaimable.

Local worker reads have a 30-second load bound and 15-second packet-progress bound. The existing speech coordinator also retains its 12-second first-audio watchdog and synthesis-stall watchdog. These are failure guards, not performance targets. Worker lifecycle/model-ready/reaped events use a connection identity in ordinary speech metadata; no user text, PCM or stderr is included.

## Development prerequisites

The tested setup is Apple M5, 16 GiB RAM, Python.org Python 3.14 and `mlx-audio==0.5.9`. The worker rejects a different mlx-audio version, a non-Turbo/non-4-bit model, missing default voice/tokenizer, or a non-24-kHz result. The Swift app's deployment target remains unchanged; the local MLX experiment additionally requires a compatible Apple Silicon/MLX Python installation.

Default executable: `/Library/Frameworks/Python.framework/Versions/3.14/bin/python3`.

Default cached model: `~/.cache/huggingface/hub/models--mlx-community--chatterbox-turbo-4bit/snapshots/c63817725071d7b5269c7b558772d6e8cbf59cec`.

Development launch-environment overrides are `COMPANION_TTS_PYTHON` and `COMPANION_CHATTERBOX_MODEL` (absolute paths). They are not credential settings and are not a distribution mechanism. The worker enforces offline Hugging Face/Transformers operation. Packaging Python, downloading models and supporting other runtime versions are deferred.

## Measurement evidence and validation

Before integration, three fresh-process tests with cached weights measured imports/startup 0.16–0.27 seconds, eager model/voice/tokenizer loading 0.96–1.88 seconds, launch-to-first-PCM 1.41–3.04 seconds, and already-loaded first PCM 0.27–0.28 seconds. These are generated samples, not audible latency, and not reboot-cold disk/Metal caches.

A single 69-word whole-input streaming test generated 24.1 seconds of audio in 35.6 seconds, with an 8.35 GB macOS peak footprint. Externally dividing that input into five 64–104-character phrases generated 22.2 seconds in 15.0 seconds, with a 3.83 GB peak footprint. Output duration differed; these are indicative individual tests, not statistical throughput/quality guarantees. Short-run resident memory was about 1.05–1.16 GB while the macOS peak footprint was about 2.84 GB. RSS, MLX allocations and footprint describe different accounting domains and must not be added. This implementation chooses the short-phrase path; it does not promise a fixed RAM ceiling.

Deterministic subprocess tests run through:

```sh
scripts/test-integration.sh automated
```

They cover preparation without synthesis, idle expiry before text, cancellation/shutdown during preparation, buffered-text cancellation and replacement, empty input, phrase bounds, ordered PCM/acknowledgement backpressure, warm reuse, cancellation during loading/packet delivery, stale idle timers, malformed/oversized frames, wrong request identity, dependency failure, process exit, stalled/termination-resistant workers, stderr flooding, natural completion versus interruption, shutdown and reaping. Idle tests inject a controlled deadline rather than relying on a 30-second wall-clock assertion.

Explicit real cached-model verification (audio discarded; no microphone, speakers or paid provider):

```sh
scripts/test-integration.sh local-speech
```

The opt-in check exercises real Python/MLX through the Swift adapter, first PCM, same-process reuse, actual idle retirement with a shortened test timer, and cancellation during real streamed audio. Signed-app audible quality, output-device/Bluetooth behavior, rapid shortcut interactions and actual 30-second idle memory recovery require separate live acceptance. No running app is replaced by these test commands.

### Verified implementation checks

The automated integration suite passed **212 tests**, including 11 local-worker fixture tests. An initial run failed the existing native-panel positioning assertion by one pixel; the complete rerun passed without changing panel code. Two real cached-model Swift/Python smoke runs passed: first PCM 2.98–3.31 seconds cold and 0.29–0.58 seconds warm, with warm-worker reuse, timed retirement and cancellation. Those individual smoke timings include subprocess/IPC overhead and are not a controlled latency benchmark. Final focused component tests passed (26); unsigned Release compilation passed. Python syntax, shell syntax and diff-whitespace checks passed. Signed playback/hardware acceptance remains pending; the running app was not installed or relaunched.

### Preload increment verification

Active-request preloading passed the automated integration suite (219 tests), including six new deterministic preparation/coordinator cases. The real cached-model smoke test also passed with explicit preparation before synthesis, zero PCM during preparation, same-worker reuse, timed retirement and interruption cleanup. No worker remained after the check. These checks do not measure end-to-end Codex-to-audible latency; signed-app acceptance remains pending and no running app was replaced.

User acceptance update (October 15, 2026): the user reports that TTS is working. This confirms basic playback in their test; route/build details and exhaustive Bluetooth, cancellation, latency and idle-memory cases were not specified. Retain those targeted acceptance checks.
