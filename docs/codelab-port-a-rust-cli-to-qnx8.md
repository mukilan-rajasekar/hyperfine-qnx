# Port a Rust CLI to QNX 8.0 (and benchmark it on QEMU)

**Duration:** about 60 minutes
**You will build:** a QNX 8.0 binary of a real Rust command-line tool ([hyperfine](https://github.com/sharkdp/hyperfine)), and run it on a QNX 8.0 virtual machine.
**You will learn:**
- how Rust names the QNX 8 targets today, and why that breaks crates that "already support QNX"
- how to find the crates that need a fix with `cargo check`, without any QNX tools installed
- how to patch a dependency locally with `[patch.crates-io]`, then turn the fix into an upstream PR
- how to link with `qcc` from QNX SDP 8.0 and run the result in QEMU

**You need:** a Linux x86_64 machine (Ubuntu 22.04/24.04, WSL2, or a free GitHub Codespace), about 10 GB of disk, and a free myQNX account with the QNX SDP 8.0 non-commercial license for steps 6 and 7.

---

## 1. Install Rust nightly with the standard library source

QNX is a tier-3 Rust target. There is no prebuilt standard library, so cargo builds `std` from source with `-Zbuild-std`. That needs nightly and the `rust-src` component.

```bash
curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
source ~/.cargo/env
rustup toolchain install nightly --profile minimal -c rust-src
rustc +nightly --print target-list | grep qnx
```

Expected output includes:

```
aarch64-unknown-qnx
x86_64-pc-qnx
```

## 2. Know which target name you have

This is the single most important fact in this codelab.

| Toolchain | QNX 8 target | `cfg(target_os)` |
|-|-|-|
| Older nightlies, the `qnx-ports` Rust fork | `x86_64-pc-nto-qnx800` | `"nto"` |
| Current nightly | `x86_64-pc-qnx` | `"qnx"` |

Most crates that support QNX were written for the old name, so they only test `target_os = "nto"`. On the new target those `cfg` gates are false: the crate either falls into its Linux branch (and fails to find Linux-only symbols) or reaches `compile_error!`. Porting a Rust CLI to QNX 8 today is mostly teaching each dependency that `"qnx"` behaves like `"nto"`.

## 3. Get the project and find what breaks, with no QNX tools

```bash
git clone --depth 1 --branch v2.0.0 https://github.com/sharkdp/hyperfine.git
cd hyperfine
cargo +nightly update -p rustix -p errno -p libc   # newest patch releases first: some already know "qnx"
cargo +nightly check -Zbuild-std=std,panic_abort --target x86_64-pc-qnx --release --message-format short
```

`cargo check` type-checks without linking, so you do not need the QNX SDP yet. Bump before you patch: `errno 0.3.15` and `libc 0.2.191` already handle `"qnx"`, so a `cargo update` fixes them for free.

The first error you will see:

```
getrandom-0.4.3/src/backends.rs: error: target is not supported. You may need to define a custom backend
```

Tip: list only the crates that are really compiled for the target with `cargo tree --target x86_64-pc-qnx -e normal`. In hyperfine, `nix` and `perf-event-open-sys` are Linux-only dependencies and drop out.

## 4. Patch a dependency locally

Copy the crate out of cargo's registry into your project, edit it, and point cargo at your copy.

```bash
REG=$(ls -d ~/.cargo/registry/src/index.crates.io-*)
mkdir -p vendor && cp -r $REG/getrandom-0.4.3 vendor/
```

Add to `Cargo.toml`:

```toml
[patch.crates-io]
getrandom = { path = "vendor/getrandom-0.4.3" }
```

Now make `"qnx"` match wherever `"nto"` is tested. The safe, mechanical way is to wrap every occurrence:

```bash
grep -rl --include='*.rs' --include='Cargo.toml' 'target_os = "nto"' vendor/getrandom-0.4.3 \
  | xargs perl -pi -e 's/target_os = "nto"/any(target_os = "nto", target_os = "qnx")/g'
```

Why `any(...)` instead of just adding `target_os = "qnx"` next to it? Because a gate like `all(target_os = "nto", target_env = "nto70")` would change meaning if you added a sibling. `any(target_os = "nto", target_os = "qnx")` is valid and keeps its meaning inside `cfg()`, `any()`, `all()` and `not()`.

Do not forget the crate's own `Cargo.toml`: getrandom only depends on `libc` for a list of target OSes. If `"qnx"` is not in that list, `libc` is not even a dependency on QNX and you get confusing "unresolved import" errors.

Run `cargo check` again and repeat for the next crate. For hyperfine the list is:

| Crate | Symptom | Fix |
|-|-|-|
| getrandom 0.4.3 | `compile_error!` | wrap `"nto"` gates (3 places) |
| rustix 1.1.6 | ~70 errors: termios constants, `preadv`, `dup3`, `dirent::d_type` | wrap `"nto"` gates (30 files, same perl line) |
| platform-info 2.2.0 | `no field domainname on type utsname` | add `"nto"`, `"qnx"` to the exclusion list next to `"haiku"` |

The platform-info fix is a different kind of bug: `domainname` is a GNU extension of `struct utsname`, and QNX does not have it. Read the error, check the QNX header (`sys/utsname.h` in the SDP), and extend the existing exclusion list:

```bash
cp -r $REG/platform-info-2.2.0 vendor/
perl -pi -e 's/target_os = "haiku"$/target_os = "haiku",\n            target_os = "nto",\n            target_os = "qnx"/' \
  vendor/platform-info-2.2.0/src/platform/unix.rs
```

When `cargo check` ends with ``Finished `release` profile``, every crate (and the tool itself) type-checks for QNX 8. For hyperfine, its own process-timing code (`wait4`, `rusage.ru_maxrss`) needed no change: `libc`'s QNX bindings already provide them.

## 5. Save your fixes as patches (and upstream them)

```bash
for c in getrandom-0.4.3 rustix-1.1.6 platform-info-2.2.0; do
  diff -ruN -x .cargo-ok $REG/$c vendor/$c > ../patches/$c.patch
done
```

Each patch is a good first upstream PR: "treat `target_os = "qnx"` (Rust's new QNX 8 target) like `"nto"`". Once merged, the next person porting a Rust tool to QNX 8 gets it for free.

## 6. Install QNX SDP 8.0 and link with qcc

1. Get the free non-commercial license at https://www.qnx.com/products/everywhere/, then in the myQNX License Manager accept it and deploy it to yourself.
2. Install QNX Software Center for Linux and use it to install **QNX Software Development Platform 8.0** (for example to `~/qnx800`).
3. Load the environment:

```bash
source ~/qnx800/qnxsdp-env.sh
which qcc ntox86_64-ar mkqnximage
```

Tell cargo to link with `qcc`. Put this in `.cargo/config.toml` inside the project:

```toml
[target.x86_64-pc-qnx]
linker = "qcc"
ar = "ntox86_64-ar"
rustflags = ["-C", "link-arg=-Vgcc_ntox86_64_cxx"]

[env]
CC_x86_64_pc_qnx = "qcc"
CFLAGS_x86_64_pc_qnx = "-Vgcc_ntox86_64"
AR_x86_64_pc_qnx = "ntox86_64-ar"
```

`-V` picks qcc's compiler variant. The `[env]` entries are for crates whose build scripts compile C code through `cc-rs`.

```bash
cargo +nightly build -Zbuild-std=std,panic_abort --target x86_64-pc-qnx --release
file target/x86_64-pc-qnx/release/hyperfine
```

If the binary later fails on the target with `syntax error ... unexpected`, add `"-C", "relro_level=off"` to `rustflags`.

## 7. Run it on QNX 8.0 in QEMU

`mkqnximage` (part of the SDP) builds and boots a QNX 8.0 virtual machine.

```bash
ssh-keygen -t ed25519 -N '' -f ~/.ssh/id_ed25519
mkdir -p ~/qnx-vm && cd ~/qnx-vm
mkqnximage --type=qemu --arch=x86_64 --ssh-ident=$HOME/.ssh/id_ed25519.pub --data-size=2000
mkqnximage --run &
IP=$(mkqnximage --getip)
scp ~/hyperfine/target/x86_64-pc-qnx/release/hyperfine qnxuser@$IP:
ssh qnxuser@$IP './hyperfine --version && ./hyperfine --warmup 3 "ls /proc" "sleep 0.01"'
```

Without KVM (for example inside a Codespace) QEMU still works, just more slowly.

## 8. Benchmark QNX against Linux

hyperfine can export results as JSON or Markdown:

```bash
ssh qnxuser@$IP './hyperfine --warmup 5 -N --export-markdown qnx.md "true" "ls /"'
```

Run the same command on the Linux host and compare process-spawn cost. Use `-N` (no intermediate shell) so you measure the program, not the shell.

## What you did

- Used `cargo check -Zbuild-std` to port-test a Rust program for QNX 8 with no QNX tools installed.
- Learned the `"nto"` to `"qnx"` rename and the safe `any(...)` rewrite.
- Patched dependencies with `[patch.crates-io]` and produced upstreamable diffs.
- Linked with `qcc` and ran the tool on QNX 8.0 in QEMU.

The complete, scripted version of every step is in [scripts/setup.sh](../scripts/setup.sh) in this repository.
