#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mode="${1:-automated}"
case "$mode" in
  automated|all|native-ui|native-mic|native-speech|native-cua-driver|native-cua-script|native-cua-permission|native-cua-api|native-cua-model|native-canvas|local-stt|local-phonon) ;;
  *) echo "Usage: scripts/test-integration.sh [automated|all|native-ui|native-mic|native-speech|native-cua-driver|native-cua-script|native-cua-permission|native-cua-api|native-cua-model|native-canvas|local-stt|local-phonon]" >&2; exit 2 ;;
esac

command -v xcodegen >/dev/null || { echo "Install XcodeGen before running tests." >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Install Xcode Command Line Tools before running tests." >&2; exit 1; }

# Isolate build artifacts from the running signed Oko app and its TCC identity.
derived="${COMPANION_TEST_DERIVED_DATA:-${TMPDIR:-/tmp/}oko-integration-derived-data}"

# `automated` and `all` run every part, so that one stale file or failing test hides nothing.
# The last lines name the parts that failed, and the run then ends with an error.
failed=()
part() {
  local name="$1"; shift
  "$@" || failed+=("$name")
}

if [[ "$mode" == automated || "$mode" == all ]]; then
  part "design tokens" python3 scripts/generate-design-tokens.py --check
  part "signature icons" python3 scripts/generate-signature-icons.py --check
  part "signature kit" node scripts/export-signature-kit.mjs --check
fi
# In the same order every time, as in setup.sh.
SWIFT_DETERMINISTIC_HASHING=1 xcodegen generate --spec project.yml

options=(
  -project Oko.xcodeproj
  -scheme Oko
  -configuration Debug
  -destination 'platform=macOS'
  -derivedDataPath "$derived"
  -parallel-testing-enabled NO
)

if [[ "$mode" != automated && "$mode" != all ]]; then
  # Xcode does NOT propagate shell environment variables to the launched test
  # host. Inject the opt-in flag and optional test model directory into a
  # temporary .xctestrun.
  case "$mode" in
    native-ui)
      flag=OKO_RUN_NATIVE_UI_TESTS
      suite=NativePanelIntegrationTests
      echo "Opt-in fixture windows: panel focus/persistence, greeting, attachment/copy/bottom buttons, notch fade and teardown."
      ;;
    native-cua-driver)
      [[ "${OKO_RUN_BUNDLED_DRIVER_ACCEPTANCE:-0}" == 1 ]] || {
        echo "Signed driver acceptance needs explicit authorization and OKO_RUN_BUNDLED_DRIVER_ACCEPTANCE=1." >&2; exit 1;
      }
      [[ "${OKO_CUA_NATIVE_PID:-}" =~ ^[1-9][0-9]*$ && "${OKO_CUA_NATIVE_WINDOW:-}" =~ ^[1-9][0-9]*$ ]] || {
        echo "Supply the disposable TextEdit window's OKO_CUA_NATIVE_PID and OKO_CUA_NATIVE_WINDOW." >&2; exit 1;
      }
      flag=OKO_RUN_BUNDLED_DRIVER_ACCEPTANCE
      suite=NativeDriverAcceptanceTests
      echo "Signed Oko host: native observation, one background click, one type_text in the supplied TextEdit window."
      ;;
    native-cua-script)
      [[ "${OKO_RUN_SCRIPT_HOST_ACCEPTANCE:-0}" == 1 ]] || {
        echo "Signed script acceptance needs explicit authorization and OKO_RUN_SCRIPT_HOST_ACCEPTANCE=1." >&2; exit 1;
      }
      [[ "${OKO_CUA_SCRIPT_RESULT:-}" == /* && ! -e "$OKO_CUA_SCRIPT_RESULT" ]] || {
        echo "Supply a new absolute OKO_CUA_SCRIPT_RESULT path." >&2; exit 1;
      }
      if [[ -n "${OKO_CUA_SCRIPT_FILE:-}" ]]; then
        [[ "$OKO_CUA_SCRIPT_FILE" == /* && -f "$OKO_CUA_SCRIPT_FILE" ]] || { echo "Supply an absolute cell file." >&2; exit 1; }
        suite=ComputerUseScriptAcceptanceTests/testDebugCellFromFile
        echo "Signed Oko host: run the supplied JavaScript cell and write its result."
      else
        [[ "${OKO_CUA_NATIVE_PID:-}" =~ ^[1-9][0-9]*$ && "${OKO_CUA_NATIVE_WINDOW:-}" =~ ^[1-9][0-9]*$ && -f "${OKO_CUA_NATIVE_FILE:-}" ]] || {
          echo "Supply the disposable TextEdit PID, window ID and OKO_CUA_NATIVE_FILE." >&2; exit 1;
        }
        suite=ComputerUseScriptAcceptanceTests/testTextEditButtonAndDriverRefusalAfterResize
        echo "Signed Oko host: background button click and driver resize refusal."
      fi
      flag=OKO_RUN_SCRIPT_HOST_ACCEPTANCE
      ;;
    native-cua-model)
      [[ "${OKO_RUN_CUA_MODEL_ACCEPTANCE:-0}" == 1 && "${OKO_CUA_SCRIPT_RESULT:-}" == /* && ! -e "$OKO_CUA_SCRIPT_RESULT" ]] || {
        echo "Signed model acceptance needs explicit desktop/provider authorization and a new absolute result path." >&2; exit 1;
      }
      flag=OKO_RUN_CUA_MODEL_ACCEPTANCE
      suite=ComputerUseModelAcceptanceTests/testSignedHarnessTaskStopAndRecovery
      echo "Live Oko model: edit disposable TextEdit content, Stop mid-cell, then verify recovery. No microphone."
      ;;
    native-cua-api)
      [[ "${OKO_RUN_CUA_API_ACCEPTANCE:-0}" == 1 && "${OKO_CUA_SCRIPT_RESULT:-}" == /* && ! -e "$OKO_CUA_SCRIPT_RESULT" ]] || {
        echo "Signed API acceptance needs explicit opt-in and a new absolute OKO_CUA_SCRIPT_RESULT path." >&2; exit 1;
      }
      flag=OKO_RUN_CUA_API_ACCEPTANCE
      if [[ "${OKO_CUA_DEMO_ACCEPTANCE:-0}" == 1 ]]; then
        suite=ComputerUseAPIAcceptanceTests/testForegroundDemoInDisposableTextEdit
        echo "Signed foreground demo qualification: disposable TextEdit click/type, focus restoration and Stop."
      else
        suite=ComputerUseAPIAcceptanceTests/testSignedNativeAPI
        echo "Signed API qualification: disposable TextEdit and Finder windows; Notes observation only."
      fi
      ;;
    native-cua-permission)
      [[ "${OKO_RUN_APP_PERMISSION_ACCEPTANCE:-0}" == 1 && "${OKO_CUA_SCRIPT_RESULT:-}" == /* && ! -e "$OKO_CUA_SCRIPT_RESULT" ]] || {
        echo "Signed app permission acceptance needs explicit opt-in and a new absolute OKO_CUA_SCRIPT_RESULT path." >&2; exit 1;
      }
      flag=OKO_RUN_APP_PERMISSION_ACCEPTANCE
      suite=ComputerUseAppPermissionAcceptanceTests/testSignedAppAsksOnceForEachNativeOwner
      echo "Signed Oko host: two disposable background apps, two permission cards, read-only window captures."
      ;;
    native-canvas)
      [[ "${OKO_CANVAS_PROOF_RESULT:-}" == /* ]] || { echo "Supply an absolute OKO_CANVAS_PROOF_RESULT directory." >&2; exit 1; }
      node Design/present/canvas/bundle.mjs
      flag=OKO_RUN_CANVAS_WEB_PROOF
      suite=CanvasWebViewProofTests
      echo "Visible windows: a disposable work window and canvas panels; measures the canvas web view proof."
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

  signing=(CODE_SIGNING_ALLOWED=NO)
  # macOS grants the microphone to the signed app only; an unsigned host skips those tests.
  if [[ "$mode" == native-cua-* || "$mode" == native-mic ]]; then signing=(CODE_SIGNING_ALLOWED=YES); fi
  xcodebuild build-for-testing "${options[@]}" "${signing[@]}"
  products="$derived/Build/Products"
  if [[ "$mode" == native-cua-* ]]; then
    app="$products/Debug/Oko.app"
    /usr/bin/codesign --verify --strict "$app"
    /usr/bin/codesign --verify --strict "$app/Contents/Helpers/cua-driver"
    /usr/bin/codesign --verify --strict "$app/Contents/Helpers/OkoScriptHost"
  fi
  original=$(find "$products" -maxdepth 1 -name 'Oko*.xctestrun' -print -quit)
  [[ -n "$original" ]] || { echo "Xcode did not generate an .xctestrun plan." >&2; exit 1; }
  temporary=$(mktemp "$products/.oko-opt-in.XXXXXX")
  mv "$temporary" "$temporary.xctestrun"
  temporary="$temporary.xctestrun"
  trap 'rm -f "$temporary" "$temporary.permission-window"' EXIT
  if [[ "$mode" == native-cua-permission ]]; then
    export OKO_CUA_PERMISSION_FIXTURE="$temporary.permission-window"
    xcrun swiftc ComputerUse/tests/PermissionWindow.swift -o "$OKO_CUA_PERMISSION_FIXTURE"
  fi
  if [[ "$mode" == native-canvas ]]; then
    # The disposable front app the canvas panel must never take focus from.
    work="$derived/CanvasWorkWindow.app"
    mkdir -p "$work/Contents/MacOS"
    xcrun swiftc -O Tests/CanvasWorkWindow/main.swift -o "$work/Contents/MacOS/CanvasWorkWindow"
    cat > "$work/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.macvoicecompanion.canvas-work-window</string>
<key>CFBundleExecutable</key><string>CanvasWorkWindow</string>
<key>CFBundleName</key><string>CanvasWorkWindow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
    export OKO_CANVAS_WORK_WINDOW="$work"
  fi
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
        if flag == "OKO_RUN_BUNDLED_DRIVER_ACCEPTANCE":
            for key in ("OKO_CUA_NATIVE_PID", "OKO_CUA_NATIVE_WINDOW"):
                target["EnvironmentVariables"][key] = os.environ[key]
                target["TestingEnvironmentVariables"][key] = os.environ[key]
        if flag == "OKO_RUN_SCRIPT_HOST_ACCEPTANCE":
            for key in ("OKO_CUA_NATIVE_PID", "OKO_CUA_NATIVE_WINDOW", "OKO_CUA_NATIVE_FILE", "OKO_CUA_SCRIPT_FILE", "OKO_CUA_SCRIPT_RESULT"):
                if key in os.environ:
                    target["EnvironmentVariables"][key] = os.environ[key]
                    target["TestingEnvironmentVariables"][key] = os.environ[key]
        if flag in ("OKO_RUN_CUA_API_ACCEPTANCE", "OKO_RUN_CUA_MODEL_ACCEPTANCE"):
            target["EnvironmentVariables"]["OKO_CUA_SCRIPT_RESULT"] = os.environ["OKO_CUA_SCRIPT_RESULT"]
            target["TestingEnvironmentVariables"]["OKO_CUA_SCRIPT_RESULT"] = os.environ["OKO_CUA_SCRIPT_RESULT"]
        if flag == "OKO_RUN_APP_PERMISSION_ACCEPTANCE":
            for key in ("OKO_CUA_PERMISSION_FIXTURE", "OKO_CUA_SCRIPT_RESULT"):
                target["EnvironmentVariables"][key] = os.environ[key]
                target["TestingEnvironmentVariables"][key] = os.environ[key]
        if flag == "OKO_RUN_CANVAS_WEB_PROOF":
            for key in ("OKO_CANVAS_PROOF_RESULT", "OKO_CANVAS_WORK_WINDOW", "OKO_CANVAS_PROOF_CLICK_WAIT", "OKO_CANVAS_PROOF_CASES"):
                if key in os.environ:
                    target["EnvironmentVariables"][key] = os.environ[key]
                    target["TestingEnvironmentVariables"][key] = os.environ[key]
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
  if [[ "$mode" == native-canvas && -n "${OKO_CANVAS_PROOF_ONLY:-}" ]]; then
    selectors=("-only-testing:OkoTests/$suite/$OKO_CANVAS_PROOF_ONLY")
  fi
  timeouts=(-test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 120)
  if [[ "$mode" == native-canvas ]]; then
    timeouts=(-test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900)
  fi
  if [[ "$mode" == native-cua-model ]]; then
    timeouts=(-test-timeouts-enabled YES -default-test-execution-time-allowance 360 -maximum-test-execution-time-allowance 360)
  fi
  result=()
  if [[ "$mode" == native-cua-script || "$mode" == native-cua-permission || "$mode" == native-cua-api || "$mode" == native-cua-model ]]; then
    result=(-resultBundlePath "$OKO_CUA_SCRIPT_RESULT.xcresult")
  fi
  xcodebuild test-without-building \
    -xctestrun "$temporary" -destination 'platform=macOS,arch=arm64' \
    -parallel-testing-enabled NO \
    "${timeouts[@]}" \
    ${result[@]+"${result[@]}"} \
    "${selectors[@]}"
  if [[ "$mode" == native-cua-script || "$mode" == native-cua-permission || "$mode" == native-cua-api || "$mode" == native-cua-model ]]; then
    [[ -f "$OKO_CUA_SCRIPT_RESULT" ]] || { echo "No script result was written; a skipped test is not acceptance." >&2; exit 1; }
  fi
  if [[ "$mode" == native-ui ]]; then
    OKO_RUN_NATIVE_UI_TESTS=1 swift test --package-path Packages/Island \
      --filter 'testPreparationHostRetainsOpeningFade|testNotchlessTeardownReleasesTheHostedController|testMountedButtonUsesWriteResultAndOwnsResetAcrossPayloadAndRemoval'
  fi
else
  selectors=()
  if [[ "$mode" == automated ]]; then
    for suite in NativeDriverClientTests ComputerUseScriptTests ComputerUseAppPermissionTests ComputerUseAPITests ComputerUseModelTests; do
      selectors+=("-only-testing:OkoTests/$suite")
    done
    for suite in BackgroundCommandsTests BackgroundCommandWakeupsTests HarnessBackgroundLiveTests; do
      selectors+=("-only-testing:OkoTests/$suite")
    done
    for suite in NotchOnboardingTests SetupStepsPanelTests PrivacySettingsTests CanvasCoordinatorTests CanvasUserRequestTests VoiceModelInstallerTests VoiceModelDownloadTests InteractionRequestTests ResourcePermissionTests ResourcePermissionCoordinatorTests AudioDuckingCoordinatorTests AgentInstructionTests IslandIntegrationTests ModifierShortcutTests ModifierHotkeyMonitorTests ConversationSpeechPolicyTests SlashMenuNativeTests WindowContextTests ComposerInsertTests InsertHereHandlerTests AgentBlockScannerTests AgentBlockRouterTests OkoCallParserTests DisplayCoordinateMapperTests PointOnScreenHandlerTests KeyComboParserTests QuickActionHandlersTests HostActionLedgerTests MemoryStoreTests MemoryActionHandlerTests OkoAgentRuntimeMemoryTests OpenTargetTests HarnessOpenToolTests HarnessClipboardToolTests HarnessHostToolLoopTests SceneCaptureTests SidePanelSubmissionIntegrationTests SidePanelTests SidePanelComposerTests AgentModelSettingsTests AccountStoreTests ChatGPTAuthorizationTests ModelProviderTests ClaudeWireTests OpenAIProviderTests MathMarkdownTests AgentTimelineTests AgentConversationTests AgentCoordinatorTests AgentSteeringTests AgentNarrationAccumulatorTests ModelClientTests ModelStreamParserTests ModelSocketTests CommandRunnerTests CommandSandboxTests HarnessCommandTests HarnessWebSearchTests SkillCatalogTests HarnessPermissionTests HarnessCommandLiveTests HarnessRequestLiveTests OkoAgentRuntimeTests VoiceToAgentIntegrationTests StreamingVoiceControllerTests LiveTurnTests VoiceModelsTests AudioPipelineTests AudioTapIsolationTests MicrophoneCaptureTests ConversationMicrophoneTests VoiceCaptureLifecycleTests ParakeetTranscriberTests NativePanelIntegrationTests WorkspaceLifecycleIntegrationTests SpeechCoordinatorTests SpeechLatencyTests PhononSpeechProviderTests BoundedSpeechPhrasePlannerTests SpeechTextSegmenterTests SpokenResponseFormatterTests PCM16LittleEndianTests SpeechPlaybackGainTests; do
      selectors+=("-only-testing:OkoTests/$suite")
    done
  fi
  # A home folder of their own for the tests. In the real one they would write their
  # copy of the chat list over the one of the Oko this person uses.
  rm -rf "$derived/home"; mkdir -p "$derived/home"
  export TEST_RUNNER_CFFIXED_USER_HOME="$derived/home"
  # Some tests wait for drawing or for a clock. One that fails gets two more tries.
  options+=(-retry-tests-on-failure -test-iterations 3)
  if [[ "$mode" == all ]]; then
    part "Swift tests" xcodebuild test "${options[@]}" CODE_SIGNING_ALLOWED=NO
  else
    part "Swift tests" xcodebuild test "${options[@]}" "${selectors[@]}" CODE_SIGNING_ALLOWED=NO
  fi
fi

if [[ "$mode" == automated || "$mode" == all ]]; then
  # Recursive discovery includes feature-owned Python contracts and offline benchmark tests.
  # Native/service acceptance is opt-in in the Swift suites above.
  part "Python tests" python3 -B -m unittest discover -s Tests -p "test_*.py"
  part "driver embedding tests" python3 -B -m unittest discover -s ComputerUse/tests -p "test_native_driver_embedding.py"
  if (( ${#failed[@]} )); then
    printf 'Failed: %s\n' "${failed[@]}" >&2
    exit 1
  fi
fi
