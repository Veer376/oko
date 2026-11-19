# Local voice packaging

Oko's voice path uses Parakeet Ultra for recognition and Phonon 31M English for playback. Both require Apple Silicon; the app targets macOS 15 because Phonon uses the stateful Core ML APIs. A build selects one Phonon voice in [VoiceModels.json](../../Resources/VoiceModels.json), currently `default`. Settings has no Voice section.

## Build and install

`project.yml` runs [build-workers.sh](../../scripts/voice/build-workers.sh) before the outer app is signed. It builds both ARM64 executables from the pinned [Swift package](../../Workers/Speech/Package.swift) and places two background helper bundles in `Oko.app/Contents/Helpers`. Each contains its SwiftPM resource bundle in `Contents/Resources`, where the helper can find it after relocation. In a signed build the phase signs the helpers using Xcode's selected identity before Xcode seals the outer app. Development signing and bundle identity are unchanged.

The installer contains the helpers, the model manifest and attribution. It contains no weights, third-party speech CLI, Python runtime, or separate model installer. The two downloads total 768,312,326 bytes (about 768 MB), before Core ML's own caches. The manifest specifies immutable upstream revisions, sizes and SHA-256 digests for the exact allowlist. The digests were derived from the local Core ML packs; the release gate checks them against fresh downloads. The Phonon allowlist includes one voice snapshot. A new build that changes the voice must include its corresponding asset and digest and pass the worker readiness check.

## First launch and updates

Onboarding's **Enable voice** action checks both packs, downloads all missing data over HTTPS, verifies sizes and digests, then launches each helper in check mode before publishing its readiness receipt. Cache paths live under `~/Library/Application Support/Oko/VoiceModels/<model>/<revision>`; Phonon's directory also includes the voice ID. Unfinished packs use a sibling `.partial` directory; each in-flight asset keeps a `.download` byte prefix there. Pause or a connection failure closes the owned file before returning and retains its prefix. Resume requests the remaining bytes with HTTP Range and validates Content-Range against the pinned size. A server returning a full response replaces the prefix. The complete asset still requires SHA-256 verification before installation. A failed Core ML check leaves the model unavailable and provides a retry. Both packs are required before normal interaction. Pause stays on Speak and remains paused across launches; quitting an active transfer resumes automatically after account readiness on the next launch.

A build with the same manifest reuses its installed packs. The recording and playback workers open only local files and never download. After setup, neither speech operation needs a connection; agent requests still use Codex.

Removing `Oko.app` removes the bundled workers. It leaves the downloaded models in Application Support and the onboarding checkpoint in preferences, so reinstalling can reuse both. Oko does not automatically delete model packs on uninstall. To reclaim the space, quit Oko and remove only `~/Library/Application Support/Oko/VoiceModels`. The next launch will require voice setup again. To test all onboarding steps from scratch, use a fresh macOS account; that also isolates permission grants.

## Acceptance

Run [the integration runner](../INTEGRATION_TESTING.md) for source tests. The opt-in `local-stt` and `local-phonon` modes use the bundled workers and installed model packs (or an isolated prepared cache supplied via `OKO_TEST_VOICE_MODELS`). They exercise WAV-to-transcript and text-to-PCM without a microphone or speaker. Before checking off release acceptance, verify the pinned URLs and hashes in a clean setup, retry an interrupted download, test local speech offline, and confirm the signed app and its update reuse the models. Notarization and the installed-app pass are separate from staging the helpers.

The local development-signed Release build contains both ARM64 helpers and the checked-in manifest; the outer app and helper signatures passed verification. In an earlier isolated run, Parakeet transcribed the bundled WAV with live previews, warm reuse and idle retirement from a relocated pack. Phonon could not load the Core ML functions in that run, including with the previous worker on the original cache. Clean download, signed-app playback and public release verification remain open in [notes.md](../../notes.md).
