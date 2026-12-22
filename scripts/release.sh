#!/usr/bin/env bash
# Builds the Oko that scripts/install.sh installs, and with --publish puts it on GitHub.
#
#   scripts/release.sh             ─► dist/Oko.zip, dist/Oko.zip.sha256
#   scripts/release.sh --publish   ─► the same, then the tag and the release v<MARKETING_VERSION>
#
#   Oko-release.p12 ─► a keychain for this run only ─► Xcode signs Oko and its helpers ─► checks ─► zip
#
# Only the maintainer has the key. macOS ties a user's permissions to its certificate, so a release signed with
# another one makes every user give them again. To make a first key, see docs/BUILDING.md#publish-a-release.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
key="${OKO_RELEASE_KEY:-$HOME/.config/oko-release}"   # Oko-release.p12 and its password, in a private folder.
repository=Veer376/oko
publish=no
[[ "${1:-}" != --publish ]] || publish=yes

fail() { printf 'error: %s\n' "$1" >&2; exit 1; }
setting() { sed -n "s/^ *$1: *//p" project.yml | head -1; }

version="$(setting MARKETING_VERSION)"
bundle_id="$(sed -n 's/^bundle_id="\(.*\)"$/\1/p' scripts/install.sh)"
certificate="$(sed -n 's/^requirement=.*H\\"\([0-9a-f]\{40\}\)\\".*/\1/p' scripts/install.sh)"
[[ -n "$version" && -n "$bundle_id" && -n "$certificate" ]] || fail "The version, bundle ID or certificate was not found."
[[ -f "$key/Oko-release.p12" && -f "$key/password" ]] || fail "The release key is not in $key."
[[ -z "$(git status --porcelain)" ]] || fail "Commit your changes first, so the release matches its source."
if [[ $publish == yes ]]; then
  git fetch -q origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "Publish from the main that is on GitHub."
  ! gh release view "v$version" -R "$repository" >/dev/null 2>&1 || fail "v$version exists. Raise MARKETING_VERSION in project.yml."
fi

# Xcode finds a certificate only in a keychain of the search list. Both are put back at the end.
work="$(mktemp -d)"
keychain="$work/release.keychain-db"
keychain_password="$(uuidgen)"
before=()
while IFS= read -r line; do before+=("$line"); done < <(security list-keychains -d user | sed 's/^ *"\(.*\)"$/\1/')
clean_up() {
  security list-keychains -d user -s "${before[@]}"
  security delete-keychain "$keychain" 2>/dev/null || true
  rm -rf "$work"
}
trap clean_up EXIT
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$key/Oko-release.p12" -k "$keychain" -P "$(cat "$key/password")" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "${before[@]}"

derived="$root/build/release"
app="$derived/Build/Products/Release/Oko.app"
rm -rf "$app"
mkdir -p build   # A fresh clone has none, and the log goes there.
echo "Building Oko $version"
xcodebuild -project Oko.xcodeproj -scheme Oko -configuration Release -derivedDataPath "$derived" \
  OKO_BUNDLE_ID="$bundle_id" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$certificate" DEVELOPMENT_TEAM= \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build > "$root/build/release.log" 2>&1 ||
  { grep -E "error:|BUILD FAILED" "$root/build/release.log" | head -20 >&2; fail "The build stopped. All of it is in build/release.log."; }

# What install.sh checks on the user's Mac, and what nobody would notice until then.
codesign --verify --deep --strict -R="identifier \"$bundle_id\" and certificate leaf = H\"$certificate\"" "$app"
for part in "$app"/Contents/Helpers/*; do
  codesign --verify --strict -R="certificate leaf = H\"$certificate\"" "$part" || fail "$(basename "$part") is not signed with the release key."
done
! codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q get-task-allow || fail "This build lets other programs debug it."
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]] || fail "The app carries another version."
! grep -rqaF "$HOME/" "$app" || fail "The app contains paths of your home folder. Build it in a clone outside it, for example in /private/tmp."

mkdir -p dist
rm -f dist/Oko.zip dist/Oko.zip.sha256
ditto -c -k --keepParent "$app" dist/Oko.zip
(cd dist && shasum -a 256 Oko.zip > Oko.zip.sha256)
echo "dist/Oko.zip, $(du -h dist/Oko.zip | cut -f1 | tr -d ' '), Oko $version from $(git rev-parse --short HEAD)"

if [[ $publish == yes ]]; then
  gh release create "v$version" dist/Oko.zip dist/Oko.zip.sha256 -R "$repository" --target "$(git rev-parse HEAD)" \
    --title "Oko $version" --generate-notes
fi
