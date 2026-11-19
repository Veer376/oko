# Native microphone implementation decision

Research date: 2026-10-12. This comparison inspected public Swift implementations at pinned revisions, including released versions where available. The research was read-only; the user subsequently authorized implementation. The correction and verification are described below.

## Decision

Use a recording-scoped native engine, capture at a valid hardware format, and release native input independently of transcription finalization. Keep our existing session ownership, worker conversion and Gemini streaming path. Add bounded, cancellable route readiness and a safe tap-error boundary. This is a small capture correction, not adoption of a new audio framework or STT provider.

The earlier choice to retain one engine for the recorder's entire lifetime was insufficient. Avoiding restart on every configuration notification was useful, but keeping a stale graph between unrelated routes caused confirmed tap mismatches. A stopped engine also did not establish that our app's Bluetooth voice-mode request had been released.

## What the public implementations actually do

| Reference | Verified behavior | Implication for this app |
| --- | --- | --- |
| [OpenClicky, e9eb06a](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/cursor-buddy/BuddyDictationManager.swift) | Retains its engine; obtains the tap format from the input node's output format; stops/removes the tap. Blocks new starts during finalization. | Useful ordinary ownership/cancellation reference. It does not supply evidence that our Bluetooth mismatch or idle restoration failures are handled. Commercial HeyClicky's current private implementation is not available for comparison. |
| [Argmax WhisperKit, v1.1.1, 1bbc57c](https://github.com/argmaxinc/argmax-oss-swift/blob/1bbc57cb7fe6410248a685b1c5a3c6d56adc2ed4/Sources/WhisperKit/Core/Audio/AudioProcessor.swift#L1007) | `setupEngine` creates a fresh engine and derives capture rate from hardware input, then converts downstream to 16 kHz. `stopRecording` removes taps, disconnects input, stops/resets and clears its engine reference. | Best simple baseline for recording-scoped native ownership and hardware-rate capture. Its legacy tap API alone does not close the asynchronous format-change/exception race we observed. |
| [TypeWhisper, v1.7.1, 2137334](https://github.com/TypeWhisper/typewhisper-mac/blob/2137334f7f70a92f154b4f6e2ecfa737c9da7f3f/TypeWhisper/Services/AudioRecordingService.swift#L1950) | Settles/rechecks input formats; guards legacy tap installation with an Objective-C exception bridge; waits for initial Bluetooth input readiness; coordinates recovery by generation. Stop supports `.keepPrepared` and `.release`. Teardown retains stopped engines temporarily for native callbacks. | Use the readiness, cancellation and error-boundary principles. Keeping Bluetooth prepared is an explicit latency policy, not the required default for our app. Do not transplant its prewarming, system-default input switching or arbitrary retention timings. |
| [AudioKit, 5.7.2, 97a35fe](https://github.com/AudioKit/AudioKit/blob/97a35fe04cd8e3d13b8744e1216b8673f825bef6/Sources/AudioKit/Internals/Engine/AudioEngine.swift#L165) | Provides graph disconnection/reconnection through `rebuildGraph`; ordinary `stop` stops the retained engine. | Established graph-management reference, but not a turnkey push-to-talk/Bluetooth idle-release policy. Adding AudioKit would not itself repair our lifecycle. |

The closest complete product reference is TypeWhisper. Its [dictation caller](https://github.com/TypeWhisper/typewhisper-mac/blob/2137334f7f70a92f154b4f6e2ecfa737c9da7f3f/TypeWhisper/ViewModels/DictationViewModel.swift#L1268) chooses release when Bluetooth input is used and the interaction is restoring system audio; otherwise it can keep input prepared. This directly exposes the tradeoff between faster subsequent capture and releasing the voice route. Its implementation also restores its own playback/ducking side effects. We have not enabled those same side effects in our app, so that code is not evidence that ours needs volume-setting changes.

These are source-backed design references, not evidence that any library has passed tests with the user's realme Buds Air 5 Pro. FluidAudio's examined `AudioStream` manages PCM chunks rather than owning microphone hardware, so it was excluded from the native capture decision. Popularity alone was not used as a correctness guarantee.

## Why this matches the observed failures

See [Bluetooth evidence](../research/BLUETOOTH_AUDIO_RESEARCH.md) for timestamps and confidence limits:

- **Startup failure:** hardware 44.1 kHz/client tap 16 kHz, then hardware 16 kHz/client tap 48 kHz after reconnect. Native logs explicitly identify mismatched tap formats. Current `NativeMicrophoneAudioEngine.inputFormat` uses the cached client/output format; its engine survives idle route changes.
- **Playback staying degraded:** our app's Bluetooth voice-mode request remained registered after engine stop and cleared near app termination. This strongly supports incomplete native release; the exact retaining native object remains unverified. It does not prove that recording continued after release.
- **Red messages on tiny taps:** some releases occurred before any PCM frames. A cancelled startup is different from a broken microphone; it should end neutrally. Real device/format failures must still be reported.
- **Gemini timeout:** the movie interaction delivered PCM before timing out. Capture cleanup must complete on release, regardless of what the provider does next. Gemini finalization and false speech submissions remain [task 1](../../../notes.md).

Bluetooth listening and microphone modes have different quality/bandwidth. [Apple documents this transition](https://support.apple.com/en-gb/102217). Releasing input is required for restoration when our app is the client holding the voice route; another microphone client can still keep it active. A cold Bluetooth startup can take hundreds of milliseconds, as our logs already show. We cannot promise instant first-frame capture while also keeping the earbuds microphone inactive between holds. The UI must show actual readiness rather than claiming that speech was captured before frames arrived.

## One bounded correction

1. Change the native engine owner from app-lifetime I/O to capture-lifetime I/O. Keep control/session state alive, but create a fresh native graph when a new recording begins. Serialize native teardown and the next startup; worker PCM draining and provider finalization may continue independently. Retain session/generation checks after every suspension so old cleanup cannot dispose a newer capture.
2. During startup, observe relevant input/output configuration changes, read hardware and client formats independently, and wait asynchronously for a valid reconciled route with cancellation and a deadline. Capture at hardware rate; convert only captured buffers to Gemini's 16 kHz mono format. A route change can still occur after validation, so preflight checks do not replace the error boundary.
3. On macOS 27, use the verified throwing tap API. For the supported older systems, use a narrow compatibility error boundary around the legacy Objective-C exception API. Do not silently raise the deployment target or let a tap exception escape into UI code. Native errors should become a failed current startup with complete cleanup.
4. On release, cancellation or startup failure, remove observation/tap and stop/disconnect/dispose the active native input graph outside AVFAudio notification callbacks. Record teardown snapshots without querying native input getters after disposal, which could recreate idle I/O. Do not prewarm Bluetooth input between holds. Measure whether this clears the app's voice-mode request; engine flags alone cannot prove it.
5. If release cancels startup before frames exist, finish neutrally. Preserve actual startup errors and failures after real capture began. Do not fill missing audio, retry a completed interaction or splice separated speech into one recording.

The correction is implemented in `MicrophoneAudioEngine`, `MicrophoneCapture`, `VoiceCaptureLifecycle` and the two provider controllers. Native input is recording-scoped, the readiness wait is asynchronous and cancellable, and both tap API paths have error handling. Release-before-startup and zero-sample holds cancel neutrally. Nonzero short clips retain the existing duration policy. Provider routing remains Gemini.

## Execution ordering and verification

The actual code was traced through these orders before deployment:

| Order | Owner/guard and resulting cleanup |
| --- | --- |
| Press → engine start → release → provider finalization | `halt` disposes native input synchronously; `stop` clears ownership before awaiting only the previous worker's PCM drain. Provider work does not retain the engine. |
| Press → immediate release → repress before the first startup task runs | `VoiceCaptureLifecycle.start` rejects the obsolete ID/cancelled task before calling the recorder. `MicrophoneCapture.start` also checks cancellation before permission or ownership acquisition. |
| Permission/route wait → abort → newer press → old wait resumes | Pending startup already owns an ID. Abort revokes/disposes it; the old continuation checks cancellation and ID before touching resources. Its catch cannot dispose the newer graph. |
| Configuration change → pre-frame recovery → release/repress | Session/engine/worker generations invalidate old callbacks. Native I/O survives only the held recovery; release disposes it. Queued sub-batch/converter-tail samples prevent splicing a recording across an outage. |
| Tap rejection/start failure → next press | Errors cross a throwing boundary, native input is cleaned up, and the next recording opens a new graph. |

Final verification on 2026-10-12: 65 focused tests and 31 automated integration tests passed, with no failures/skips in those selected runs; the Release build passed. Focused coverage includes both incident rate directions, pending-permission cancellation, cancellation before scheduled startup, Bluetooth route settling/repress, startup/tap failure cleanup, off-main callbacks for both PCM APIs, zero-sample provider cancellation, and the actual Objective-C exception bridge. The signed Debug build passed strict signature verification with unchanged bundle ID, authorities, team and designated requirement, and was launched at its existing location using the user's prior rebuild/relaunch authorization.

The previous signed bundle is backed up at `/private/tmp/companion-before-recording-scoped-capture-20261012.app`. The agent did not run physical microphone capture or verify Bluetooth profile release/playback restoration. In the user's follow-up on 2026-10-12, they reported the updated app was working with no problems observed so far. This is positive manual feedback; the report did not identify every route and acceptance case below, so it is not recorded as an exhaustive hardware pass.

## Finite validation

First add focused regression coverage for independent hardware/client formats, a tap failure, cancellation during settling, late configuration callbacks and old-stop/new-start ordering. Then run the relevant capture/controller suites and automated integration checks. Those establish lifecycle behavior, not physical Bluetooth restoration.

Run these three groups against the signed app with user-controlled shortcut presses:

| Group | Cases | Required evidence |
| --- | --- | --- |
| Route correctness | Built-in input/output; earbuds input/output; built-in input with earbuds output; switch/reconnect between holds | No tap exception or frozen UI. Hardware/tap agreement at installation; actual first-frame latency; new capture succeeds after cancellation and route change. |
| Rapid lifecycle | Normal holds followed by sub-first-frame taps, immediate repress, release during route settling, cancellation/startup error | Tiny taps cancel neutrally; no old callback restarts capture; one native owner; next normal hold works. |
| Idle playback restoration | Movie playback with earbuds; normal release, fast release and cancellation; provider timeout after release | App's voice-mode request is relinquished and playback returns to its prior quality. Measure restoration timing and any temporary native retention. Repeat built-in playback to distinguish format switching from actual volume ducking. |

If voice-mode retention survives explicit graph disposal, stop adding unrelated changes: capture the remaining native route request/owner during that isolated case and investigate that boundary. The public-source comparison selects a justified implementation direction; the signed tests must establish whether it is reliable on these earbuds.
