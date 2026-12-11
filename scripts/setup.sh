#!/usr/bin/env bash
# hyperfine -> QNX 8.0 port: reproducible setup + type-check (no SDP needed for this stage).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HF_TAG="${HF_TAG:-v2.0.0}"
command -v rustup >/dev/null || curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
source "$HOME/.cargo/env"
rustup toolchain install nightly --profile minimal -c rust-src
rustc +nightly --print target-list | grep -E 'qnx' || true
cd "$ROOT"
[ -d hyperfine ] || git clone --depth 1 --branch "$HF_TAG" https://github.com/sharkdp/hyperfine.git hyperfine
cd hyperfine
cargo +nightly update -p rustix -p errno -p libc || true
cargo +nightly fetch
REG="$(ls -d $HOME/.cargo/registry/src/index.crates.io-*)"
mkdir -p vendor
qnxify() { # vendor a crate and make every target_os = "nto" gate also match target_os = "qnx"
  local c="$1"; rm -rf "vendor/$c"; cp -r "$REG/$c" vendor/
  grep -rl --include='*.rs' --include='Cargo.toml' 'target_os = "nto"' "vendor/$c" | xargs -r perl -pi -e 's/target_os = "nto"/any(target_os = "nto", target_os = "qnx")/g'
  echo "qnxified $c: $(grep -rl 'target_os = "qnx"' vendor/$c | wc -l) files"
}
for c in getrandom-0.4.3 $(cd "$REG" && ls -d rustix-1.* | sort -V | tail -1); do qnxify "$c"; done
# platform-info: QNX's struct utsname has no GNU `domainname` field; add nto/qnx to the two exclusion lists
rm -rf vendor/platform-info-2.2.0 && cp -r "$REG/platform-info-2.2.0" vendor/
perl -pi -e 's/target_os = "haiku"$/target_os = "haiku",\n            target_os = "nto",\n            target_os = "qnx"/' vendor/platform-info-2.2.0/src/platform/unix.rs
RUSTIX="$(ls -d vendor/rustix-1.* | head -1)"
grep -q '^\[patch.crates-io\]' Cargo.toml || cat >> Cargo.toml <<EOF

# QNX 8 port: crates that only knew target_os = "nto"
[patch.crates-io]
getrandom = { path = "vendor/getrandom-0.4.3" }
rustix = { path = "$RUSTIX" }
platform-info = { path = "vendor/platform-info-2.2.0" }
EOF
# write reviewable patch files (vendored crate vs crates.io original)
mkdir -p "$ROOT/patches"
for d in vendor/*/; do c=$(basename "$d"); diff -ruN -x .cargo-ok "$REG/$c" "vendor/$c" | sed "s#$REG/#a/#; s#vendor/#b/#" > "$ROOT/patches/$c.patch" || true; done
git diff -- Cargo.toml > "$ROOT/patches/hyperfine-Cargo.toml.patch" || true
cargo +nightly check -Zbuild-std=std,panic_abort --target x86_64-pc-qnx --release --message-format short 2>&1 | tee "$ROOT/check.log" | grep -E 'error' | sort | uniq -c | sort -rn | head -40
echo "DONE (see check.log)"
