#!/bin/bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
export RUSTUP_HOME="$ROOT/tools/rustup"
export CARGO_HOME="$ROOT/tools/cargo"
export RUSTUP_TOOLCHAIN=1.99.1
export MACOSX_DEPLOYMENT_TARGET=14.0
export CARGO_TARGET_DIR="$ROOT/build/native"
python3 "$ROOT/scripts/prepare-sources.py"
python3 "$ROOT/scripts/native_build_manifest.py" --begin
"$CARGO_HOME/bin/cargo" build --locked --release \
  --manifest-path "$ROOT/vendor/veer376-cua/libs/cua-driver/rust/Cargo.toml" -p cua-driver
python3 "$ROOT/scripts/native_build_manifest.py" --finish
