#!/usr/bin/env bash
# Xcode runs this before signing the outer app. Also usable to stage standalone
# helpers by passing the destination directory and a SwiftPM scratch path.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
package="$root/Workers/Speech"
helpers="${1:?Pass the Contents/Helpers directory}"
scratch="${2:?Pass a writable SwiftPM scratch path}"
swift_options=(--package-path "$package" --scratch-path "$scratch" --only-use-versions-from-resolved-file -c release --arch arm64)
if [[ -n "${OKO_VOICE_SWIFTPM_ROOT:-}" ]]; then
  swift_options+=(--cache-path "$OKO_VOICE_SWIFTPM_ROOT/cache" --config-path "$OKO_VOICE_SWIFTPM_ROOT/config" --security-path "$OKO_VOICE_SWIFTPM_ROOT/security")
fi
# SwiftPM's nested manifest sandbox cannot start inside some build runners.
# This option affects SwiftPM only; the build still inherits its host sandbox.
if [[ "${OKO_VOICE_SWIFTPM_NO_NESTED_SANDBOX:-0}" == 1 ]]; then
  swift_options+=(--disable-sandbox -debug-info-format none)
fi
xcrun swift build "${swift_options[@]}" -j "${OKO_VOICE_BUILD_JOBS:-4}"
products="$(xcrun swift build "${swift_options[@]}" --show-bin-path)"
resource="$products/FluidAudio_LuxTtsG2pResources.bundle"
test -d "$resource"
mkdir -p "$helpers"

for worker in ParakeetWorker PhononWorker; do
  app="$helpers/$worker.app"
  contents="$app/Contents"
  mkdir -p "$contents/MacOS" "$contents/Resources"
  install -m 755 "$products/$worker" "$contents/MacOS/$worker"
  ditto "$resource" "$contents/Resources/$(basename "$resource")"
  cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${PRODUCT_BUNDLE_IDENTIFIER:-dev.macvoicecompanion.prototype}.$worker</string>
<key>CFBundleName</key><string>$worker</string>
<key>CFBundleExecutable</key><string>$worker</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
  if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES ]]; then
    identity="${EXPANDED_CODE_SIGN_IDENTITY:?Xcode did not resolve a signing identity for the speech helpers}"
    sign=(--force --sign "$identity")
    if [[ "${ENABLE_HARDENED_RUNTIME:-NO}" == YES ]]; then sign+=(--options runtime); fi
    if [[ "${EXPANDED_CODE_SIGN_IDENTITY_NAME:-}" == 'Developer ID Application:'* ]]; then sign+=(--timestamp); fi
    codesign "${sign[@]}" "$app"
  fi
done
