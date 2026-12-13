# Silica Open Design Spaces & Default Architecture

Everything in this file is **open to autonomous agent iteration, experimentation, and optimization** without asking for permission—provided `spec/INVARIANTS.md` holds and the change wins on measurement (`tools/bench.sh --only insns`, KVM timings, Miri/Loom/fuzz clean).

When an agent needs a concrete design to build right now, **use the decided default below** instead of stalling with clarifying questions.

## 1. Kernel Concurrency, Memory & Hot Paths

- **Locking:** Move progressively off stop-the-world `go_global()` to local/pair locks.
  - *Default:* Per-`AddressSpace` structure lock (`AsHeader`), local/pair single-frame `Unmap`, lock-free/local self `Inspect`, and `Stall::turn` (10 s) on every kernel spinlock. Every multi-object teardown (`revoke_waiters`, `finalise_queue`, `finalise_sched`, `retype` zeroing) must be resumable via `must_pause()`.
- **VM & TLB:**
  - *Default:* Page-table-directed `unmap_range` (never scan `AsHeader::maps`); selective `invlpg` shootdowns for <= 32 pages before falling back to PCID/ASID bump; page-selective IOTLB + pipelined multi-DMAR flush on VT-d.
- **IPC Capability Metadata:**
  - *Default:* Write the 4-bit `ObjectType` of each transferred capability (up to 4) into a reserved word in the receiver's IPC buffer so `Handle::object_type()` costs 0 syscalls.
- **Idle Watch & Power:**
  - *Default:* Measure hardware `HLT` wake cost at boot and cap `IDLE_WATCH_MAX_NS` at `2 * halt_wake_ns` (max 16 us), activating watch polling only when the CPU has no other runnable `SchedContext`. Update `IrqWatch::cpu` on `irq_move`.
- **Architecture Parity:**
  - *Default:* Optimize `aarch64` syscall entry/exit to match `x86_64` (callee-clobbered register subset, lazy FPU via `CPACR_EL1.FPEN`, conditional `dsb ish`). Real-hardware confinement priority: VT-d RMRR -> AMD-Vi (`IVRS`) -> Arm SMMUv3 -> `riscv64`.

## 2. Placement & SMP Topology

- **Mechanism in kernel, policy in userspace:**
  - *Default:* Kernel passes flat per-CPU topology (`llc_domain`, `numa_node`, `smt_sibling`, `core_kind`) in `RootInfo`. `init` places management services (`init`, `logd`, `devmgr`, `remote`) on housekeeping CPU 0 and co-locates data-plane chains (`virtio-net`/`e1000e` + `netd` + `httpd`, `nvme`/`virtio-blk` + `partitions`) in one LLC domain on dedicated cores. `devmgr` gives every driver its **own** `SchedContext`.
- **Data-plane scaling:** Per-CPU `silica-queue` pairs, multiqueue virtio-net/NVMe, flow-sharded `netd`—enabled only when measured better at 1/2/8/64 vCPUs with zero idle wakeups.

## 3. Drivers, Storage & Networking

- **Drivers:** Native Rust (`#![forbid(unsafe_code)]`) against class frameworks. Behavior doc (`BEHAVIOR.md`), register specs, fuzzing, fault injection (`harness`), benchmark against the device's hardware limit and Silica's own ratchet.
- **Userspace RAII:** All owned frames, endpoints, and handles must clean up via `Drop` (no manual-free `Memory`/`Channel` leaks, no `Box::leak` in long-running services). `rt::ipc` buffers/incoming slots live in TLS.
- **Storage (M3–M5):**
  - *Block & partitions:* `silica_queue` zero-copy rings; `partitions` narrows block capabilities per GPT partition (primary + backup fallback, 64-bit partition ID).
  - *Native FS (M5 default):* One CoW B+tree whose every block is AEAD-sealed under the pointer that names it, so the superblock authenticates and encrypts the whole volume and no block filter sits under it; `sync` = data + one superblock carrying a redo log, one flush; volume key in wrapped key slots (machine secret, TPM2 policy, recovery key); capabilities are badges, so `fsd` keeps no open-file table; the volume key lives in a process of its own, `fskey`, that seals and opens blocks in a frame the service lends it, so the address space every file call enters holds no key to the blocks; entries are placed by keyed SipHash-2-4.
  - *Package store (default):* A bundle is named by the BLAKE2s-256 of a manifest that names each file by its own, signed by both Ed25519 and ML-DSA-87 keys the boot archive carries; files are kept once by digest on the native volume and a bundle's directories are served read-only from its manifest, handing out the filesystem service's own file capabilities, so the store is never on the way of a file's bytes.
  - *Other systems' volumes (default):* FAT12/16/32 and exFAT read-write, ext2/3/4 and ISO 9660 read-only; one process per volume holding one partition and 4 MiB, started by a supervisor that reads none of the volume and never calls or waits for that process; closing a volume is revoking its endpoint; object numbers for formats without them are a bounded table of the objects used last, never reused.
  - *A/B verified boot (default):* An installed disk is the firmware's partition with the loader alone, a boot state, two slots each holding one whole signed system, and the data partition; the running slot is never written; an update is read back from the disk and checked as the loader will before it is put on trial; a slot on trial loses a boot before each try and becomes the system only when every boot service that provides a protocol has served, else the loader gives up on it after two boots (no clock decides); installing copies the loader's partition and the running slot, and writes the table last.
  - *Boot trust (default):* The loader boots only a kernel, archive, and command line signed together by both Ed25519 and ML-DSA-87 keys built into it, at an epoch not below the machine's own; it measures them into the TPM and keeps the machine secret sealed there to the firmware and loader measurements, closing the policy before the kernel runs; a machine without a TPM keeps the secret in a firmware variable, which protects a disk that leaves the machine and nothing more.
- **Networking (M4):** Zero-alloc wire parsers in `silica-inet`; zero-copy RX path (DMA frame -> client TCP stream without intermediate stack/heap copies); intrusive ready + timer structures (no O(N) connection scans); DHCPv4/v6 + provisioned `net.config` static config + SNTP/NTS + IPv6/UDP/DNS/TLS 1.3/QUIC/WireGuard.

## 4. IDL & Protocol Ergonomics

- **Single source of truth in `.idl`:**
  - *Default:* Declare `scopes`, per-method `requires`, and `deprecated` in `.idl`; return wire status `6 = permission_denied` automatically on scope mismatch; pass `Caller` (badge + scope helper) to `Server`/`dispatch`; support `ReplyOrPark` natively; remove `<C>` from `Array<'a, T>`; generate `encoded_len()` and `TypedEndpoint<P, C>`; decouple `Client` from its 4 KiB buffer; export machine-readable `silica-idlc schema --format json`.

## 5. Agent-First Telemetry, Operations & Human Control Knobs

Silica treats AI agents as **primary operators** speaking typed binary IDL, bounded by **kernel-enforced human authority**:

- **Structured logs (`logd` v3):** Packed binary `LogRecordHeader` (`seq`, `mono_ns`, `wall_ns`, `instance_gen`, `trace_id`, `level`, `flags`, compact k/v, message) in lock-free per-service rings + kernel log ring ingestion (`C30`) + dedicated tamper-evident `audit` ring. Queryable by cursor/level/generation + zero-poll `watch` notification.
- **Structured telemetry:** Typed `service_metrics`, `kernel_metrics`, `watch_events`, `last_crash` (`system.Manager`), `list_all` including undriven/DMA-fault counts (`device.Manager`), and `silica.net.Inspect` (interface/NTP/drops/TCP table).
- **Unified Agentic CLI (`tools/silica` + guest `shell --json`):** Auto-JSON on non-TTY or `SILICA_AGENT=1`, `--format json|ndjson|table`, `--fields`, `--limit`, `--cursor`, deterministic exit codes (`0` ok, `1` op error, `2` usage, `3` permission denied, `4` transport/timeout, `5` approval required), `silica schema`, `silica remote whoami`, pipelined 64 KiB `deploy --dry-run --wait-healthy` streaming directly into `init`'s lent frame.
- **Human Control Knobs (non-bypassable):**
  1. Per-owner attenuated capabilities minted by `init` (`observer`, `operator`, `deployer`; zero ambient union-of-scopes in `remote`).
  2. Instant O(1) `CapRevoke` freeze/kill-switch from local console or break-glass human key.
  3. Policy modes (`autonomous | approve-mutations | read-only`) with dual-key `plan_hash` approval tokens for mutations.
  4. Governing services (`machine`, `secrets`, `key`, `init`, `devmgr`, `remote`, `audit`) unreachable by autonomous agent keys; mandatory `trial` auto-rollback on every update.
  5. Per-owner rate, staging-byte, and session-TTL caps persisted in `keep` page + non-agent-writable `audit` ring.

## 6. Graphics, Desktop & App Platform (M5–M9)

- **Desktop (M6):** Single-process compositor + damage-tracked SIMD software renderer (`wgpu` / Venus + one native GPU at M8), retained-mode toolkit with accessibility tree from widget #1, sealed user credentials, and a dynamic Dock / Command Prism populated from installed `pkgstore` bundles (built-in apps are bundles too).
  - *Roles (default):* The compositor owns outputs, windows, input routing, window shape (rounded corners, elevation shadows, rim), the translucent material behind client-declared regions, the cursor, lock enforcement and capture; it never calls into a client. The shell (Dock with its status cluster, Command Prism, notifications, app switcher, login and lock UI) is its own restartable client holding `shell`-scoped capabilities. Apps declare drag, control and material regions; the compositor keeps no copy of client geometry.
  - *Identity (default):* An app's identity is the badge on the compositor endpoint sessiond grants it, never a string the app sends.
  - *Toolkit (default):* `silica_ui::kit` — a retained node tree with stable ids, stack layout measured by shaped text, per-node damage, a focus manager and one accessibility node per widget; every size, color, radius, shadow, duration and material parameter comes from design tokens, every visible string from a message catalog. Apps render at device scale from `scale_pct`.
  - *Material (default):* One glass path in the compositor: backdrop downsampled and blurred in linear light, saturation boost, tint, a refraction band along the region's edge, a specular rim and a luminance-adaptive tint for legible text; recomputed only when what lies beneath is damaged; "reduce transparency" swaps it for opaque tokens.
  - *State delivery (default):* Level state (size, scale, focus, tile, theme, accent, closed) is a slot in the shared ring rewritten in place; only edge events queue, and only coalescible pointer motion may be dropped.
- **Software platform:** Native IDL bindings (Rust, C/C++ via C-ABI `libsys`, LLVM target for Zig/Swift), WASI components (1:1 handle-to-capability mapping for Python/JS), real Servo browser packaged from its own `project-silica/servo` repo (M7b), native self-hosting toolchain from its own repo (M7c), and `Vcpu` hypervisor for isolated guests (M9).
  - *Hosted runtime (`system/hosted`, `silica.o` + `silica.h`):* A minimal capability-scoped C/Rust runtime whose files are exclusively the directory capabilities granted by `dirs=<name>:<grant>[:r]` (paths never leave them; a revoked grant fails with `EACCES`). Full self-hosting Rust `std` support targets Silica natively rather than layering a Linux/musl syscall emulation shim.
  - *WebAssembly (`silica-wasm` + `wasi` host):* An in-house `no_std`, `#![forbid(unsafe_code)]` interpreter validated whole at load with holder-reserved memory, lowering WASI 0.2 so every handle is a capability. Keeping an interpreter preserves W^X (no runtime code generation) and the core-text ceiling; a JIT is revisited only with a measured workload that needs it.
