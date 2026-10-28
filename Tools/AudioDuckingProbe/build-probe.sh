#!/usr/bin/env bash
set -euo pipefail

probe_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
probe_scratch="${TMPDIR:-/tmp/}companion-ducking-probe-build"
probe_cache="${TMPDIR:-/tmp/}companion-ducking-probe-cache"
probe_identity=""
if [[ $# -gt 0 ]]; then
  [[ $# -eq 2 && "$1" == --identity && -n "$2" ]] || {
    echo 'Usage: build-probe.sh [--identity "existing signing identity"]' >&2; exit 2;
  }
  probe_identity="$2"
fi
export CLANG_MODULE_CACHE_PATH="$probe_cache/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$probe_cache/modules"
probe_options=(--package-path "$probe_root" --scratch-path "$probe_scratch"
  --cache-path "$probe_cache/packages" --config-path "$probe_cache/config"
  --security-path "$probe_cache/security" --disable-sandbox -c release)
swift build "${probe_options[@]}"
probe_binary_dir=$(swift build "${probe_options[@]}" --show-bin-path)
probe_output=$(mktemp -d "${TMPDIR:-/tmp/}companion-ducking-bundle.XXXXXX")
probe_bundle="$probe_output/AudioDuckingProbe.app"
mkdir -p "$probe_bundle/Contents/MacOS"
cp "$probe_binary_dir/AudioDuckingProbe" "$probe_bundle/Contents/MacOS/AudioDuckingProbe"
cat > "$probe_bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.macvoicecompanion.audio-ducking-probe</string>
<key>CFBundleExecutable</key><string>AudioDuckingProbe</string>
<key>CFBundleName</key><string>Audio Ducking Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.2</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSAudioCaptureUsageDescription</key><string>This test lowers other apps' audio during simulated recording and speech. Audio is processed only in memory; nothing is recorded or uploaded.</string>
</dict></plist>
PLIST
if [[ -n "$probe_identity" ]]; then
  codesign --force --sign "$probe_identity" "$probe_bundle"
  codesign --verify --strict "$probe_bundle"
fi
echo "Prepared (not launched): $probe_bundle"
