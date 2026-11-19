# Other-audio ducking

Status: **integrated; the user reported Companion ducking working**. Formal signed-app
route, cancellation and forced-termination acceptance remains open.

Companion lowers other apps' audio during native recording and spoken playback. Ducking is always requested on macOS 14.2 and later, with no user toggle. System-audio access
is requested by macOS on first use. Audio stays in memory; master volume is never changed.
The earlier Bluetooth profile-release work remains distinct from deliberate attenuation.

`Sources/Voice/AudioDuckingCoordinator.swift` owns native-runtime retirement and UUID leases.
Recording ownership begins at native startup and ends on native stop, before transcription
finalization. Playback ownership begins just before the player starts and ends after the
last played buffer, cancellation or failure. TTS preparation/model generation do not duck.
The player still has its own output-only engine, and the microphone lifecycle is unchanged.

Overlap shares a runtime; stale releases cannot release a new lease. Reset initiates awaited
retirement, blocks replacement until completion and clears leases; new active leases are
replayed only after cleanup. Quit awaits retirement before terminating. Native failure suspends that attempt and publishes a separate menu warning. The next recording/playback lease can retry after confirmed cleanup; failed cleanup retains its native resources and requires app restart. There is no automatic fallback or retry loop within the failed attempt.

## Isolated implementation

`Packages/AudioDucking` contains the shared runtime, ownership state, C processor and tests.
`Tools/AudioDuckingProbe` is a separate test executable using that same package.
It builds for macOS 14; live process-tap use requires macOS 14.2+. Its separate app bundle has
its own permission identity and `NSAudioCaptureUsageDescription`. Plain launch opens manual
Start/Stop controls without audio access; `--help` exits without audio access. The user can
select Overlap, Rapid presses or Hold, and an optional quiet reference tone. Every run saves
a fresh local log and displays failures. `--live` explicitly starts a scheduled 3–60 second
run. This is not a hard termination deadline for a blocked native HAL call.

- One serial control queue owns HAL setup/teardown, ownership state, observers and timers.
  UUID recording/playback tokens are simulated ownership requests, **not actual microphone
  recording or agent generation**. Native generations reject stale callbacks; separate fade
  revisions reject an earlier timer even after reacquire/release in the same generation.
- A private process tap excludes the probe's HAL process object, targets the default output,
  and uses `mutedWhenTapped`. A private aggregate returns attenuated Float32 stereo to the
  original device. The system default output and master volume are never changed.
- Every physical input stream is disabled with `kAudioDevicePropertyIOProcStreamUsage`, with
  readback before IO starts. The real-time processor refuses buffers exposing physical input.
  This is a source-level protection; absence of microphone activation/Bluetooth profile
  changes must still be checked on the signed hardware run.
- The C callback applies −15 dB (about 18% signal amplitude remains), an 80 ms fade down
  and 200 ms restoration. This is 3 dB deeper than the initial −12 dB setting; Companion
  speech gain and dynamics are unchanged. It supports
  interleaved/noninterleaved stereo, uses lock-free atomics, and performs no allocation,
  logging, Swift ownership, actor calls or OS calls. Unsupported layouts, frame counts and
  invalid samples latch a fault. A control-queue watchdog stops failed/stalled interception;
  zero-valued audio is not treated as a missing source.
- The watchdog runs after native startup returns. It cannot interrupt a synchronous HAL
  call blocked by permission/device negotiation. Actual cancellation during those calls is
  part of the hardware gate, not established by the pure ownership tests.
- Startup failures unwind partially created resources. Normal stop releases interception;
  failed native stop attempts explicit tap unmuting after silencing replay. Callback memory
  is retained until IOProc destruction succeeds. Remaining handles prevent replacement.
  Evidence-write failure also attempts native cleanup instead of abruptly exiting.
- Route notifications only trigger rebuilding after checking that the output actually
  changed/became invalid. Teardown precedes replacement. SIGINT/SIGTERM and window close
  await cleanup; **SIGKILL recovery remains an explicit hardware acceptance test**.

No intercepted samples are saved or passed to STT, TTS, Codex or network code. JSONL contains
bounded local timing, phase, device IDs, sample rate, callback/frame counts, gain, peaks and
faults. Peaks from successive callbacks are telemetry, not an acoustic measurement of the
probe's excluded reference stream.

## Reproduce automated checks

From the repository root:

```sh
env CLANG_MODULE_CACHE_PATH=/private/tmp/companion-ducking-module-cache \
  SWIFTPM_MODULECACHE_OVERRIDE=/private/tmp/companion-ducking-module-cache \
  swift test --package-path Packages/AudioDucking \
  --scratch-path /private/tmp/companion-ducking-probe-asan \
  --cache-path /private/tmp/companion-ducking-cache \
  --config-path /private/tmp/companion-ducking-config \
  --security-path /private/tmp/companion-ducking-security --disable-sandbox \
  --sanitize address -Xcc -Werror -Xswiftc -warnings-as-errors
bash Tools/AudioDuckingProbe/build-probe.sh
```

The build script creates a fresh temporary bundle, never installs or launches it, and only
signs when explicitly passed `--identity`. It never replaces Companion or changes signing/TCC.

## Signed hardware gate before app integration

Run only after separate authorization for signing and live system-audio tests. Use the
existing authorized development identity for the **probe**. Grant its system-audio permission
through the normal macOS prompt; do not reset permissions. If the initial permission prompt
outlasts the bounded run, repeat using a fresh log filename after granting it.

1. Start music/browser video at a comfortable volume. Launch the prepared bundle with
   `--live --duration 15 --scenario overlap --reference-tone --log <fresh-absolute-path>`.
   The quiet 440 Hz reference tone comes from the excluded probe process. Verify other audio
   lowers while the reference stays unchanged, then normal audio returns after ownership ends.
2. Repeat on built-in, wired and Bluetooth output. Verify stereo quality, no microphone
   indicator, unchanged default devices/volume, clean transitions and complete cleanup.
   Try the existing Companion shortcut while the probe runs to expose real Bluetooth input
   negotiation; the probe itself does not open a microphone.
3. Run `--scenario rapid`; test window close and SIGTERM. During `--scenario hold`, force
   terminate **only the probe**, verify original audio immediately returns, and confirm no
   probe aggregate survives. SIGKILL cannot execute application cleanup; this test establishes
   OS behavior rather than a mock's behavior.
4. Change output during an active run; inspect generation/stop/start ordering and check
   restoration on the old output. Check permission denial/revocation and unsupported output.
5. Record audible results beside JSONL. `finished`/exit 0 means no detected runtime or cleanup
   failure; it does **not** establish natural sound, unchanged reference loudness or SIGKILL
   recovery. Protected media and apps routed to different devices are separate coverage gaps.

If any gate fails, retain the evidence, report the limitation and stop integration. No
master-volume, private-API or voice-processing fallback is substituted.

## Companion integration verification

The shared package is linked through `project.yml`. The app declares its own
`NSAudioCaptureUsageDescription`; the probe permission is not treated as app permission.
Automated app hosts keep native ducking disabled. Coordinator tests inject a runtime and
exercise overlap, retirement, stale warnings, failed cleanup, toggle changes and awaited Quit.
Native tests still require the signed app and authorized hardware, not an XCTest host.

## Verification recorded 2026-10-28

- Separate probe signed with Companion's existing development team after explicit user
  authorization. Its first built-in 48 kHz run failed a topology check **before IO started**;
  native teardown succeeded and passive inspection found no surviving probe aggregate.
- Metadata reproduction isolated the rejected assumption: the tap stream reports logical
  `StartingChannel == 5` while its actual input AudioBufferList is `[2]` (one stereo buffer).
  The runtime now validates actual buffer geometry rather than equating logical channel
  numbers with buffer offsets. Physical-input disabling/readback and realtime input checks
  remain. Successful live playback after this correction is still unverified.
- Default devices stayed input 70/output 75. Master volume was 0.375 before and 0.25 after
  an eleven-minute UI-tool timeout; the cause of that change was not captured. The probe
  contains no volume setter, but unchanged volume was **not** established live.
- 29 focused tests passed under Address Sanitizer, with C and Swift warnings treated as
  errors: 13 ownership/order, 13 PCM/format/fade/fault and 3 buffer-layout tests. These execute no HAL
  device access. They do not inject failure into actual CoreAudio teardown calls.
- `scripts/test-integration.sh automated` passed using
  `COMPANION_TEST_DERIVED_DATA=/private/tmp/companion-integration-derived-data`: 512 Swift
  tests plus 12 worker and 2 Moonshine-setup Python tests. The initial default temporary
  cache lacked the Moonshine framework; the existing isolated cache resolved that build error.
- Help CLI and bundle plist validated without audio access. No source under
  `Sources/`, app build settings, provider selection or running app was changed.
- The user reported the rebuilt signed probe working and explicitly requested app wiring.
  Their feedback did not identify routes or forced-stop cases. This establishes user-reported
  success, not exhaustive acceptance. App-specific permission, Bluetooth profile behavior,
  reference exclusion, audible fades and forced-termination restoration remain pending.
- Integrated app automated suite: 518 Swift tests plus 12 worker and 2 setup Python tests
  passed. The package's 29 tests pass under Address Sanitizer. Additional microphone hook
  cleanup checks passed separately: 27 coordinator/microphone tests, including early capture
  release and startup-failure release. Signed build uses the existing team/identity.
- The integrated app was rebuilt, signature-verified and relaunched at the existing path.
  The prior app is backed up at `/private/tmp/Companion-before-ducking-20261028-152219.app`.
  Built-artifact verification caught Xcode omitting a custom usage-description build setting;
  `Configuration/Info.plist` now supplies the actual `NSAudioCaptureUsageDescription`, verified
  in the signed bundle. The user subsequently reported the integrated feature working;
  their feedback did not specify device routes or forced-stop cases.
- Raw first-attempt diagnostics and metadata: [evidence](../../evaluations/evidence/audio-ducking-2026-10-28).

## References

- [Apple process-tap sample](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- [Apple voice-processing ducking](https://developer.apple.com/videos/play/wwdc2023/10235/)
- [TypeWhisper volume-based recording ducking](https://github.com/TypeWhisper/typewhisper-mac/blob/main/TypeWhisper/Services/AudioDuckingService.swift)

API availability, mute semantics, CF ownership and disabled-stream behavior were checked
against the installed CoreAudio SDK headers. These document intent, not successful hardware
acceptance of this probe.


## Persistent failure diagnostics

Companion records bounded ducking transitions in its existing rotating diagnostic store under subsystem `ducking`, without enabling content/audio capture. Events include preference writes, lease acquisition/release, runtime creation/retirement, native route changes, attenuation/restoration and failure/cleanup. Native failure records retain the owned HAL operation/OSStatus message (bounded to 512 characters), generation, native phase, transient output device ID, sample rate/fault and current default input/output transport/rate. High-frequency audio-health events, PCM, peaks, device names and persistent UIDs are excluded.

Inspect after reproducing with `python3 scripts/diagnostics.py timeline --subsystem ducking`; use the returned cursor for later pages. A `nativeFailure` suspension followed by retirement identifies a failed attempt; a later lease records the bounded retry. Route changes are observed by the existing active ducking runtime; no new always-on audio capture or idle device observer is installed.


## Always-on policy

Ducking is always requested on supported macOS versions. The menu toggle and saved enabled preference are no longer used. Native failure restores original audio and suspends that attempt; the next recording/playback lease may retry only after confirmed cleanup. There is no automatic retry loop within the failed attempt. Failed cleanup retains the native owner and blocks replacement until app restart. The `suspended` diagnostic event identifies native failure without persisting a disabled user preference.
