#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mode="${1:-automated}"
case "$mode" in
  automated|all|native-ui|native-mic|native-speech|local-stt|local-phonon) ;;
  *) echo "Usage: scripts/test-integration.sh [automated|all|native-ui|native-mic|native-speech|local-stt|local-phonon]" >&2; exit 2 ;;
esac

command -v xcodegen >/dev/null || { echo "Install XcodeGen before running tests." >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Install Xcode Command Line Tools before running tests." >&2; exit 1; }

# Isolate build artifacts from the running signed Oko app and its TCC identity.
derived="${COMPANION_TEST_DERIVED_DATA:-${TMPDIR:-/tmp/}oko-integration-derived-data}"
if [[ "$mode" == automated || "$mode" == all ]]; then
  python3 scripts/generate-design-tokens.py --check
  python3 scripts/generate-signature-icons.py --check
  node scripts/export-signature-kit.mjs --check
fi
xcodegen generate --spec project.yml

options=(
  -project Oko.xcodeproj
  -scheme Oko
  -configuration Debug
  -destination 'platform=macOS'
  -derivedDataPath "$derived"
  -parallel-testing-enabled NO
)

if [[ "$mode" == native-ui || "$mode" == native-speech || "$mode" == native-mic || "$mode" == local-stt || "$mode" == local-phonon ]]; then
  # Xcode does NOT propagate shell environment variables to the launched test
  # host. Inject the opt-in flag and optional test model directory into a
  # temporary .xctestrun.
  case "$mode" in
    native-ui)
      flag=OKO_RUN_NATIVE_UI_TESTS
      suite=NativePanelIntegrationTests
      echo "Opt-in fixture windows: panel focus/persistence, greeting, attachment/copy/bottom buttons, notch fade and teardown."
      ;;
    local-stt)
      flag=COMPANION_RUN_LOCAL_STT_TEST
      suite=ParakeetTranscriberTests
      echo "Local ASR provider tests (bundled Parakeet worker, synthetic fixture; no microphone)."
      ;;
    local-phonon)
      flag=COMPANION_RUN_PHONON_TEST
      suite=PhononSpeechProviderTests
      echo "Local Phonon Core ML real synthesis, the build voice, PCM discarded without speakers."
      ;;
    native-speech)
      flag=COMPANION_SPEECH_SMOKE
      suite=NativeSpeechSmokeTests
      echo "Opt-in speaker smoke test (emits a brief audible tone)."
      ;;
    native-mic)
      flag=COMPANION_NATIVE_MIC_SMOKE
      suite=NativeMicrophoneSmokeTests
      echo "Opt-in microphone smoke test (requires pre-authorized input; no permission prompts)."
      ;;
  esac

  xcodebuild build-for-testing "${options[@]}" CODE_SIGNING_ALLOWED=NO
  products="$derived/Build/Products"
  original=$(find "$products" -maxdepth 1 -name 'Oko*.xctestrun' -print -quit)
  [[ -n "$original" ]] || { echo "Xcode did not generate an .xctestrun plan." >&2; exit 1; }
  temporary=$(mktemp "$products/.oko-opt-in.XXXXXX.xctestrun")
  trap 'rm -f "$temporary"' EXIT
  python3 - "$original" "$temporary" "$flag" <<'PY'
import plistlib
import os
import sys

source, destination, flag = sys.argv[1:]
with open(source, "rb") as handle:
    plan = plistlib.load(handle)
for configuration in plan["TestConfigurations"]:
    for target in configuration.get("TestTargets", []):
        target.setdefault("EnvironmentVariables", {})[flag] = "1"
        target.setdefault("TestingEnvironmentVariables", {})[flag] = "1"
        model_root = os.environ.get("OKO_TEST_VOICE_MODELS")
        if model_root and flag in ("COMPANION_RUN_LOCAL_STT_TEST", "COMPANION_RUN_PHONON_TEST"):
            target["EnvironmentVariables"]["OKO_TEST_VOICE_MODELS"] = os.path.abspath(model_root)
            target["TestingEnvironmentVariables"]["OKO_TEST_VOICE_MODELS"] = os.path.abspath(model_root)
with open(destination, "wb") as handle:
    plistlib.dump(plan, handle)
PY
  selectors=("-only-testing:OkoTests/$suite")
  if [[ "$mode" == native-ui ]]; then
    selectors=(
      "-only-testing:OkoTests/$suite/testAttachmentPreviewAndVisibleRemoveUseIndependentNativeTargets"
      "-only-testing:OkoTests/$suite/testNotchSubmissionAndBottomButtonInMountedReader"
      "-only-testing:OkoTests/$suite/testMovablePanelRetainsWindowEditorAndDraftThroughSettingsAndHide"
      "-only-testing:OkoTests/$suite/testFreshControllerFirstOpenShowsEmptyGreetingWithMountedSettings"
    )
  fi
  timeouts=(-test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 120)
  xcodebuild test-without-building \
    -xctestrun "$temporary" -destination 'platform=macOS,arch=arm64' \
    -parallel-testing-enabled NO \
    "${timeouts[@]}" \
    "${selectors[@]}"
  if [[ "$mode" == native-ui ]]; then
    OKO_RUN_NATIVE_UI_TESTS=1 swift test --package-path Packages/Island \
      --filter 'testPreparationHostRetainsOpeningFade|testNotchlessTeardownReleasesTheHostedController|testMountedButtonUsesWriteResultAndOwnsResetAcrossPayloadAndRemoval'
  fi
else
  selectors=()
  if [[ "$mode" == automated ]]; then
    for suite in NotchOnboardingTests VoiceModelInstallerTests VoiceModelDownloadTests InteractionRequestTests ResourcePermissionTests ResourcePermissionCoordinatorTests AudioDuckingCoordinatorTests AgentInstructionTests IslandIntegrationTests ModifierShortcutTests ModifierHotkeyMonitorTests ComputerUseBridgeTests ComputerUseNativeConfigurationTests ConversationSpeechPolicyTests SlashMenuNativeTests WindowContextTests ComposerInsertTests InsertHereHandlerTests AgentBlockScannerTests AgentBlockRouterTests SceneCaptureTests SidePanelSubmissionIntegrationTests SidePanelTests SidePanelComposerTests CodexModelSettingsTests CodexAccountTests ChatGPTAuthorizationTests MathMarkdownTests CodexTimelineTests CodexConversationTests CodexAgentCoordinatorTests CodexSteeringTests CodexNarrationAccumulatorTests CodexClientTests CodexProtocolTests ModelClientTests ModelStreamParserTests ModelSocketTests CommandRunnerTests CommandSandboxTests HarnessCommandTests HarnessWebSearchTests SkillCatalogTests HarnessPermissionTests HarnessCommandLiveTests HarnessLatencyBenchmarkTests HarnessTaskBenchmarkTests OkoAgentRuntimeTests VoiceToAgentIntegrationTests StreamingVoiceControllerTests VoiceModelsTests AudioPipelineTests AudioTapIsolationTests MicrophoneCaptureTests VoiceCaptureLifecycleTests ParakeetTranscriberTests NativePanelIntegrationTests WorkspaceLifecycleIntegrationTests SpeechCoordinatorTests SpeechLatencyTests PhononSpeechProviderTests BoundedSpeechPhrasePlannerTests SpeechTextSegmenterTests SpokenResponseFormatterTests PCM16LittleEndianTests SpeechPlaybackGainTests; do
      selectors+=("-only-testing:OkoTests/$suite")
    done
  fi
  if [[ "$mode" == all ]]; then
    xcodebuild test "${options[@]}" CODE_SIGNING_ALLOWED=NO
  else
    xcodebuild test "${options[@]}" "${selectors[@]}" CODE_SIGNING_ALLOWED=NO
  fi
fi

if [[ "$mode" == automated || "$mode" == all ]]; then
  python3 -B -m unittest discover -s Tests -p "test_computer_use_timeline.py"
  python3 -B -m unittest discover -s Tests -p "test_reliability_*.py"
  python3 -B -m unittest discover -s Tests -p "test_harness_task_benchmark.py"
  # These are deterministic contract tests for the P3 runners/scorers, not live
  # signed-GUI acceptance. Do not start a desktop fixture in this default mode.
  python3 -B -m unittest discover -s Tests -p "test_p3_*.py"
fi
