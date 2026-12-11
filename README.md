# hyperfine-qnx

[hyperfine](https://github.com/sharkdp/hyperfine) (the command-line benchmarking tool, about 25k GitHub stars) ported to **QNX SDP 8.0**, built with Rust nightly's `x86_64-pc-qnx` target.

- **Upstream project:** https://github.com/sharkdp/hyperfine (v2.0.0)
- **QNX version:** QNX SDP 8.0 (QNX OS 8.0)
- **Rust:** nightly 1.102 (December 2026), tier-3 target `x86_64-pc-qnx` (also `aarch64-unknown-qnx`), built with `-Zbuild-std`
- **Target:** QNX 8.0 x86_64 under QEMU (`mkqnximage --type=qemu`)
- **Tutorial (codelab):** [docs/codelab-port-a-rust-cli-to-qnx8.md](docs/codelab-port-a-rust-cli-to-qnx8.md)
- **License:** MIT (this repo). hyperfine and the patched crates keep their own MIT/Apache-2.0 licenses.

## Why this port matters

Rust's QNX 8 target was recently renamed from `x86_64-pc-nto-qnx800` (`target_os = "nto"`) to `x86_64-pc-qnx` (`target_os = "qnx"`). Most crates that already support QNX only test for `"nto"`, so on the new target they fall into Linux code paths or hit `compile_error!`. hyperfine is a good test case because it touches process spawning, `wait4`/`rusage` timing, terminals and randomness. The fixes here apply to any Rust CLI that pulls in the same crates, and they are small enough to upstream.

## What had to change

| Crate | Version | Failure on `x86_64-pc-qnx` | Fix | Patch |
|-|-|-|-|-|
| getrandom | 0.4.3 | `compile_error!("target is not supported")` in `src/backends.rs` | Treat `qnx` like `nto`: `use_file` backend (`/dev/urandom`), `libc::__get_errno_ptr` for errno, and pull in `libc` on qnx | [patches/getrandom-0.4.3.patch](patches/getrandom-0.4.3.patch) |
| rustix | 1.1.6 | ~70 errors: missing termios constants (`B4000000`, `CRTSCTS`...), no `preadv`/`pwritev`/`dup3`, no `d_type` in `dirent`, no `_Opcode` | rustix already has full QNX exclusions under `target_os = "nto"`; every gate becomes `any(target_os = "nto", target_os = "qnx")` (one perl substitution, 30 files) | [patches/rustix-1.1.6.patch](patches/rustix-1.1.6.patch) |
| platform-info | 2.2.0 | `no field domainname on type utsname` (3 errors) | `domainname` is a GNU extension; add `nto`/`qnx` to the two exclusion lists that already cover the BSDs, illumos and haiku | [patches/platform-info-2.2.0.patch](patches/platform-info-2.2.0.patch) |
| errno, libc | 0.3.15, 0.2.191 | none after `cargo update` | Already know `target_os = "qnx"` | (version bump) |
| hyperfine itself | 2.0.0 | none | `src/timer/unix_timer.rs` (`wait4`, `ru_maxrss`) compiles against libc's QNX bindings unchanged | [patches/hyperfine-Cargo.patch](patches/hyperfine-Cargo.patch) |

`nix` and `perf-event-open-sys` are Linux-only dependencies of hyperfine, so they are not built for QNX.

## Status

| Step | Status | Evidence |
|-|-|-|
| Type-check every crate for `x86_64-pc-qnx` (`cargo check -Zbuild-std`) | **Passes** | [logs/check-stage2-pass.log](logs/check-stage2-pass.log) (before the platform-info fix: [logs/check-stage1.log](logs/check-stage1.log)) |
| Link with QNX SDP 8.0 `qcc` (`cargo build`) | In progress | needs SDP 8.0 installed (free non-commercial license) |
| Run on QNX 8.0 in QEMU | In progress | |
| Benchmark table QNX vs Linux on the same host | In progress | |

This table is updated as each step is verified. Nothing is marked done until it has been run.

## Build

Requirements: Linux x86_64 host (Ubuntu 22.04/24.04 or a GitHub Codespace), QNX SDP 8.0 for linking, git, curl, perl.

```bash
git clone https://github.com/mukilan-rajasekar/hyperfine-qnx && cd hyperfine-qnx

# 1. Toolchain, hyperfine checkout, patched crates, type-check (no SDP needed)
./scripts/setup.sh            # writes check.log; ends with "Finished `release` profile"

# 2. Link for QNX (needs SDP 8.0)
source ~/qnx800/qnxsdp-env.sh # puts qcc, q++, ntox86_64-ar on PATH
mkdir -p hyperfine/.cargo && cp qnx-cargo-config.toml hyperfine/.cargo/config.toml
cd hyperfine
cargo +nightly build -Zbuild-std=std,panic_abort --target x86_64-pc-qnx --release
file target/x86_64-pc-qnx/release/hyperfine   # ELF 64-bit LSB ... x86-64

# 3. Run on a QNX 8.0 QEMU image
mkdir -p ~/qnx-vm && cd ~/qnx-vm
mkqnximage --type=qemu --arch=x86_64 --ssh-ident=$HOME/.ssh/id_ed25519.pub --data-size=2000
mkqnximage --run &
scp ~/hyperfine-qnx/hyperfine/target/x86_64-pc-qnx/release/hyperfine qnxuser@$(mkqnximage --getip):
ssh qnxuser@$(mkqnximage --getip) './hyperfine --warmup 3 "ls /proc" "sleep 0.01"'
```

## Repository layout

- `scripts/setup.sh`: reproducible setup. Installs nightly + `rust-src`, clones hyperfine v2.0.0, vendors the three crates, applies the `qnx` fixes, writes `[patch.crates-io]`, regenerates `patches/`, runs the type-check.
- `patches/`: reviewable diffs against the crates.io originals.
- `qnx-cargo-config.toml`: `.cargo/config.toml` for SDP 8.0 (`qcc` linker, `ntox86_64-ar`, cc-rs variables) for both the new and the legacy target names.
- `docs/codelab-port-a-rust-cli-to-qnx8.md`: step-by-step tutorial.
- `logs/`: build logs.

## Upstreaming

The three crate fixes are generic (`"qnx"` should behave like `"nto"`) and are being prepared as upstream PRs to getrandom, rustix and platform-info. Links will be added here.
