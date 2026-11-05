#!/usr/bin/env bash
# Headless, opt-in Companion Codex -> signed CUA -> disposable fixture acceptance.
# Does not open the user's panel, touch the installed runtime profile, or use ~/.codex.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"

if [[ "${COMPANION_P3_AGENT_E2E:-}" != 1 ]]; then
  echo 'Set COMPANION_P3_AGENT_E2E=1 for a live signed-fixture run; no native input was issued.' >&2
  exit 2
fi
[[ -n "${COMPANION_P3_ORACLE:-}" && -d "${COMPANION_P3_ORACLE}" ]] || { echo 'Supply an existing disposable fixture oracle directory in COMPANION_P3_ORACLE.' >&2; exit 2; }
[[ -n "${COMPANION_P3_OUTPUT:-}" ]] || { echo 'Supply a fresh private output directory in COMPANION_P3_OUTPUT.' >&2; exit 2; }

export COMPANION_P3_NODE="${COMPANION_P3_NODE:-$(command -v node)}"
export COMPANION_P3_SERVER="${COMPANION_P3_SERVER:-$root/ComputerUse/dist/server.js}"
export COMPANION_P3_DESKTOP_LEASE="${COMPANION_P3_DESKTOP_LEASE:-$HOME/Library/Application Support/CompanionComputerUse/desktop-control.lock}"
export COMPANION_P3_SCENARIO="${COMPANION_P3_SCENARIO:-click-a}"

python3 - <<'PY'
import os, pathlib, json
root=pathlib.Path(os.environ['COMPANION_P3_ORACLE'])
out=pathlib.Path(os.environ['COMPANION_P3_OUTPUT'])
state=json.loads((root/'state.json').read_text())
assert int(state['pid'])>0 and len(state['windows'])>=2, 'invalid fixture state'
assert out.is_absolute() and not out.is_symlink(), 'output must be an absolute private directory'
assert root.resolve()!=out.resolve() and not root.resolve().is_relative_to(out.resolve()), 'output cannot overwrite oracle'
assert not out.exists() or not any(out.iterdir()), 'output must be fresh/empty (no evidence overwrite)'
assert pathlib.Path(os.environ['COMPANION_P3_NODE']).is_file()
assert pathlib.Path(os.environ['COMPANION_P3_SERVER']).is_file()
assert pathlib.Path(os.environ['COMPANION_P3_DESKTOP_LEASE']).parent.is_dir()
out.mkdir(parents=True,mode=0o700,exist_ok=True)
print('Signed fixture oracle:',root,'fixture PID:',state['pid'])
print('Private diagnostic output:',out)
PY

command -v xcodegen >/dev/null || { echo 'xcodegen is required' >&2; exit 2; }
command -v xcodebuild >/dev/null || { echo 'Xcode is required' >&2; exit 2; }
derived="${COMPANION_P3_DERIVED_DATA:-${TMPDIR:-/tmp/}companion-p3-programmatic-derived}"
# Worktrees may not contain developer-local, untracked voice assets. Read the
# main checkout's existing Resources without changing or copying those assets.
temporary_resources=false
if [[ ! -e "$root/Resources" ]]; then
  common="$(git rev-parse --path-format=absolute --git-common-dir)"
  main_checkout="$(dirname "$common")"
  [[ -d "$main_checkout/Resources" && ! -e "$root/Resources" ]] || { echo 'Resources unavailable in this worktree' >&2; exit 2; }
  ln -s "$main_checkout/Resources" "$root/Resources"
  temporary_resources=true
fi
cleanup() {
  if [[ "${temporary_resources}" == true && -L "$root/Resources" ]]; then rm "$root/Resources"; fi
  if [[ -n "${temporary:-}" && -f "$temporary" ]]; then rm "$temporary"; fi
}
trap cleanup EXIT
if [[ "${COMPANION_P3_USE_EXISTING_BUILD:-}" == 1 ]]; then
  # For fixed-candidate repeatability campaigns, never rebuild between trials.
  [[ -x "$derived/Build/Products/Debug/MacVoiceCompanion.app/Contents/MacOS/MacVoiceCompanion" ]] || {
    echo 'Pinned XCTest candidate is absent; build it first.' >&2; exit 2;
  }
else
  xcodegen generate --spec project.yml
  xcodebuild build-for-testing -project MacVoiceCompanion.xcodeproj -scheme MacVoiceCompanion \
    -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
fi

original="$(find "$derived/Build/Products" -maxdepth 1 -name 'MacVoiceCompanion*.xctestrun' -print -quit)"
[[ -n "$original" ]] || { echo 'Missing XCTest plan' >&2; exit 1; }
temporary_base="$(mktemp "$derived/Build/Products/.p3-agent-XXXXXXXX")"
temporary="$temporary_base.xctestrun"
mv "$temporary_base" "$temporary"
python3 - "$original" "$temporary" <<'PY'
import os,plistlib,sys
with open(sys.argv[1],'rb') as f: plan=plistlib.load(f)
keys=('COMPANION_P3_AGENT_E2E','COMPANION_P3_ORACLE','COMPANION_P3_OUTPUT','COMPANION_P3_NODE','COMPANION_P3_SERVER','COMPANION_P3_DESKTOP_LEASE')
keys+=('COMPANION_P3_SCENARIO',)
for configuration in plan['TestConfigurations']:
 for target in configuration.get('TestTargets',[]):
  for field in ('EnvironmentVariables','TestingEnvironmentVariables'):
   target.setdefault(field,{}).update({k:os.environ[k] for k in keys})
with open(sys.argv[2],'wb') as f:plistlib.dump(plan,f)
PY

allowance=155
if [[ "$COMPANION_P3_SCENARIO" == stop-inflight-fresh-a ]]; then allowance=235; fi
xcodebuild test-without-building -xctestrun "$temporary" -destination 'platform=macOS,arch=arm64' \
  -parallel-testing-enabled NO \
  -only-testing:MacVoiceCompanionTests/CompanionProgrammaticAgentE2ETests \
  -test-timeouts-enabled YES -default-test-execution-time-allowance "$allowance" -maximum-test-execution-time-allowance "$allowance"
