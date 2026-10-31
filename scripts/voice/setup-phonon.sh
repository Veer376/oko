#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
package="$root/scripts/voice/ParakeetWorker"
destination="$HOME/Library/Application Support/Companion/Speech/phonon/bin"
model="$HOME/.cache/fluidaudio/Models/pocket-tts/phonon/phonon-31m-en"

if [[ ! -d "$model" ]]; then
  echo "Phonon model cache is missing. Provision its Core ML model before using Companion." >&2
  exit 1
fi

swift build --package-path "$package" -c release -j 2 --product CompanionPhononWorker
binary="$package/.build/release/CompanionPhononWorker"
test -x "$binary"
mkdir -p "$destination"
install -m 755 "$binary" "$destination/.CompanionPhononWorker.new"
mv -f "$destination/.CompanionPhononWorker.new" "$destination/CompanionPhononWorker"
for bundle in "$package"/.build/release/FluidAudio_*.bundle; do
  [[ -d "$bundle" ]] || continue
  ditto "$bundle" "$destination/$(basename "$bundle")"
done
echo "Phonon worker installed: $destination/CompanionPhononWorker"
