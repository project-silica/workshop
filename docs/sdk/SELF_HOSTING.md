# Self-Hosting Toolchain & Reproducible Builds (`x86_64-silica-hosted`)

Silica's native development and self-hosting toolchain compiles Rust and C programs targeting Silica without introducing a POSIX compatibility layer into the kernel or userspace. Every compiler, build driver, and linker invocation runs under explicit capability authority, bounded Untyped memory, and deterministic build flags.

## Architecture: Zero-POSIX Process & Runtime Boundary

Traditional Unix self-hosting toolchains rely on ambient `/usr` trees, `fork`/`exec`, inherited file-descriptor tables, POSIX signals, and global PIDs. Silica replaces every one of those mechanisms with capability-scoped primitives:

1. **Capability-Scoped Process Spawning (`silica.proc.Launcher` v1)**
   - Defined in `idl/protocols/silica/proc/launcher.idl` with a single explicit scope (`spawn = 0`).
   - A caller constructs a child's exact capability environment step by step before execution begins:
     - `begin(program, memory_bits, exit_ready)` (from a read-only `silica.fs.File` endpoint) or `begin_frame(image, image_len, memory_bits, exit_ready)` (from an in-memory ELF `Frame`).
     - `add_endpoint(builder_id, slot, endpoint, rights)` and `add_frame(builder_id, slot, frame, rights)` attach explicit, right-attenuated grants at `slots::FIRST_GRANT + slot`.
     - `add_pipe(builder_id, kind, ring, readable, writable)` attaches shared-memory `silica_rt::ring` byte pipes (`stdin`, `stdout`, `stderr`) driven by `Notification` objects (zero polling, zero inherited fd tables).
     - `start(builder_id, name, options)` launches the child with explicit `key=value` options (never ambient host environment) and consumes the builder.
     - `poll_exit(proc_id)` reports `(exited, status, faulted)` once `exit_ready` fires; `kill(proc_id)` destroys the child in O(1) via `CapRevoke` on its Untyped memory capability, reclaiming all memory and threads immediately.
2. **Non-POSIX Hosted Runtime (`silica.o` & `silica.h`)**
   - Unmodified Rust `std` programs (`kernel/targets/x86_64-silica-hosted.json`, using `std`'s Hermit PAL) and C programs (`system/hosted/include/silica.h`) link against a single relocatable object, `silica.o`.
   - `silica.o` is produced by partially linking `libsilica_hosted.a` (`rust-lld -flavor gnu -r --whole-archive`) and stripping all internal symbols via `rust-objcopy --keep-global-symbol=...` so its internal copy of `core`/`alloc` never collides with the hosted program's `std`.
   - **Strict symbol allowlist:** `silica.o` exports ONLY `_start`, compiler-required memory/string intrinsics (`memcpy`, `memmove`, `memset`, `memcmp`, `bcmp`, `strlen`), the Hermit PAL `sys_*` functions, and the `silica_*` capability C ABI. Banned POSIX symbols (`fork`, `vfork`, `execve`, `kill`, `sigaction`, `signal`, `chmod`, `chown`, `setuid`, `chroot`, `mount`, `ptrace`, `symlink`) are mechanically rejected both at sysroot staging (`toolchain-silica.sh sysroot`) and in CI (`suite_hosted_non_posix`).
   - **No ambient filesystem:** paths resolve strictly within parent-granted `silica.fs.Directory` capabilities (`"/<name>/..."`, `".."` never escapes a grant root). Live revocation returns `-SILICA_EACCES` / `ErrorKind::PermissionDenied` without crashing the compiler or build driver.
   - **No CPU amplification:** all threads created via `std::thread` or `silica_thread_start` share the process's single kernel scheduling context (`slots::SCHED`).

## Using `os/tools/toolchain-silica.sh`

All out-of-tree toolchain artifacts and verification scratch live under `target/toolchain-silica/` (gitignored), and signed bundles live under `target/bundles/`.

```bash
# Run the full pipeline: sysroot -> builder -> repro -> pack -> verify
./os/tools/toolchain-silica.sh all
```

Individual subcommands:

| Subcommand | What it does |
| --- | --- |
| `sysroot` | Stages pinned target specs (`x86_64-silica.json`, `x86_64-silica-user.json`, `x86_64-silica-hosted.json`), builds `silica.o` and stages `silica.h`, validates `silica.o`'s exported global symbols against the non-POSIX allowlist, and populates prebuilt `core`/`alloc`/`compiler_builtins`/`std`/`panic_abort` `.rlib`s under `target/toolchain-silica/sysroot/`. |
| `builder` | Builds and statically links `silica-cargo-driver`—an unmodified Rust `std` build-graph orchestrator (`std::fs`, `std::thread`, `std::io`, deterministic `BTreeMap` topological planner)—onto `x86_64-silica-hosted.json` over `silica.o`. Verifies ELF64 static linkage, zero `PT_INTERP`/`PT_DYNAMIC`, and zero POSIX symbols. |
| `repro` | Runs a true byte-for-bit reproducibility check across two clean, independent build directories of different path length and locale (`LC_ALL=C` vs a non-C locale when installed) for BOTH a freshly scaffolded Silica SDK GUI app (`repro-gui-app.elf`) and the Silica kernel (`kernel.elf`), asserting exact `sha256(A) == sha256(B)`. Writes `target/toolchain-silica/repro-manifest.toml`. |
| `pack` | Packages the sysroot, target specs, `silica.o`, `silica.h`, `silica-cargo-driver`, and `repro-manifest.toml` into `target/bundles/silica-toolchain-x86_64.pkg` dual-signed (Ed25519 + ML-DSA-87) via `pkgmake`. |
| `verify` | Verifies the 4691-byte Ed25519 + ML-DSA-87 dual signature against `target/bundles/silica-toolchain-x86_64.keys`, confirms 1-bit tamper rejection, and validates every bundled file's length and BLAKE2s-256 digest. |

## Deterministic Reproducibility Contract

Every reproducible Silica build pins the following inputs and flags:

| Input / Flag | Value | Why |
| --- | --- | --- |
| Toolchain channel | Pinned dated nightly (`system/rust-toolchain.toml`, e.g. `nightly-2026-11-11`) | Eliminates compiler/LLVM codegen drift. |
| Linker | `rust-lld` (bundled with toolchain) | Eliminates host GNU `ld` version and timestamp differences. |
| `SOURCE_DATE_EPOCH` | `0` | Canonicalizes embedded timestamps across all build steps. |
| `RUSTC_WRAPPER` | `""` (empty) | Prevents external wrappers from altering link arguments or paths. |
| `CARGO_INCREMENTAL` | `0` | Disables incremental artifact caches that depend on prior builds. |
| `CARGO_PROFILE_RELEASE_CODEGEN_UNITS` | `1` (with `lto = true`) | Eliminates parallel codegen-unit symbol ordering variance. |
| `--remap-path-prefix` | Workspace, rustc sysroot, build dir, target dir, and merged vendor mapped to fixed canonical `/silica/...` and `/rust` paths | Guarantees differing checkout or scratch paths never leak into debug info, panic strings, or object sections. |
| Vendored sources (`--offline`) | Merged `rust-src` vendor + repo `vendor/` | Zero network dependency; identical crate graph every run. |

For full system images (`kernel.elf`, `BOOTX64.EFI`, `disk.img`, `system.img`), `./tools/repro.sh --system` enforces the same two-directory, two-locale byte-identity gate.

## Cross-Compiling Full Upstream `rustc` + `LLVM` + `rust-lld` + `cargo` for `x86_64-silica-hosted`

Silica's base `server.img` (<= 16 MiB) and `desktop.img` (<= 128 MiB) never bake a C++/LLVM compiler into the boot image. Full self-hosting (`rustc`, `LLVM`, `rust-lld`, and `cargo` running natively inside Silica) is built out-of-tree and installed as a signed `pkgstore` bundle.

### Honest Hardware & Host Requirements

- **Host cross-build machine:** 8+ CPU cores, 16+ GiB RAM, 40+ GiB free disk under `target/toolchain-silica/upstream/` (LLVM + `rustc` Stage 2 build artifacts are large; `/tmp` on RAM-backed hosts is insufficient).
- **Target Silica VM / hardware (native compilation):** minimum **4 GiB RAM** and **4+ vCPUs** (`memory_bits` budget >= 30 for compiler workspaces; LLVM LTO linking of large crates can peak at 2–3 GiB RAM).
- **Runtime dependency:** pre-staged `target/toolchain-silica/sysroot/` produced by `./os/tools/toolchain-silica.sh sysroot`.

### Step-by-Step Cross-Compilation Recipe

1. **Stage the Silica sysroot and C/C++ runtime headers:**
   ```bash
   ./os/tools/toolchain-silica.sh sysroot
   export SILICA_SYSROOT="$PWD/target/toolchain-silica/sysroot"
   ```

2. **Cross-compile `compiler-rt`, `libunwind`, `libc++abi`, and `libc++` over `silica.o`:**
   - Target triple: `x86_64-unknown-none-elf` with `-march=x86-64-v3 -ffreestanding -fno-pic -fno-stack-protector` and `-I "$SILICA_SYSROOT/include"`.
   - Map C++ threading (`_LIBCPP_HAS_THREAD_API_EXTERNAL`) onto `silica_thread_start`, `silica_thread_join`, `silica_futex_wait`, and `silica_futex_wake` from `silica.h`.
   - Disable POSIX-only LLVM subsystems: `-DLLVM_ENABLE_THREADS=ON`, `-DLLVM_ENABLE_TERMINFO=OFF`, `-DLLVM_ENABLE_ZLIB=OFF`, `-DLLVM_ENABLE_BACKTRACES=OFF`, `-DLLVM_ENABLE_CRASH_OVERRIDES=OFF` (no POSIX `sigaction` crash handlers; Silica kernel fault messages handle crashes).

3. **Cross-compile `LLVM` + `lld` (`rust-lld`) for `x86_64-silica-hosted`:**
   - Build native `llvm-tblgen` and `clang-tblgen` for the build host first (`-DLLVM_NATIVE_TOOL_DIR`).
   - Configure LLVM with `-DLLVM_TARGETS_TO_BUILD="X86;AArch64"`, `-DLLVM_ENABLE_PROJECTS="lld"`, `-DCMAKE_EXE_LINKER_FLAGS="-static --image-base=0x400000 -zmax-page-size=4096 $SILICA_SYSROOT/lib/silica.o"`.
   - Route subprocess invocation inside LLVM/Clang drivers (when spawning `lld`) through `silica.proc.Launcher` (`begin` -> `add_endpoint` -> `add_pipe` -> `start`) instead of `posix_spawn`/`fork`.

4. **Cross-compile upstream `rustc` + `cargo` (`x.toml`):**
   - Point `target.x86_64-silica-hosted.llvm-config` at the cross-built LLVM from Step 3 and `linker = "rust-lld"`.
   - Set `build.target = ["x86_64-silica-hosted"]`, `build.extended = true`, `build.tools = ["cargo"]`, and `rust.lld = true`.
   - Provide `silica.proc.Launcher` as Cargo's process backend so every `rustc` worker runs in a capability-scoped child with ONLY read-only source/sysroot directory grants, a single writable output directory grant, shared-memory stdout/stderr pipes, and zero network capabilities (`--offline` / vendored crates).

5. **Package & dual-sign into `pkgstore`:**
   - Place the cross-built `bin/{rustc,cargo,rust-lld}` beside `$SILICA_SYSROOT/{targets,lib,include}` and pack with `pkgmake bundle` (Ed25519 + ML-DSA-87), then import via `silica.pkg.Store:import`.
   - Verify byte-identity inside Silica by running `silica-cargo-driver` twice in separate granted build directories with `SOURCE_DATE_EPOCH=0` and comparing SHA-256 digests against the host-built `repro-manifest.toml`.
