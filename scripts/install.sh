#!/usr/bin/env bash
# Installs Oko, or updates the one that is there:
#
#   curl -fsSL https://withoko.com/install.sh | bash
#
# It needs no administrator password, changes nothing but Oko.app, and never touches ~/.oko, where
# chats, sign-in and voice models are.
#
#   which release is newest? ─► what is on this Mac?
#        no Oko                          ─► install
#        this Oko, older                 ─► replace it; its permissions stay
#        this Oko, the same or newer     ─► only open it
#        another one, self-built or old  ─► move it to the Trash, install; macOS asks for permissions again
#
# Oko is not checked by Apple (notarized) yet. A browser marks what it downloads and macOS then refuses to
# open it; curl sets no such mark. In its place, this script checks the file's hash and Oko's signature.
#
#   OKO_VERSION=0.2.0   install this version, also when a newer one is there
set -euo pipefail

releases="${OKO_RELEASES:-https://github.com/Veer376/oko/releases}"
needed_macos=15
needed_gb=2   # The app, its download and 768 MB of voice models.

# macOS ties permissions to this rule, so every release has to meet it. scripts/release.sh makes the signature.
bundle_id="com.withoko.oko"
requirement="identifier \"$bundle_id\" and certificate leaf = H\"523029402ec2a4e225f91bc223d94a82fb63b6cb\""

good() { printf '  ✓ %s\n' "$1"; }
stop() { printf '\n  ✗ %s\n' "$1" >&2; shift; [[ $# -eq 0 ]] || printf '    %s\n' "$@" >&2; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist" 2>/dev/null || true; }
is_release() { codesign --verify --strict -R="$requirement" "$1" 2>/dev/null; }
# True when version $1 is $2 or newer.
at_least() { [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" == "$1" ]]; }

check_mac() {
  local macos free
  [[ "$(uname -s)" == Darwin ]] || stop "Oko runs on a Mac only."
  [[ "$(id -u)" -ne 0 ]] || stop "Run this without sudo. Oko belongs to your own account."
  [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == 1 ]] ||
    stop "This Mac has an Intel processor." "Oko needs Apple silicon: M1 or newer."
  macos="$(sw_vers -productVersion)"
  [[ "${macos%%.*}" -ge $needed_macos ]] || stop "macOS $macos is too old." "Oko needs macOS $needed_macos or newer."
  free="$(df -g "$HOME" | awk 'NR == 2 { print $4 }')"
  [[ "$free" -ge $needed_gb ]] || stop "Only $free GB free on this disk." "Oko needs $needed_gb GB."
}

newest_version() {
  local page
  page="$(curl -fsSLI --retry 2 -o /dev/null -w '%{url_effective}' "$releases/latest")" ||
    stop "GitHub does not answer, so nothing was changed." "Check your connection and run the command again."
  [[ "$page" == */tag/v* ]] || stop "There is no release to install yet. Nothing was changed."
  printf '%s' "${page##*/tag/v}"
}

# An Oko that is there stays where it is. A new one goes to /Applications, or to the
# person's own Applications folder on a Mac somebody else looks after.
folder_for_app() {
  local folder
  for folder in ${OKO_APPLICATIONS:+"$OKO_APPLICATIONS"} /Applications "$HOME/Applications"; do
    if [[ -d "$folder/Oko.app" || -n "${OKO_APPLICATIONS:-}" ]]; then printf '%s' "$folder"; return; fi
  done
  if [[ -w /Applications ]]; then printf '/Applications'; else printf '%s' "$HOME/Applications"; fi
}

# Asks every open Oko to quit, wherever it was started from, and prints how many are still there.
# All copies share ~/.oko and the ⌘⌥ keys, so two must never run together.
ask_oko_to_quit() {
  osascript -l JavaScript -e '
    ObjC.import("AppKit");
    const open = $.NSWorkspace.sharedWorkspace.runningApplications.js.filter((app) =>
      !app.bundleURL.isNil() && app.bundleURL.lastPathComponent.js === "Oko.app");
    open.forEach((app) => app.terminate);
    open.length' 2>/dev/null || echo 0
}

close_oko() {
  local waited=0
  [[ "$(ask_oko_to_quit)" != 0 ]] || return 0
  while [[ "$(ask_oko_to_quit)" != 0 ]]; do
    waited=$((waited + 1))
    [[ $waited -lt 20 ]] || stop "Oko is still open, so nothing was changed." "Quit it from its menu, then run the command again."
    sleep 0.5
  done
  good "Closed the Oko that was open"
}

download() {
  local url="$releases/download/v$1" show=-s
  if [[ -t 2 ]]; then show='-#'; fi
  curl -fL $show --retry 2 -o "$work/Oko.zip" "$url/Oko.zip" && curl -fsSL --retry 2 -o "$work/Oko.zip.sha256" "$url/Oko.zip.sha256" ||
    stop "Oko $1 could not be downloaded, so nothing was changed." "Check your connection and run the command again."
  [[ "$(shasum -a 256 "$work/Oko.zip" | cut -d' ' -f1)" == "$(cut -d' ' -f1 "$work/Oko.zip.sha256")" ]] ||
    stop "The download is damaged, so nothing was changed." "Run the command again."
  mkdir "$work/new"
  ditto -x -k "$work/Oko.zip" "$work/new"
  is_release "$work/new/Oko.app" || stop "This file is not signed by Oko, so it was not installed." \
    "Please tell us: https://github.com/Veer376/oko/security/advisories/new"
  good "Downloaded and checked"
}

# The old app leaves only when the new one is ready, and comes back if the new one cannot take its place.
put_in_place() {
  local app="$1" old="$work/old.app"
  mkdir -p "$(dirname "$app")"
  if [[ -d "$app" ]]; then
    mv "$app" "$old" 2>/dev/null || stop "macOS did not let this window replace $app." \
      "Move it to the Trash yourself and run the command again." \
      "Or allow it: System Settings, Privacy & Security, App Management."
  fi
  if ! mv "$work/new/Oko.app" "$app"; then
    if [[ -d "$old" ]]; then mv "$old" "$app"; fi
    stop "Oko could not be put into $(dirname "$app"). Nothing was changed."
  fi
}

main() {
  local version app before="" kind=new other_id=""
  printf '\nOko\n'
  check_mac
  version="${OKO_VERSION:-$(newest_version)}"
  app="$(folder_for_app)/Oko.app"

  if [[ -d "$app" ]]; then
    before="$(plist "$app" CFBundleShortVersionString)"
    if ! is_release "$app"; then
      kind=other
      other_id="$(plist "$app" CFBundleIdentifier)"
    elif [[ -z "${OKO_VERSION:-}" ]] && at_least "$before" "$version"; then
      good "Oko $before is here already, and it is the newest"
      open "$app"
      return
    else
      kind=update
    fi
  fi

  # Said while nothing has changed yet, because no permission window of macOS says either of them.
  printf '  With everything you ask by voice, Oko sends a picture of your whole screen.\n'
  printf '  Oko can run commands on your Mac without asking first.\n'

  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  download "$version"
  close_oko
  put_in_place "$app"

  case $kind in
    new) good "Oko $version is in $(dirname "$app")" ;;
    update) good "Updated from $before to $version. Your chats, sign-in and permissions stay" ;;
    other)
      if mv "$work/old.app" "$HOME/.Trash/Oko ${before:-old} $(date +%H.%M.%S).app" 2>/dev/null; then
        good "Oko $version is in $(dirname "$app"). The one you had is in the Trash"
      else
        good "Oko $version took the place of the one you had"
      fi
      # The old one's answers do not count for this one, but would still show as "Oko, on" in System Settings.
      if [[ -n "$other_id" ]]; then tccutil reset All "$other_id" >/dev/null 2>&1 || true; fi
      printf '    Your chats and voice models stay. macOS asks for the permissions once more.\n' ;;
  esac

  if open "$app" 2>/dev/null; then
    printf '\nOko is opening. Look at the top of your screen.\n'
  else
    printf '\nOpen Oko from %s.\n' "$(dirname "$app")"
  fi
  [[ $kind == update ]] || printf 'To update later, run the same command again.\n'
}

# The last line, so that a download that breaks off runs nothing.
main
