# Silica Architectural Invariants (Non-Negotiable)

These rules hold across every trust boundary (syscall, IDL method, wire/disk parser, device response). Never weaken them; a design that appears to need an exception is a design problem to solve.

## 1. The Twelve Invariants

1. **Least authority, carried by the capability.** Holders perform only what capability rights and badge scopes permit; every new protocol method declares its required scope.
2. **Holders pay for what they consume; resources return on revocation.** Kernel objects come from the holder's `Untyped`, client state lives in client-lent `Frame`s (or explicit manifest bounds), and CPU time comes from the holder's `SchedContext`.
3. **Knowledge comes from the kernel, not the clock.** Learn peer death, faults, pending replies, and capability disappearance from kernel events (`CapNotice`, exit/fault endpoints, notifications, parked calls, `Inspect`). Time bounds judge only hardware (per device spec) and network peers (budgeted per peer); normal paths and passing tests never wait out a timeout.
4. **Check less-trusted input before changing trusted beliefs** (time, routes, neighbors, leases, versions, device state).
5. **The first holder keeps what it holds.** A second claimant is refused, never silently substituted.
6. **Decode untrusted bytes totally; display text inertly.** Zero panics on arbitrary input; no raw control characters reach any terminal (`silica_rt::text::printable`).
7. **Fail closed and name why.** Unknown fields, unsupported CPUs/features, damaged archives, and unconfined DMA devices on production images are refused by name.
8. **Secrets live only where needed and are wiped after use.** Services handling keys/secrets run in `ASPACE_ISOLATED`.
9. **Attacker-triggerable cost is a security bug**, not a later optimization.
10. **Authority, apps, and configuration arrive as capabilities** or checked manifest fields; boot cmdline holds kernel owner settings only, user credentials live in sealed storage, and desktop apps are discovered and launched dynamically via `pkgstore` bundles.
11. **Production images carry genuine software with zero test machinery.** Fault injection and test hooks compile only behind Cargo feature `harness` (verified absent by `server_image`); user-facing deliverables build and run the real artifact end-to-end rather than placeholder substitutes or demo servers.
12. **Guarantees beat numbers.** Record any safety-induced perf cost in `os/bench/open.tsv` and win it back in design.

Every trust boundary states its promise beside the code and ships with an attack test that fails when the promise breaks.

## 2. Hard Size & Bloat Ceilings (`tools/size.sh`)

Raising any ceiling requires explicit human approval and recorded measurement.

| Artifact / Ceiling | Limit | Required From |
| --- | --- | --- |
| Kernel `text + rodata` (per built arch, prod ELF) | 256 KiB (262,144 B) | M1 |
| Kernel `data + bss` (per built arch, prod ELF) | 1 MiB (1,048,576 B) | M1 |
| IPC fast path + context switch + syscall entry (`.text.fast*`) | 32 KiB (32,768 B) | M2 |
| Kernel + core servers resident text | 2 MiB (2,097,152 B) | M5 |
| Minimal server image (bytes of files, `build_server_image`) | 16 MiB (16,777,216 B) | M4 |
| Desktop image without browser | 128 MiB (134,217,728 B) | M6 |
| Syscalls (`enum Syscall` variants) | 32 | M1 |
| Kernel object types (`enum ObjectType` variants) | 10 (final) | M1 |
| Kernel heap allocations after boot | 0 | M1 |

## 3. Kernel Scope & Deleted Legacy

- **Kernel contains ONLY:** address spaces/page tables, threads, scheduling, capabilities, IPC (`Call`/`Send`/`Recv`/`ReplyRecv`/`SignalRecv`), interrupt routing, timers, IOMMU programming, exception delivery, boot handoff, read-only telemetry/crash record. Zero filesystems, network stack, device drivers (beyond IRQ controller, timer, early serial), naming, or security policy.
- **10 Object Types (final):** `Untyped`, `CapSpace`, `Thread`, `AddressSpace`, `Frame`, `Endpoint`, `Notification`, `SchedContext`, `Hw`, `Vcpu`.
- **64-bit only:** `x86-64-v3` (NX, x2APIC, XSAVE, invariant TSC), `aarch64` (Armv8.0+, PAN where present), `riscv64` (M8). No 32-bit/compat mode, no POSIX/Linux/Wayland emulation layers.
- **Capability-native runtime boundary (`hosted/` & WASI):** `hosted/` and WASI adapters map language runtimes directly onto explicit capability-scoped handles (directory caps, typed channels, streams, clocks) on native Silica targets. External projects ported to Silica live in dedicated versioned repositories under `project-silica/`, adapt directly to Silica's capability model, and ship as signed `pkgstore` bundles.
- **Deleted legacy -> Silica replacement:**
  - `fork`/`exec` -> `spawn(image, caps)`
  - `uid 0` / ambient root / `sudo` -> typed capabilities + scoped broker/policy
  - Global FS namespace -> per-program directory capabilities
  - Signals -> typed messages & fault endpoints
  - `ioctl` / "everything is a file" -> typed IDL protocols
  - Blocking I/O syscalls -> shared-memory rings + notifications
  - TTY line discipline -> terminal protocol over channel
  - BIOS/MBR/PIC/PIT/xAPIC/PS2/VGA-text/IDE/ISA -> UEFI/GPT/x2APIC/TSC-deadline/USB-HID/GOP/NVMe/AHCI/virtio
  - Kernel heap & modules -> `Untyped` memory + restartable userspace drivers
  - `/etc` / mutable installs -> typed config, immutable content-addressed bundles, A/B updates

## 4. Stable ABI Contract

- Syscall numbers are private; applications link `libsys` and speak `idl/` protocols.
- Pre-M9 protocol retirement uses staged migration checked by `silica-idlc check-compat --retire` (ordinals replaced with `reserved @N`, file never deleted). From M9 / first `stable` release, evolution is strictly additive (`tools/check-protocols.sh`).

## 5. Repository DAG, Unsafe & Crate Allowlist

- **Separate Git repos:** `.github`, `idl`, `kernel`, `system`, `os`, `workshop` (spec + `bootstrap.pins`), plus dedicated `project-silica/<name>` repositories for ported/forked userland projects (such as Servo or a self-hosting toolchain) shipped as signed `pkgstore` bundles.
- **Dependency direction (`tools/check-deps.sh`):**
  - `idl` -> nothing
  - `kernel` -> `idl` only
  - `system` (and future component repos) -> `idl`, `kernel/{libsys,silica-formats}` only
  - `os` -> any repo (host tools speak native protocols)
  - Nothing depends on `os` or `workshop`.
- **`unsafe`:** forbidden everywhere outside `spec/UNSAFE_MODULES.md`; every `unsafe` block states its invariant at the call site. `no_std` + zero external runtime crates in `kernel` and `idl/rt`.
- **Vendored external crate allowlist (MIT/Apache-2.0 compatible; adding one requires human approval + size record):**
  - *Kernel runtime:* none (0 external crates).
  - *Userspace (active or vetted for M5–M8):* `hashbrown`, `rustls`, `aws-lc-rs` (or `ring`), `wasmtime` (or `wasmi`), `ttf-parser`, `rustybuzz`, `wgpu` (M8), `tiny-skia` (golden tests only).
  - *Host/Dev/Test/Build:* `arbitrary`, `libfuzzer-sys`, `loom`, `kani-verifier`, `proptest`, `criterion`, `r-efi`, `syn`, `quote`, `proc-macro2`, `cc`.
- **No Python anywhere.** License: dual `MIT OR Apache-2.0`.
