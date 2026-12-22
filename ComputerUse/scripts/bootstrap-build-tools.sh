#!/bin/bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
export RUSTUP_HOME="$ROOT/tools/rustup"
export CARGO_HOME="$ROOT/tools/cargo"
export RUSTUP_TOOLCHAIN=1.99.1
# Everything stays in this folder, so a Rust that is already on the Mac is no conflict.
export RUSTUP_INIT_SKIP_PATH_CHECK=yes
mkdir -p "$ROOT/tools"
if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
  installer="$ROOT/tools/rustup-init"
  curl --fail --location --proto '=https' --tlsv1.2 \
    'https://static.rust-lang.org/rustup/archive/1.29.1/aarch64-apple-darwin/rustup-init' \
    --output "$installer"
  printf '%s  %s\n' 'ec1b9233e7f72990ecd8e62063fa7f6c3dfc2bec8e97f88bff165f9100ac696a' "$installer" | shasum -a 256 --check
  chmod 700 "$installer"
  "$installer" -y --no-modify-path --profile minimal --default-toolchain 1.99.1
fi
"$CARGO_HOME/bin/rustup" toolchain install 1.99.1 --profile minimal
"$CARGO_HOME/bin/rustc" --version
