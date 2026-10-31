#!/usr/bin/env bash
# Stable development installation for local voice recognition engines.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
root="$HOME/Library/Application Support/Companion/Transcription/LocalASR"
mkdir -p "$root/bin"
command -v uv >/dev/null || { echo "Install uv first" >&2; exit 1; }
if [[ ! -x "$root/.venv/bin/python" ]]; then
    uv venv --python 3.11 "$root/.venv"
fi
uv pip install --python "$root/.venv/bin/python" 'mlx-audio==0.6.3' 'mlx==0.32.4'
cp "$repo/scripts/voice/qwen_transcribe.py" "$root/qwen_transcribe.py"

if [[ -n "${FLUIDAUDIO_CLI_SOURCE:-}" ]]; then
    release="$FLUIDAUDIO_CLI_SOURCE"
else
    source_dir="$root/FluidAudio"
    if [[ ! -d "$source_dir/.git" ]]; then
        git clone https://github.com/FluidInference/FluidAudio.git "$source_dir"
    fi
    git -C "$source_dir" fetch --depth 1 origin 16d0a17471f3da6083b44aaea4c07d1989239140
    git -C "$source_dir" checkout --detach 16d0a17471f3da6083b44aaea4c07d1989239140
    (cd "$source_dir" && swift build -c release --product fluidaudiocli -j 2)
    release="$source_dir/.build/release"
fi
test -x "$release/fluidaudiocli" || { echo "Missing FluidAudio executable" >&2; exit 1; }
cp "$release/fluidaudiocli" "$root/bin/fluidaudiocli"
for bundle in "$release"/*.bundle; do
    [[ -d "$bundle" ]] && ditto "$bundle" "$root/bin/$(basename "$bundle")"
done
swift build --package-path "$repo/scripts/voice/ParakeetWorker" -c release -j 2
native_release="$repo/scripts/voice/ParakeetWorker/.build/release"
cp "$native_release/CompanionParakeetWorker" "$root/bin/CompanionParakeetWorker"
for bundle in "$native_release"/*.bundle; do
    [[ -d "$bundle" ]] && ditto "$bundle" "$root/bin/$(basename "$bundle")"
done
# Validate the packaged Core ML engine and download/cache Parakeet Ultra now,
# rather than stalling the user's first voice interaction.
"$root/bin/fluidaudiocli" transcribe "$repo/Tests/Fixtures/LocalASR.wav" --model-version ultra > /dev/null
"$root/.venv/bin/python" - <<'PY'
from mlx_audio.stt import load
for name in ("mlx-community/Qwen3-ASR-0.6B-bf16", "mlx-community/Qwen3-ASR-1.7B-bf16"):
    load(name)
PY
echo "Ready: Parakeet Ultra and both Qwen3-ASR variants"
