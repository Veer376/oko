# Bluetooth microphone formats and idle audio restoration

Scope: the user's built-in-versus-earbuds test, native tap failures and movie audio remaining degraded after shortcut release. Research and diagnosis only; no production changes, app restart or device-setting changes were made during this investigation.

## What Hz means here

Hz is samples per second in the PCM stream, rather than the pitch of a voice or a network timeout. 48,000 Hz is 48,000 samples per channel per second. Sample rate, sample precision (for example 16-bit), channel count and Bluetooth codec are separate properties.

| Boundary | Values observed locally | Meaning |
| --- | --- | --- |
| Built-in microphone and output | 48,000 Hz; input mono | Stable capture format during the user's built-in tests. |
| Bluetooth listening route | Output 44,100 Hz in earlier inventory/logs | Higher-quality listening mode. This is not a promise that every headset always uses this rate. |
| Bluetooth microphone route | Input/output 16,000 Hz; mono in relevant snapshots | Lower-bandwidth bidirectional voice mode on this setup. Other devices/codecs can expose other formats. |
| Gemini audio stream | 16,000 Hz mono PCM | Our chosen network format, produced by `AVAudioConverter` after hardware capture. It must not be imposed directly on arbitrary microphone hardware. |

Apple documents a change between higher-quality listening and simultaneous microphone/listening modes, including reduced playback quality and volume while the Bluetooth microphone is used. This explains why movie audio can sound different during a hold. [Apple Support](https://support.apple.com/en-gb/102217).

The Bluetooth HFP mSBC specification defines a 16 kHz mono configuration; this explains a common voice-mode rate, but the PCM rate alone does not prove which codec these earbuds negotiated. [Bluetooth SIG, HFP changes specification, section 6.7.4](https://docs.bluetooth.com/download/hfp_v1-10_showing_changes_since_hfp_v1-9/?tmstv=1765934392).

## Why our tap fails

There are two relevant formats on the microphone input node: its hardware/input scope and its client/output scope, from which the tap captures. Apple specifies that, for hardware capture, the input node does not perform format conversion between these scopes; their formats must agree. Conversion to the provider's format belongs downstream. [AVAudioInputNode](https://developer.apple.com/documentation/avfaudio/avaudioinputnode).

When input **or output** hardware changes sample rate or channel count, the engine may stop and uninitialize. Apple explicitly says nodes retain their previous connection formats and the application must repair connections when formats change. Keeping the engine object is therefore not sufficient to keep its formats valid. [Configuration-change contract](https://developer.apple.com/documentation/avfaudio/avaudioengineconfigurationchangenotification).

Confirmed failures from our signed app:

| Incident, IST | Hardware-side format | Format supplied to tap | Evidence |
| --- | --- | --- | --- |
| Oct 11, 23:49:26 | 44,100 Hz | 16,000 Hz | Unified log explicitly reports mismatch and native tap exception; app later exits with SIGSEGV. |
| Oct 11, 23:57:23, after built-in tests and reconnect | 16,000 Hz | 48,000 Hz | Explicit mismatch and `Failed to create tap due to format mismatch`, through `NativeMicrophoneAudioEngine.installTap`. Capture trace ends at engine startup. |

The reverse mismatch after reconnection independently confirms stale configuration. Built-in tests showed matching 48 kHz formats and delivered samples, consistent with the user's smoother experience. The reconnect trace contains a shortcut press; it does not prove that merely connecting the earbuds, without any press, invoked tap installation. The exact mechanism of the immovable pill is not established: a native exception interrupted startup, and Xcode-attached processes were observed, but a debugger-paused stack was not captured for that incident.

Current source reads `inputNode.outputFormat(forBus: 0)` as `inputFormat` and passes it straight to `installTap`. The hardware-side format can differ. Configuration observation is removed during stop, and a retained idle graph can carry formats from a prior device into the next capture. A MainActor guard does not freeze Core Audio's asynchronous hardware reconfiguration.

The legacy tap API raises an Objective-C exception in these observed failures; Swift `catch` around the later `engine.start()` does not handle it. The installed macOS 27 SDK provides `installAudioTap(onBus:bufferSize:format:tapProvider:) throws`, with read-only Sendable buffers. Its availability and throwing signature were verified in the SDK interface and official documentation. This provides an error-reporting boundary for the current OS; the app still targets macOS 14, so an older-OS path requires a deliberate compatibility decision. [Throwing tap API](https://developer.apple.com/documentation/avfaudio/avaudionode/installaudiotap(onbus:buffersize:format:tapprovider:)).

Simply changing to 16 kHz everywhere, passing `nil`, or calling `reset()` is not a demonstrated solution. `nil` does not establish that a cached format has been reconciled, and Apple describes `reset()` as resetting node state such as reverb tails rather than guaranteeing a route/format rebuild. [Tap formats](https://developer.apple.com/documentation/avfaudio/avaudionode/installtap(onbus:buffersize:format:block:)), [reset](https://developer.apple.com/documentation/avfaudio/avaudioengine/reset()).

## Why movie audio may remain degraded

The latest Bluetooth interaction `857E299E` recorded:

- Oct 12, 00:00:02.092: Core Audio registers this app's Bluetooth format request `0→1`.
- 00:00:04.617: shortcut released.
- 00:00:04.668: microphone engine stopped; snapshot says not running, tap removed.
- 00:00:09.679: Gemini final-result timeout. This belongs to task 1; capture delivered 32,000 converted samples.
- 00:00:46.626: Core Audio clears the Bluetooth format request `1→0`, near the user's reported app kill, about 42 seconds after release.

Core Audio also records HFP reconfiguration at 00:00:06 and 00:00:40 with 16 kHz mono configuration, supporting persistence of the voice route beyond the recorded stop. Those events may involve other clients, so they are corroboration rather than exclusive attribution to our app.

The user's movie audio returning to normal after killing the app, together with this request timeline, strongly supports incomplete release of Bluetooth voice-mode configuration. It does not prove that PCM recording continued: the recorder's engine was stopped. The exact native object/request retaining this configuration remains unverified.

Apple states `stop()` stops hardware and releases resources allocated by `prepare()`. Thus we must inspect actual native resource/route state rather than assume either that a retained object always keeps hardware active or that `isRunning == false` proves the listening profile is restored. Our hardware boundary retains the engine and input node; even diagnostic getters touch that input node. Whether retaining or re-accessing it sustains the Bluetooth request needs targeted signed-app evidence. [AVAudioEngine.stop](https://developer.apple.com/documentation/avfaudio/avaudioengine/stop()).

This differs from ordinary volume ducking, which lowers other audio without necessarily changing the Bluetooth format. Source inspection found no explicit voice-processing enablement or ducking configuration in this app. HFP persistence is the stronger explanation for the reported quality change, but persistent lowering on the built-in route has not been reproduced. [Apple ducking API](https://developer.apple.com/documentation/avfaudio/avaudioinputnode/voiceprocessingotheraudioduckingconfiguration).

## Correction and acceptance plan

The selected implementation direction and comparison of released WhisperKit, TypeWhisper and AudioKit code are in [MICROPHONE_REFERENCE_COMPARISON.md](../voice/MICROPHONE_REFERENCE_COMPARISON.md). It supersedes keeping one native engine for the recorder's whole lifetime: control ownership can persist while native I/O is recording-scoped, format-reconciled and explicitly released.

1. Treat hardware format and client/tap format independently. On press, reconcile the graph against the actual input route; invalidate stale formats after idle device changes and microphone/listening transitions. Use hardware-rate capture and resample downstream.
2. Handle tap installation failure as a recoverable, session-guarded startup result. On the current OS, use the throwing API. Recheck cancellation after any route-settling wait; bounded startup recovery must not splice an already-started utterance or thrash the Bluetooth profile.
3. Establish an explicit idle release boundary for native capture resources and Bluetooth configuration. Stop/remove the tap synchronously on release, preserve buffered PCM for finalization, and dispose/rebuild native I/O outside notification callbacks if native evidence shows it is necessary. Stable controller ownership does not require keeping every hardware object forever. Avoid diagnostics that reopen idle I/O.
4. Cancel extremely brief, no-frame holds neutrally. Keep real device/format/startup errors observable.
5. Add tests for independent hardware/client rates in both mismatch directions, route changes while idle, route changes during startup, tap errors, and release/repress ordering. Fake engine success alone cannot prove Bluetooth cleanup.
6. Verify the signed app with built-in input/output, earbuds input/output, and built-in input plus earbuds output. With a movie playing, record whether the physical microphone indicator, Core Audio format request and output quality/rate return to idle after normal release, fast release, cancellation, startup failure and provider timeout. Reconnect/disconnect between holds. Establish restoration timing from measurements rather than an arbitrary delay.

The public Clicky manager also uses a retained engine and reads the input node's output format. That snippet is not evidence that its Bluetooth transitions are correct. Our earlier comparison identified a useful ownership pattern, but copying that pattern without validating format reconciliation and idle release was insufficient. [Public OpenClicky manager](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/cursor-buddy/BuddyDictationManager.swift).

As an optional temporary setup, using the built-in microphone with earbuds as output avoids opening the earbuds microphone. It does not repair our route handling and should not be forced as an application-wide setting. No system settings were changed during this research.
