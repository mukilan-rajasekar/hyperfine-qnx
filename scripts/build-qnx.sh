#!/usr/bin/env bash
# Link hyperfine for QNX 8.0 with qcc (after scripts/setup.sh and scripts/install-sdp.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDP_DIR="${SDP_DIR:-$HOME/qnx800}"
source "$HOME/.cargo/env"
set +u; source "$SDP_DIR/qnxsdp-env.sh"; set -u
which qcc ntox86_64-ar
mkdir -p "$ROOT/hyperfine/.cargo"
cp "$ROOT/qnx-cargo-config.toml" "$ROOT/hyperfine/.cargo/config.toml"
cd "$ROOT/hyperfine"
for T in ${TARGETS:-x86_64-pc-qnx aarch64-unknown-qnx}; do
  cargo +nightly build -Zbuild-std=std,panic_abort --target "$T" --release 2>&1 | tee "$ROOT/logs/build-$T.log" | tail -3
  file "target/$T/release/hyperfine" | tee -a "$ROOT/logs/build-$T.log"
  mkdir -p "$ROOT/dist/$T" && cp "target/$T/release/hyperfine" "$ROOT/dist/$T/"
done
