#!/usr/bin/env bash
# Gets a fresh clone ready to build. Safe to run again: finished steps are kept or take seconds.
# It never uses sudo and installs nothing outside this folder. A missing tool is named, not installed.
#
#   check this Mac ─► Configuration/Local.xcconfig ─► Oko.xcodeproj ─► ComputerUse/build/native
#   (all problems      (who signs; an existing        (xcodegen)        (the pinned driver;
#    in one list)       file is never replaced)                          minutes the first time)
set -euo pipefail

usage() {
  cat >&2 <<'TEXT'
scripts/setup.sh                      sign with the Apple Development certificate on this Mac
scripts/setup.sh --team ABCDE12345    choose one, when there are several
scripts/setup.sh --no-account         sign without an Apple account
TEXT
  exit 2
}

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

local_config="Configuration/Local.xcconfig"
installed_app="/Applications/Oko.app"
needed_macos=15
needed_sdk=27     # AVReadOnlyAudioPCMBuffer, used by MicrophoneCapture.swift, first appears here.
needed_node=18    # bundle.mjs uses the built-in fetch.
needed_gb=8       # A full build takes about 6.

team="" account=yes
while [[ $# -gt 0 ]]; do
  case "$1" in
    --team) [[ "${2:-}" =~ ^[A-Z0-9]{10}$ ]] || usage; team="$2"; shift 2 ;;
    --no-account) account=no; shift ;;
    *) usage ;;
  esac
done
[[ -z "$team" || "$account" == yes ]] || usage

problems=0
good() { printf '  ✓ %s\n' "$1"; }
bad() { printf '  ✗ %s\n' "$1"; shift; printf '      %s\n' "$@"; problems=$((problems + 1)); }
stop_on_problems() {
  [[ $problems -eq 0 ]] || { printf '\n%sFix the lines with ✗, then run scripts/setup.sh again.\n' "${1:-}"; exit 1; }
}
major() { printf '%s' "${1%%.*}"; }

check_mac() {
  local macos sdk xcode free
  macos="$(sw_vers -productVersion)"
  if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != 1 ]]; then
    bad "This Mac has an Intel processor" "Oko's voice models and its driver need Apple Silicon (M1 or newer)."
  elif [[ "$(major "$macos")" -lt $needed_macos ]]; then
    bad "macOS $macos is too old" "Oko needs macOS $needed_macos or newer."
  else
    good "Apple Silicon, macOS $macos"
  fi

  if ! xcode="$(xcodebuild -version 2>&1)"; then
    bad "Xcode is missing, or the command line does not use it" \
      "Get Xcode $needed_sdk or newer: https://developer.apple.com/xcode/" \
      "If you have it: sudo xcode-select --switch /Applications/Xcode.app"
  elif ! xcodebuild -license check >/dev/null 2>&1; then
    bad "Xcode's licence is not accepted yet" "Open Xcode once and agree to it."
  elif sdk="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null)"; [[ "$(major "${sdk:-0}")" -lt $needed_sdk ]]; then
    bad "${xcode%%$'\n'*} is too old" \
      "Oko needs the macOS $needed_sdk SDK, which comes with Xcode $needed_sdk: https://developer.apple.com/xcode/"
  else
    good "${xcode%%$'\n'*}"
  fi

  free="$(df -g . | awk 'NR == 2 { print $4 }')"
  if [[ "$free" -ge $needed_gb || -f ComputerUse/build/native/manifest.json ]]; then
    good "$free GB free on this disk"
  else
    bad "Only $free GB free on this disk" "A full build takes about 6 GB. Have $needed_gb GB free."
  fi
}

node_path=""   # Set only when Xcode would not find Node.js by itself: it reads no shell profile.
check_tools() {
  local node version="0"
  if command -v xcodegen >/dev/null; then
    good "XcodeGen $(xcodegen --version | awk '{ print $NF }')"
  else
    bad "XcodeGen is missing. It writes Oko.xcodeproj from project.yml" "brew install xcodegen" \
      "Without Homebrew: https://github.com/yonaskolb/XcodeGen#installing"
  fi
  if node="$(command -v node)"; then version="$("$node" --version)"; version="${version#v}"; fi
  if [[ "$(major "$version")" -lt $needed_node ]]; then
    bad "Node.js $needed_node or newer is missing. It packs the page Oko draws on" "brew install node" \
      "Without Homebrew: https://nodejs.org"
    return
  fi
  good "Node.js $version"
  case "$node" in
    /opt/homebrew/bin/node | /usr/local/bin/node) ;;
    *) node_path="$("$node" -p process.execPath)" ;;
  esac
}

# One line for each certificate on this Mac: its team, a tab, its name.
certificates() {
  security find-identity -v -p codesigning | sed -n 's/^.*) \([0-9A-F]\{40\}\) "\(Apple Development: .*\)"$/\1 \2/p' |
    while read -r hash name; do
      security find-certificate -a -Z -p -c "$name" |
        awk -v hash="$hash" '/^SHA-1 hash:/ { mine = ($3 == hash) } mine && /^-----BEGIN/, /^-----END/' |
        /usr/bin/openssl x509 -noout -subject -nameopt multiline |
        awk -v name="$name" '/organizationalUnitName/ { print $3 "\t" name }'
    done
}

installed() { { codesign -dvv "$installed_app" 2>&1 || true; } | sed -n "s/^$1=//p"; }

# Finds who signs, in this order. Two certificates and no hint: the person chooses.
#   the file that is there ─► the main checkout's file, in a worktree ─► --no-account
#   ─► the identity of the Oko installed on this Mac ─► --team ─► the only certificate
write_signing() {
  local known="" bundle_id main_checkout installed_team
  if [[ -f "$local_config" ]]; then
    good "$local_config is there and stays as it is. Delete it to choose again"
    return
  fi
  main_checkout="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || echo ./.git)")"
  if [[ -z "$team" && "$account" == yes && -f "$main_checkout/$local_config" ]]; then
    cp "$main_checkout/$local_config" "$local_config"
    good "Copied $local_config from $main_checkout"
    return
  fi

  bundle_id="dev.oko.$(id -un | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-')"
  if [[ "$account" == yes ]]; then
    known="$(certificates || true)"
    installed_team="$(installed TeamIdentifier)"
    if [[ -n "$installed_team" && ( -z "$team" || "$team" == "$installed_team" ) ]] &&
      grep -q "^$installed_team"$'\t' <<<"$known"; then
      team="$installed_team"
      bundle_id="$(installed Identifier)"
      good "Same identity as $installed_app, so macOS keeps the permissions you gave it"
    elif [[ -z "$known" ]]; then
      bad "No Apple Development certificate on this Mac" \
        "A free Apple account is enough. In Xcode: Settings, Accounts, add it, Manage Certificates," \
        "+, Apple Development. Then run scripts/setup.sh again." \
        "Or go on without an account: scripts/setup.sh --no-account" \
        "macOS then asks for Oko's permissions again after every build."
    elif [[ -n "$team" ]]; then
      grep -q "^$team"$'\t' <<<"$known" || bad "No Apple Development certificate of team $team. This Mac has:" "$known"
    elif [[ "$(grep -c . <<<"$known")" -eq 1 ]]; then
      team="${known%%$'\t'*}"
    else
      bad "Several certificates. Choose a team, for example: scripts/setup.sh --team ${known%%$'\t'*}" "$known"
    fi
    stop_on_problems "Nothing was changed. "
  fi

  {
    echo "// Written by scripts/setup.sh. Local.xcconfig.example explains each line."
    echo "OKO_BUNDLE_ID = $bundle_id"
    if [[ "$account" == yes ]]; then echo "DEVELOPMENT_TEAM = $team"; else echo "CODE_SIGN_IDENTITY = -"; fi
  } > "$local_config"
  good "Wrote $local_config: ${team:-no Apple account}, $bundle_id"
}

tell_xcode_where_node_is() {
  if [[ -n "$node_path" ]] && ! grep -q '^OKO_NODE' "$local_config"; then
    echo "OKO_NODE = $node_path" >> "$local_config"
    good "Added your Node.js to it: $node_path"
  fi
}

write_project() {
  local notes
  # Without the variable XcodeGen writes two groups of files in a random order, and git shows a change.
  if ! notes="$(SWIFT_DETERMINISTIC_HASHING=1 xcodegen generate --spec project.yml --quiet 2>&1)"; then
    bad "XcodeGen stopped" "$notes"
  elif [[ "$notes" == *"settings found"* ]]; then
    # XcodeGen reports success in this case too, but the project it wrote does not build.
    bad "$(command -v xcodegen) does not find its own settings files" \
      "They are in share/xcodegen, next to the bin folder it was installed in." \
      "Install it again: brew reinstall xcodegen"
  else
    good "Oko.xcodeproj"
  fi
  stop_on_problems
}

echo "This Mac and its tools"
check_mac
check_tools
stop_on_problems "Nothing was changed. "

printf '\nWho signs Oko\n'
write_signing
tell_xcode_where_node_is

printf '\nThe Xcode project\n'
write_project

printf '\nThe computer-use driver: about 5 minutes and 2.5 GB the first time, all inside ComputerUse/\n'
printf 'Its own copy of Rust goes in there too, so ignore what Rust says about your PATH.\n'
bash ComputerUse/scripts/bootstrap-build-tools.sh
bash ComputerUse/scripts/build-native.sh

cat <<'TEXT'

Ready. Open Oko.xcodeproj, choose the Oko scheme and press ⌘R. Or in the terminal:
  xcodebuild -project Oko.xcodeproj -scheme Oko -derivedDataPath build/xcode build
  open build/xcode/Build/Products/Debug/Oko.app
TEXT
