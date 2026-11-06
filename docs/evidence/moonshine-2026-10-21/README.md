# Moonshine native integration observations — 21 October 2026

`manifest.json` pins the SDK release/binary, model and synthetic source fixture. `model-installation.json` contains hashes, not model weights. `adapter-observations.log` and `adapter-final-observations.log` retain only numeric observations from two actual Swift adapter file-only trials. `isolated-snapshot-observations.log` adds the final STT-only commit snapshot trial, including explicit SDK logging-off options. The later trial added strict final-line and model-receipt validation; both passed. No microphone, screen capture, playback, user transcript or cloud request was used. Timings are accelerated file-feeding measurements and discrete memory snapshots, not signed-app latency, peak memory or recognition-quality acceptance.

The adapter test passed live text before finalization, three repeated recordings, expected fixture words, zero-audio no-speech, one-second test idle release and explicit shutdown. Production idle is 30 seconds and is checked by deterministic tests. Physical footprint remained high after native handle release.

`native-memory-probe.cpp` and its raw `.log` reproduce retention in a fresh process using only the exact release C library. It creates/frees eight streams, then frees the model. Observed footprint plateaued after initial streams (~1.51 GB), with ~1.49 GB still attributed after model release and a two-second wait. `malloc_zone_pressure_relief` was a diagnostic-only final observation, returned zero and is **not** called by Companion. The SDK/library boundary reproduces retention; the precise allocation owner remains unresolved. Neither ARC cleanup nor this finite plateau establishes production memory safety.

Reproduce with the pinned XCFramework's `macos-arm64_x86_64/Headers` and `libmoonshine.a`:

```sh
clang++ -std=c++17 native-memory-probe.cpp -I "$SDK_HEADERS" "$SDK_LIBRARY" \
  -framework Accelerate -framework Foundation -o /tmp/moonshine-memory-probe
/tmp/moonshine-memory-probe "$MODEL_DIRECTORY" "$CANONICAL_PCM16_WAV"
```

Fixture preparation: read the first 12 seconds of the committed Kokoro BF16 plain paragraph WAV, resample 24 kHz → 16 kHz using SciPy `resample_poly(2, 3)`, clip and encode little-endian PCM16. The manifest records its SHA256. Logs from the hosted harness before fixture conversion completed are invalid and excluded. Raw test results remain in `/private/tmp/companion-moonshine-live.log` and the isolated native probe log; committed observations are sufficient to retain the measured limitations without private host chatter.
