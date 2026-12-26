# Silica Operating System Specification

Single authoritative specification for Silica: non-negotiable invariants, hard ceilings, architecture defaults, verification gates, and milestones.

Companion references:
- [IDL.md](IDL.md) — Interface language grammar, wire format, evolution rules, and Rust codegen
- [UNSAFE_MODULES.md](UNSAFE_MODULES.md) — Machine-parsed `unsafe` allowlist
- [OPEN_WORK.toml](OPEN_WORK.toml) — Machine-readable active work backlog

History and measurements live in commit messages and `os/bench/*.tsv`. Use kernel (`silica_abi`: `Cap`, `Rights`, `ObjectType`) and IDL names verbatim.

---

## 1. Architectural Invariants (Non-Negotiable)

These rules hold across every trust boundary (syscall, IDL method, wire/disk parser, device response). Never weaken them; a design that appears to need an exception is a design problem to solve.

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

---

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

---

## 3. Kernel Scope, Deleted Legacy & ABI Contract

- **Kernel contains ONLY:** address spaces/page tables, threads, scheduling, capabilities, IPC (`Call`/`Send`/`Recv`/`ReplyRecv`/`SignalRecv`), interrupt routing, timers, IOMMU programming, exception delivery, boot handoff, read-only telemetry/crash record. Zero filesystems, network stack, device drivers (beyond IRQ controller, timer, early serial), naming, or security policy.
- **10 Object Types (final):** `Untyped`, `CapSpace`, `Thread`, `AddressSpace`, `Frame`, `Endpoint`, `Notification`, `SchedContext`, `Hw`, `Vcpu`.
- **64-bit only:** `AMD64 v3` (NX, x2APIC, XSAVE, invariant TSC), `aarch64` (Armv8.0+, PAN where present), `riscv64` (M8). No 32-bit/compat mode, no POSIX/Linux/Wayland emulation layers.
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
- **Stable ABI contract:** Syscall numbers are private; applications link `libsys` and speak `idl/` protocols. Pre-M9 protocol retirement uses staged migration checked by `silica-idlc check-compat --retire` (ordinals replaced with `reserved @N`, file never deleted). From M9 / first `stable` release, evolution is strictly additive (`tools/check-protocols.sh`).

---

## 4. Repository DAG, Unsafe & Crate Allowlist

- **Separate Git repos:** `.github`, `idl`, `kernel`, `system`, `os`, `devtools`, `workshop` (spec + `workspace.toml`), plus dedicated `project-silica/<name>` repositories for ported/forked userland projects (such as Servo or a self-hosting toolchain) shipped as signed `pkgstore` bundles.
- **Dependency direction (`tools/check-deps.sh`; `workspace.toml` lists what each repository needs and which crates it publishes, and every other crate is private):**
  - `devtools`, `idl` -> nothing
  - `kernel` -> `idl` only
  - `system` -> `idl`, `kernel/{libsys,silica-formats,silica-accel}` only
  - Products and ports -> the published crates of `idl`, `kernel` and `system`
  - `silica-accel` (code for a processor's own instructions) is for programs: no other crate of `kernel` depends on it, so its `unsafe` is never in the kernel or the loader.
  - `os` -> any repo (host tools speak native protocols)
  - Nothing depends on `os` or `workshop`.
- **`unsafe`:** forbidden everywhere outside `spec/UNSAFE_MODULES.md`; every `unsafe` block states its invariant at the call site. `no_std` + zero external runtime crates in `kernel` and `idl/rt`.
- **Compiler:** the latest stable Rust release, the same in every repository's `rust-toolchain.toml` and in Silica's own fork, which builds everything that ships. No unstable feature or option in Silica's code. The one nightly, in `workspace.toml`, is for what exists nowhere else: Miri and the sanitizers of fuzzing.
- **Vendored external crate allowlist (MIT/Apache-2.0 compatible; adding one requires human approval + size record):**
  - *Kernel runtime:* none (0 external crates).
  - *Userspace (active or vetted for M5–M8):* `hashbrown`, `rustls`, `aws-lc-rs` (or `ring`), `wasmtime` (or `wasmi`), `ttf-parser`, `rustybuzz`, `wgpu` (M8), `tiny-skia` (golden tests only).
  - *Host/Dev/Test/Build:* `arbitrary`, `libfuzzer-sys`, `loom`, `kani-verifier`, `proptest`, `criterion`, `r-efi`, `syn`, `quote`, `proc-macro2`, `cc`.
- **No comments and no other interpreter in any repository** (`rules`: `devtools/src/rules.rs`; only vendored third-party text keeps its own). Tools are Rust, in `devtools` if every repository can use them and in `os/host-tools` if not. License: dual `MIT OR Apache-2.0`.

---

## 5. Architecture & Open Design Defaults

Everything in this section is open to autonomous iteration and optimization without asking for permission—provided §1–§4 hold and changes win on measurement (`tools/bench.sh --only insns`, KVM timings, Miri/Loom/fuzz clean).

### 5.1 Kernel Concurrency, Memory & Hot Paths
- **Locking:** Move progressively off stop-the-world `go_global()` to per-`AddressSpace` structure lock (`AsHeader`), local/pair single-frame `Unmap`, lock-free/local self `Inspect`, and `Stall::turn` (10 s) on every kernel spinlock. Every multi-object teardown (`revoke_waiters`, `finalise_queue`, `finalise_sched`, `retype` zeroing) must be resumable via `must_pause()`.
- **VM & TLB:** Page-table-directed `unmap_range` (never scan `AsHeader::maps`); selective `invlpg` shootdowns for <= 32 pages before falling back to PCID/ASID bump; page-selective IOTLB + pipelined multi-DMAR flush on VT-d.
- **IPC capability metadata:** Write the 4-bit `ObjectType` of each transferred capability (up to 4) into a reserved word in the receiver's IPC buffer so `Handle::object_type()` costs 0 syscalls.
- **Idle watch & power:** Measure hardware `HLT` wake cost at boot and cap `IDLE_WATCH_MAX_NS` at `2 * halt_wake_ns` (max 16 us), activating watch polling only when the CPU has no other runnable `SchedContext`. Update `IrqWatch::cpu` on `irq_move`.
- **Architecture parity:** Optimize `aarch64` syscall entry/exit to match `amd64` (callee-clobbered register subset, lazy FPU via `CPACR_EL1.FPEN`, conditional `dsb ish`). Real-hardware confinement priority: VT-d RMRR -> AMD-Vi (`IVRS`) -> Arm SMMUv3 -> `riscv64`.

### 5.2 Placement & SMP Topology
- **Mechanism in kernel, policy in userspace:** Kernel passes flat per-CPU topology (`llc_domain`, `numa_node`, `smt_sibling`, `core_kind`) in `RootInfo`. `init` places management services (`init`, `logd`, `devmgr`, `remote`) on housekeeping CPU 0 and co-locates data-plane chains (`virtio-net`/`e1000e` + `netd` + `httpd`, `nvme`/`virtio-blk` + `partitions`) in one LLC domain on dedicated cores. `devmgr` gives every driver its **own** `SchedContext`.
- **Data-plane scaling:** Per-CPU `silica-queue` pairs, multiqueue virtio-net/NVMe, flow-sharded `netd`—enabled only when measured better at 1/2/8/64 vCPUs with zero idle wakeups.

### 5.3 Drivers, Storage & Networking
- **Drivers:** Native Rust (`#![forbid(unsafe_code)]`) against class frameworks; fuzzing, `harness`-gated fault injection, hardware-limit benchmarks.
- **Userspace RAII:** All owned frames, endpoints, and handles clean up via `Drop` (no manual-free leaks, no `Box::leak` in long-running services). `rt::ipc` buffers/incoming slots live in TLS.
- **Storage (M3–M5):**
  - *Block & partitions:* `silica_queue` zero-copy rings; `partitions` narrows block capabilities per GPT partition (primary + backup fallback, 64-bit partition ID).
  - *Native FS:* One CoW B+tree whose every block is AEAD-sealed under the pointer that names it; `sync` = data + one superblock carrying a redo log, one flush; volume key in wrapped key slots (machine secret, TPM2 policy, recovery key); capabilities are badges so `fsd` keeps no open-file table; the volume key lives in its own `fskey` process that seals/opens blocks in a lent frame; entries placed by keyed SipHash-2-4.
  - *Package store:* A bundle is named by the BLAKE2s-256 of a manifest naming each file by digest, signed by both Ed25519 and ML-DSA-87 keys the boot archive carries; files are deduplicated by digest on the native volume and bundle directories hand out filesystem file capabilities directly.
  - *Foreign volumes:* FAT12/16/32 and exFAT read-write, ext2/3/4 and ISO 9660 read-only; one process per volume holding one partition and 4 MiB, supervised without calling into it; closing a volume revokes its endpoint.
  - *A/B verified boot:* Firmware partition with loader alone, boot state, two signed system slots, and data partition; running slot is never written; trial slot loses a boot count before each try and promotes only when every boot service providing a protocol has served (no clock decides).
  - *Boot trust:* Loader boots only a kernel, archive, and command line signed together by Ed25519 + ML-DSA-87 at an epoch not below the machine's own, measuring into TPM and sealing the machine secret before the kernel runs (firmware variable fallback on machines without TPM).
- **Networking (M4):** Zero-alloc wire parsers in `silica-inet`; zero-copy RX path; intrusive ready + timer structures (no O(N) scans); DHCPv4/v6 + typed `net.config` static config + SNTP/NTS + IPv6/UDP/DNS/TLS 1.3/QUIC/WireGuard.

### 5.4 IDL & Protocol Ergonomics
- Declare `scopes`, per-method `requires`, and `deprecated` in `.idl`; return wire status `6 = permission_denied` automatically on scope mismatch; pass `Caller` (badge + scope helper) to `Server`/`dispatch`; support `ReplyOrPark` natively; remove `<C>` from `Array<'a, T>`; generate `encoded_len()` and `TypedEndpoint<P, C>`; decouple `Client` from its 4 KiB buffer; export machine-readable `silica-idlc schema --format json`.

### 5.5 Agent-First Telemetry, Operations & Human Control Knobs
- **Structured logs (`logd` v3):** Packed binary `LogRecordHeader` (`seq`, `mono_ns`, `wall_ns`, `instance_gen`, `trace_id`, `level`, `flags`, compact k/v, message) in lock-free per-service rings + kernel log ring ingestion (`C30`) + tamper-evident `audit` ring, with zero-poll `watch` notifications.
- **Structured telemetry:** Typed `service_metrics`, `kernel_metrics`, `watch_events`, `last_crash` (`system.Manager`), `list_all` including undriven/DMA-fault counts (`device.Manager`), and `silica.net.Inspect`.
- **Unified Agentic CLI (`tools/silica` + guest `shell --json`):** Auto-JSON on non-TTY or `SILICA_AGENT=1`, `--format json|ndjson|table`, `--fields`, `--limit`, `--cursor`, deterministic exit codes (`0` ok, `1` op error, `2` usage, `3` permission denied, `4` transport/timeout, `5` approval required), `silica schema`, `silica remote whoami`, pipelined 64 KiB `deploy --dry-run --wait-healthy`.
- **Human Control Knobs (non-bypassable):**
  1. Per-owner attenuated capabilities minted by `init` (`observer`, `operator`, `deployer`; zero ambient union-of-scopes in `remote`).
  2. Instant O(1) `CapRevoke` freeze/kill-switch from local console or break-glass human key.
  3. Policy modes (`autonomous | approve-mutations | read-only`) with dual-key `plan_hash` approval tokens for mutations.
  4. Governing services (`machine`, `secrets`, `key`, `init`, `devmgr`, `remote`, `audit`) unreachable by autonomous agent keys; mandatory `trial` auto-rollback on every update.
  5. Per-owner rate, staging-byte, and session-TTL caps persisted in `keep` page + non-agent-writable `audit` ring.

### 5.6 Graphics, Desktop & App Platform (M5–M9)
- **Desktop (M6):** Single-process compositor + damage-tracked SIMD software renderer (`wgpu` / Venus + one native GPU at M8), retained-mode toolkit with accessibility tree from widget #1, sealed user credentials, and a dynamic Dock / Command Prism populated from installed `pkgstore` bundles.
- **Software platform:** Native IDL bindings (Rust, C/C++ via C-ABI `libsys`, LLVM target for Zig/Swift), WASI 0.2 components (1:1 handle-to-capability mapping), real Servo browser packaged from `project-silica/servo` (M7b), native self-hosting toolchain from its own repo (M7c), and `Vcpu` hypervisor for isolated guests (M9).
- **Hosted runtime (`system/hosted`, `silica.o` + `silica.h`):** Minimal capability-scoped C/Rust runtime whose files are exclusively the directory capabilities granted by `dirs=<name>:<grant>[:r]` (revoked grants fail with `-SILICA_EACCES`). Full self-hosting Rust `std` targets Silica natively without a Linux/musl shim.
- **WebAssembly (`silica-wasm` + `wasi` host):** In-house `no_std`, `#![forbid(unsafe_code)]` interpreter validated whole at load with holder-reserved memory, lowering WASI 0.2 so every handle is a capability (preserving W^X and core-text ceilings).

---

## 6. Verification, Benchmarks, CI & Release Gates

A change is finished when the integrated image boots with it, a test exercises it through the real caller interface, failure paths explain what failed and why, and performance/size gates hold. Never loosen a test, fuzz floor, budget, or gate to pass.

### 6.1 Test Tiers & Evidence Cache (`tools/test.sh`)
Every check is keyed by its inputs in `target/evidence/` (`tools/lib/evidence.sh`); passed units replay without re-running, failures are never cached. Timing-sensitive guest tests (`quiet` / `QUIET_SYSTEM`) run alone first.

| Trigger | Command |
| --- | --- |
| Iterating on one path | `./tools/test.sh --guest NAME` or `cargo test -p <crate> <name>` |
| Before a pull request, in one repository | `dev test`: everything it must hold by itself, without a guest |
| Before landing on `main` | `./tools/test.sh --fast` (lint, host & DST tests, amd64 builds, `arch_boundary`, fast amd64 guests, `unsafe`, `rules`, `docs`, `size`) |
| Before `./tools/pin.sh` | `./tools/test.sh --full` (amd64 guest/boot matrix, amd64 builds, Miri, Loom, tool tests; `--only <axis>` runs `guests`, `aarch64`, `formal`, `miri`, `loom`, `kani`, `fuzz`, `bench`, or `tools` independently) |
| After touching any parser/boundary | `./tools/fuzz.sh --repo <repo>` (10 min/target clean; coverage floors never drop) |
| After touching a measured path | `./tools/bench.sh --only insns`, then KVM timings (`--compare A,B`) on idle host |
| Declaring a milestone | `SILICA_MILESTONE=<n> ./tools/test.sh --deep --fresh` (defaults to `--arch amd64`; adds fuzzing, Kani, benchmarks) |

`--fast`, `--full`, `--deep`, and nightly CI default to `--arch amd64`, while `arch_boundary` guards portability cheaply across architectures. `--arch all` is opt-in for cross-architecture work.

### 6.2 Verification Oracles by Layer

| Layer | Oracle |
| --- | --- |
| Kernel objects, caps, IPC | Step-by-step reference model (`tests/model.rs`); Kani proofs (`proofs.rs`); exhaustive revoke (`exhaustive.rs`); rights-attack suite (`tests/hostile.rs`) |
| Scheduler & SMP | Deterministic host simulation (`tests/sched.rs`); Loom concurrency models (`tests/loom_models.rs`) |
| Memory & syscalls | Model tests + Miri; syscall grammar fuzzer (`kernel-core/fuzz`, balanced Untyped, zero cap leaks) |
| IDL protocols | Normative wire vectors (`spec/IDL.md` §3.1), round-trip/skew/move tests, `dev check-protocols`, libFuzzer on decoders |
| Drivers & confinement | QEMU models, `harness`-only fault injection (`devmgr.inject=`), hostile driver (`virtio-rogue`), kill-under-load recovery (`<= 250 ms`), register trace + hardware-limit benchmark (real hardware M8) |
| Networking & storage | Linux tap interop + hostile peers (`interop`), RFC vectors, parser fuzzers, GPT/CoW crash-cut tests (M5) |
| Production hygiene | `server_image` boots production image (no `harness`) with every test hook word on cmdline and fails if any is present or obeyed |
| Boot & docs | 1/2/8/64 vCPUs x 256 MB/16 GB; `tools/check-docs.sh` (`UNSAFE_MODULES.md` table & compiled `file=` doc examples); `tools/repro.sh --system` byte-identical builds |
| Desktop & apps | Seeded DST sequence harness over the compositor core asserting window invariants; host render goldens (`tools/golden.sh`) in Light/Dark at 100%/200% scale compared per channel against approved PNGs; guest `desktopcheck` compares `capture_frame` output against goldens; `docs/` `file=` examples compile in `--fast` |

### 6.3 Performance, Size & Fuzz Gates
- **Hardware-limit self-measurement (`tools/bench.sh`):** Judge every metric against hardware physical limits (`os/bench/roofline.tsv`, `tools/profile.sh --roofline`) and Silica's own best (`os/bench/ratchet.tsv`), never against Linux.
- **Instruction counts (`insns_*`):** Exact, accelerator-independent, gated under TCG and KVM (`±1` insn jitter; `±2` for `insns_page_fault`).
- **Timings (KVM only, idle tuned host):** `host_tune` required (`+tuned`); opt-in `SILICA_BENCH_SHIELD=1` adds cgroup cpuset. Regression past `max(3 * MAD, repeat% of best)` fails (`repeat` default `1%`; `25%`/`40%` for host-jitter timer/sched metrics).
- **Open gaps (`os/bench/open.tsv`):** Known shortfalls with strict upper bounds (`OPEN` while `<= bound`, `ERROR` if worse). `--update-ratchet` tightens/removes entries and never loosens. No milestone may be declared over an open gap for a metric due by that milestone.
- **Mandatory metric groups:**
  - *Kernel (M2–M3):* `null_syscall`, `ipc_roundtrip*`, `ctx_switch*`, `page_fault`, `timer_overshoot*`, `ipc_pairs{1,8}`, `ipc_cross_pairs{1,4}`, `boot_userspace`, `spawn*`, `sched_latency_{p999,max}`; `ipc_scaling >= 7x`, `ipc_cross_scaling >= 3.5x`; `insns_*`.
  - *Devices (M3):* `blk_read4k_{qd1,qd1_p99,qd32}[_confined]`, `net_{rtt,rtt_p99,tx}[_confined]`; driver kill recovery `<= 250 ms` with zero lost committed writes.
  - *Server (M4):* `http_{p50,p99}`, `tcp_cpu_gb`, `boot_server`; idle memory within budget; `0` idle wakeups over 60 s; 24 h soak zero leak.
  - *Storage & Desktop (M5–M6):* `fs_open_read_close <= 2000 ns`, `fs_metadata_ops >= 400k ops/s`, `fs_write4k_sync_p99` self-ratchet; `<= 1` frame input-to-frame, `0` dropped frames/audio underruns, cold app start at hardware limit.
- **Size & fuzz:** `tools/size.sh` enforces §2 budgets; `tools/fuzz.sh` enforces `<crate>/fuzz/coverage-floor.tsv` (floors never decrease).

### 6.4 Hosted CI & Release Policy
- **Hosted CI (`.github/.github/workflows/`):** `alone.yml` tests a repository that needs no guest in one job, with only what it needs (`dev test`). `pre-merge.yml` routes docs-only changes to a fast gate and otherwise runs `--fast` in 5 shares + `check-deps.sh`, for the changed repository; `nightly.yml` runs 4 parallel axes (`full-amd64`, `formal` [Miri+Loom+Kani], per-repo `fuzz` matrix, `bench-insns`). Every job installs the published Silica toolchain that `workspace.toml` names by release and SHA-256.
- **Versioning & channels:** Platform API (`idl` + `libsys`) uses a monotonically increasing integer **API level**; OS releases use `YYYY.MM.patch` (`release/<version>` on `os`). Promote tested images without rebuilding: `nightly` (daily from M4), `beta` (weekly after 72 h soak + zero perf regression from M6), `stable` (every 6 weeks after 2 weeks clean in `beta`, upgrade/rollback verified, outside-dev trial complete, no earlier than M9).

---

## 7. Milestones & Device Arrival Schedule

Active open items live in [OPEN_WORK.toml](OPEN_WORK.toml) and `os/bench/open.tsv`.

**Universal gate (every milestone):** all due size/bloat budgets (§2) and performance gates (§6.3) pass with zero open gaps; boot matrix green (1/2/8/64 vCPUs x 256 MB/16 GB RAM); every new trust boundary has an attack test and 10 min clean fuzzing; every restartable component survives kill-under-load within deadline with zero leaks; declared once via `SILICA_MILESTONE=<n> ./tools/test.sh --deep --fresh` from a fresh clone with zero skips.

| M | Name | Exit Gate & Devices |
| --- | --- | --- |
| **M0** | Harness | Stub kernel builds 3 targets; `--fast` `< 60 s`; IDL compiler matches wire vectors; failing test prints 1 `ERROR:`; reproducible byte-identical builds. |
| **M1** | Kernel Core | Boots OVMF across boot matrix, serial console, UEFI framebuffer, boot entropy, wall-clock handoff; userspace syscall/exit; fault delivery; symbolized panic backtrace; 10 min syscall fuzz clean; model tests & M1 budgets pass. |
| **M2** | IPC, SMP, Caps | Per-CPU timers, userspace IRQ routing; 1M IPC round trips on 8 vCPUs + mid-call revocation (`Gone`); Untyped exhaustion isolated; cap fuzz + Kani + exhaustive revoke + Loom clean; docs-only echo client/server; debug inspect; `aarch64` parity; M2 perf gates met. |
| **M3** | Drivers & Services | PCIe ECAM + hotplug; `virtio-{blk,net,console,input,rng}`, `nvme`; framebuffer text console + kernel panic screen; shutdown/reboot; confined drivers hit hardware-limit throughput/p99 and recover from kill-under-load `<= 250 ms` with zero lost committed writes; hostile `virtio-rogue` fails every boundary; fault injection contained; hotplug disk add/remove; `trace`/`log`/`caps` inspectable. |
| **M4** | Network Server *(Server Deliverable)* | RTC, NTP/NTS, `e1000e`, hardware watchdog; DHCP/static net; serves 10k concurrent HTTP requests (64 conns, 1 KB–1 MB hash-verified, 0 errors) over `virtio-net` and `e1000e`; Noise IK remote management inspects/restarts/updates safely; `netd` kill resumes `<= 1 s`; parsers fuzzed 10 min; Linux tap interop green; 24 h mixed soak leak-free; `0` idle wakeups over 60 s; boot, idle-memory, and TCP gates met. |
| **M5** | Storage, Security & Updates | NVMe/AHCI + multi-namespace disks, TPM 2.0; disk install, A/B update + corrupt-B auto-rollback; power-cut crash consistency at every block boundary; full-disk clean errors; Secure/measured boot + TPM2 FDE; sandboxed WASI & C-ABI apps enforce directory grants + mid-run revocation; unmodified Rust `std` program passes; storage gates met. |
| **M6** | Desktop *(Desktop Deliverable)* | GOP + `virtio-gpu` (dual output), xHCI + USB HID hotplug, `virtio-sound` + HDA; login -> terminal + file manager + settings with glass panels at 60 fps software 1080p on 4 vCPUs, `<= 1` frame input-to-frame; saved doc survives forced power-off; compositor/app kill restores session; `0` idle wakeups; screenshot goldens, keyboard nav, full accessibility tree. |
| **M7a** | App Platform & SDK | WASI 0.2 component runtimes with strict capability sandboxing (zero ambient FS/net/env); clean-room outside-dev SDK trial builds/packages a GUI app from docs alone; desktop launcher discovers and runs installed `pkgstore` apps dynamically; `hosted/` C-ABI boundary audited capability-native (§3). |
| **M7b** | Real Browser (Servo) | Dedicated `project-silica/servo` repo builds real Servo (`servoshell`-grade UX: multi-tab browsing, bookmarks, history, omnibox/search, downloads, full WebPKI HTTPS) packaged as a signed `pkgstore` bundle and launched like any normal app under capability isolation on real websites. |
| **M7c** | Native Self-Hosting | Dedicated `project-silica/` toolchain repo builds native Silica `rustc`, `cargo`, and `rust-lld` (targeting Silica directly, without a Linux/musl shim) packaged as a signed `pkgstore` bundle; on-device `cargo build` of an SDK GUI app and the Silica kernel reproduces host build bytes. |
| **M8** | Real Hardware & GPU | Reference laptop + reference server (`--full` green): Wi-Fi, BT, audio, external display, battery/thermal/lid/100 suspend/resume cycles, native GPU, camera, USB storage; server NVMe/NIC at wire/hardware limit; 1 week laptop dogfooding; Vulkan Venus conformance subset; `riscv64` boots. |
| **M9** | Virtualization & Release | `Vcpu` hypervisor boots isolated guest; 72 h soak on both reference machines; blank/corrupt recovery installer; outside-dev trial fixed; independent security review zero high findings; signed release + SBOM. |
