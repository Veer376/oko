#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
[[ "${COMPANION_UPSTREAM_NATIVE_E2E:-}" == 1 ]] || { echo "Explicit COMPANION_UPSTREAM_NATIVE_E2E=1 authorization is required." >&2; exit 2; }
for tool in xcodegen xcodebuild python3; do
  command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 2; }
done
export COMPANION_CUA_UPSTREAM_EXECUTABLE="${COMPANION_CUA_UPSTREAM_EXECUTABLE:-/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local}"
derived="${COMPANION_UPSTREAM_TEST_DERIVED_DATA:-${TMPDIR:-/tmp/}companion-upstream-native-derived-data}"
python3 - "$derived" <<'PY'
import os, pathlib, stat, sys
for key in ("COMPANION_CUA_TEST_NODE", "COMPANION_CUA_TEST_SERVER", "COMPANION_CUA_UPSTREAM_EXECUTABLE", "COMPANION_CUA_UPSTREAM_SOCKET"):
    value = os.environ.get(key, "")
    p = pathlib.Path(value)
    if not value or not p.is_absolute() or not p.exists():
        raise SystemExit(f"Supply an existing absolute {key}")
    if key.endswith("SOCKET"):
        if not stat.S_ISSOCK(p.stat().st_mode):
            raise SystemExit(f"{key} must be the dedicated running Driver socket")
    elif not p.is_file() or (key != "COMPANION_CUA_TEST_SERVER" and not os.access(p, os.X_OK)):
        raise SystemExit(f"Invalid executable/server file: {key}")
for key in ("COMPANION_UPSTREAM_FIXTURE_PID", "COMPANION_UPSTREAM_FIXTURE_WINDOW"):
    value = os.environ.get(key, "")
    if not value.isdecimal() or int(value) <= 0:
        raise SystemExit(f"Supply a positive integer {key}")
if not pathlib.Path(sys.argv[1]).is_absolute():
    raise SystemExit("Derived-data path must be absolute")
PY

# Caller owns the signed Driver and fixture; this runner changes neither.
xcodegen generate --spec project.yml
xcodebuild build-for-testing -project MacVoiceCompanion.xcodeproj -scheme MacVoiceCompanion \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$derived" \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
products="$derived/Build/Products"
original=$(find "$products" -maxdepth 1 -name 'MacVoiceCompanion*.xctestrun' -print -quit)
[[ -n "$original" ]] || { echo "No generated XCTest run plan." >&2; exit 1; }
temporary=$(mktemp "$products/.companion-upstream-native.XXXXXX.xctestrun")
trap 'rm -f "$temporary"' EXIT
python3 - "$original" "$temporary" <<'PY'
import os, plistlib, sys
with open(sys.argv[1], "rb") as f:
    plan = plistlib.load(f)
keys = ("COMPANION_UPSTREAM_NATIVE_E2E", "COMPANION_CUA_TEST_NODE", "COMPANION_CUA_TEST_SERVER",
        "COMPANION_CUA_UPSTREAM_EXECUTABLE", "COMPANION_CUA_UPSTREAM_SOCKET",
        "COMPANION_UPSTREAM_FIXTURE_PID", "COMPANION_UPSTREAM_FIXTURE_WINDOW")
optional = ("COMPANION_UPSTREAM_SELECTION_DIR",)
for configuration in plan["TestConfigurations"]:
    for target in configuration.get("TestTargets", []):
        for field in ("EnvironmentVariables", "TestingEnvironmentVariables"):
            target.setdefault(field, {}).update({key: os.environ[key] for key in keys})
            target[field].update({key: os.environ[key] for key in optional if key in os.environ})
            target[field]["CUA_DRIVER_MCP_ENVELOPES"] = "1"
with open(sys.argv[2], "wb") as f:
    plistlib.dump(plan, f)
PY
xcodebuild test-without-building -xctestrun "$temporary" -destination 'platform=macOS,arch=arm64' \
  -parallel-testing-enabled NO \
  -only-testing:MacVoiceCompanionTests/ComputerUseUpstreamRuntimeSmokeTests \
  -only-testing:MacVoiceCompanionTests/ComputerUseTextSelectionTests
