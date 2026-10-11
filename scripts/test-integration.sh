#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mode="${1:-automated}"
case "$mode" in
  automated|all|native-mic|native-speech) ;;
  *) echo "Usage: scripts/test-integration.sh [automated|all|native-mic|native-speech]" >&2; exit 2 ;;
esac

command -v xcodegen >/dev/null || { echo "Install XcodeGen before running tests." >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Install Xcode Command Line Tools before running tests." >&2; exit 1; }

# Isolate build artifacts from the running signed Companion app and its TCC identity.
derived="${COMPANION_TEST_DERIVED_DATA:-${TMPDIR:-/tmp/}companion-integration-derived-data}"
xcodegen generate --spec project.yml

options=(
  -project MacVoiceCompanion.xcodeproj
  -scheme MacVoiceCompanion
  -configuration Debug
  -destination 'platform=macOS'
  -derivedDataPath "$derived"
  -parallel-testing-enabled NO
)

if [[ "$mode" == native-speech ]]; then
  # Explicit opt-in to a brief real speaker tone. Never runs in ordinary suites.
  COMPANION_SPEECH_SMOKE=1 xcodebuild test "${options[@]}" CODE_SIGNING_ALLOWED=NO \
    -only-testing:MacVoiceCompanionTests/NativeSpeechSmokeTests
elif [[ "$mode" == native-mic ]]; then
  # Explicit human-triggered hardware check. The test itself skips unless the
  # test host is already authorized; it never calls requestAccess or uploads audio.
  echo "Opt-in microphone smoke test (requires the test host to be authorized)."
  COMPANION_NATIVE_MIC_SMOKE=1 xcodebuild test "${options[@]}" \
    -only-testing:MacVoiceCompanionTests/NativeMicrophoneSmokeTests
else
  selectors=()
  if [[ "$mode" == automated ]]; then
    for suite in VoiceToAgentIntegrationTests NativePanelIntegrationTests WorkspaceLifecycleIntegrationTests SpeechCoordinatorTests SpeechTextSegmenterTests ElevenLabsSpeechProviderTests PCM16LittleEndianTests; do
      selectors+=("-only-testing:MacVoiceCompanionTests/$suite")
    done
  fi
  if [[ "$mode" == all ]]; then
    xcodebuild test "${options[@]}" CODE_SIGNING_ALLOWED=NO
  else
    xcodebuild test "${options[@]}" "${selectors[@]}" CODE_SIGNING_ALLOWED=NO
  fi
fi
