# Verification, Benchmarks, CI & Release Gates

A change is finished when the integrated image boots with it, a test exercises it through the real caller interface, failure paths explain what failed and why, and performance/size gates hold. Never loosen a test, fuzz floor, budget, or gate to pass.

## 1. Test Tiers & Evidence Cache (`tools/test.sh`)

Every check is keyed by its inputs in `target/evidence/` (`tools/lib/evidence.sh`); passed units replay without re-running, failures are never cached. Timing-sensitive guest tests (`quiet` / `QUIET_SYSTEM`) run alone first.

| Trigger | Command |
| --- | --- |
| Iterating on one path | `./tools/test.sh --guest NAME` or `cargo test -p <crate> <name>` |
| Before landing on `main` | `./tools/test.sh --fast` (lint, host & DST tests, x86_64 builds, `arch_boundary`, fast x86_64 guests, `unsafe`, `no_python`, `docs`, `size`) |
| Before `./tools/pin.sh` | `./tools/test.sh --full` (x86_64 guest/boot matrix, x86_64 builds, Miri, Loom, tool tests; use `--only <axis>` to run `guests`, `aarch64`, `formal`, `miri`, `loom`, `kani`, `fuzz`, `bench`, or `tools` independently) |
| After touching any parser/boundary | `./tools/fuzz.sh --repo <repo>` (10 min/target clean; coverage floors never drop) |
| After touching a measured path | `./tools/bench.sh --only insns`, then KVM timings (`--compare A,B`) on idle host |
| Declaring a milestone | `SILICA_MILESTONE=<n> ./tools/test.sh --deep --fresh` (defaults to `--arch x86_64`; adds fuzzing, Kani, benchmarks) |

**Architecture focus without lock-in (`--arch x86_64|all`):** `--fast`, `--full`, `--deep`, and nightly CI all default to `--arch x86_64` (zero `aarch64`/`riscv64` cross-builds or QEMU TCG emulation), while `arch_boundary` (zero stray `target_arch` in `kernel-core`, `abi`, `idl`, or portable `system` crates) continues to guard portability cheaply. `--arch all` remains opt-in when cross-architecture work is explicitly scoped back in.

## 2. Verification Oracles by Layer

| Layer | Oracle |
| --- | --- |
| Kernel objects, caps, IPC | Step-by-step reference model (`tests/model.rs`); Kani proofs (`proofs.rs`); exhaustive revoke (`exhaustive.rs`); rights-attack suite (`tests/hostile.rs`) |
| Scheduler & SMP | Deterministic host simulation (`tests/sched.rs`); Loom concurrency models (`tests/loom_models.rs`) |
| Memory & syscalls | Model tests + Miri; syscall grammar fuzzer (`kernel-core/fuzz`, balanced Untyped, zero cap leaks) |
| IDL protocols | Normative wire vectors (`spec/IDL.md` §3.1), round-trip/skew/move tests, `check-protocols.sh`, libFuzzer on decoders |
| Drivers & confinement | QEMU models, `harness`-only fault injection (`devmgr.inject=`), hostile driver (`virtio-rogue`), kill-under-load recovery (`<= 250 ms`), register trace + hardware-limit benchmark (real hardware M8) |
| Networking & storage | Linux tap interop + hostile peers (`interop`), RFC vectors, parser fuzzers, GPT/CoW crash-cut tests (M5) |
| Production hygiene | `server_image` boots production image (no `harness`) with every test hook word on cmdline and fails if any is present or obeyed |
| Boot & docs | 1/2/8/64 vCPUs x 256 MB/16 GB; `tools/check-docs.sh` (required docs, `UNSAFE_MODULES.md` table & retired specs); `tools/repro.sh --system` byte-identical builds |
| Desktop & apps | Seeded DST sequence harness over the compositor core (input, configure, attach, commit, resize, tile, lock, client death, restart) asserting window invariants; host render goldens (`tools/golden.sh`) for every widget and screen in Light and Dark at 100% and 200% scale, compared per channel against approved PNGs, with changes shown in the PR for human approval; guest `desktopcheck` compares `capture_frame` output with the same goldens; doc examples in `docs/sdk` compile in `--fast`; the hardcoding gate (`os/host-tools` `hardcode`, ratchet `os/bench/hardcode.tsv`) rejects user-visible literals outside message catalogs and drawing constants outside tokens |

## 3. Performance & Size Gates

### 3.1 Benchmark Rules (`tools/bench.sh`)
- **Hardware-limit self-measurement (no Linux benchmark target):** Every metric is judged against the physical limits of the hardware given to it (`os/bench/roofline.tsv`: instruction/cycle floor, cache/TLB budget, storage/NIC wire rates, DRAM bandwidth, scaling) and against Silica's own best (`os/bench/ratchet.tsv`). `ratchet.tsv` blocks regressions; `roofline.tsv` + `tools/profile.sh --roofline` prevent self-ratchet complacency. Never gate against Linux or stop optimizing because another OS is slower (the Cobra Effect); profile every hot path until only hardware or guarantee work remains.
- **Instruction counts (`insns_*`):** Exact, accelerator-independent, gated under TCG and KVM (`±1` insn jitter; `±2` for `insns_page_fault`). Always profile count increases with `tools/profile.sh`.
- **Timings (KVM only, idle tuned host):** `host_tune` required (`+tuned` host tag); opt-in `SILICA_BENCH_SHIELD=1` adds cgroup cpuset `host_shield` (`+tuned+shielded` host tag) on headless hosts. Default `--runs 5` (`10,000+` micro-bench iterations; `2,048` for `fault`).
- **Ratchets (`os/bench/ratchet.tsv`):** Best recorded result per metric. Regression past `max(3 * MAD, repeat% of best)` fails (`repeat` default `1%`; `25%`/`40%` for host-jitter timer/sched metrics).
- **Open gaps (`os/bench/open.tsv`):** Known shortfalls with strict upper bounds (`OPEN` while `<= bound`, `ERROR` if worse). `--update-ratchet` tightens/removes entries and never loosens. **No milestone may be declared over an open gap for a metric due by that milestone.**

### 3.2 Mandatory Metric Gates

| Group | Metrics & Gates (From Milestone) |
| --- | --- |
| **Kernel (M2–M3)** | Hardware-limit targets + `ratchet.tsv` self-ratchet on `null_syscall`, `ipc_roundtrip*`, `ctx_switch*`, `page_fault`, `timer_overshoot*`, `ipc_pairs{1,8}`, `ipc_cross_pairs{1,4}`, `boot_userspace`, `spawn*`, `sched_latency_{p999,max}`; `ipc_scaling >= 7x`, `ipc_cross_scaling >= 3.5x` (M2); `insns_*` instruction-count ratchets (M2) |
| **Devices (M3)** | Hardware-limit targets + `ratchet.tsv` self-ratchet on `blk_read4k_{qd1,qd1_p99,qd32}[_confined]`, `net_{rtt,rtt_p99,tx}[_confined]`; driver kill recovery `<= 250 ms` with zero lost committed writes (M3) |
| **Server (M4)** | Hardware-limit targets + `ratchet.tsv` self-ratchet on `http_{p50,p99}`, `tcp_cpu_gb`, `boot_server`; idle memory within tight fixed budget; `0` idle wakeups over 60 s; 24 h soak zero leak |
| **Storage & Desktop (M5–M6)** | `fs_open_read_close <= 2000 ns`, `fs_metadata_ops >= 400k ops/s`, `fs_write4k_sync_p99` self-ratchet (M5); `<= 1` frame input-to-frame, `0` dropped frames/audio underruns, cold app start at hardware limit (M6) |

### 3.3 Size & Fuzz Gates
- `tools/size.sh` enforces every budget in `spec/INVARIANTS.md` §2 across all built architectures (`x86_64`, `aarch64`), checking `.text+.rodata`, `.data+.bss`, `.text.fast*`, zero kernel heap symbols/code, syscall count, and object-type count.
- `tools/fuzz.sh` enforces `<crate>/fuzz/coverage-floor.tsv`; floors never decrease.

## 4. Hosted CI & Release Policy

- **Hosted CI (`.github/.github/workflows/`):** `pre-merge.yml` detects docs-only changes in a fast gate and otherwise runs 4 sharded `--fast` jobs (with impact-scoped PR guests) + `check-deps.sh`; `nightly.yml` runs 4 parallel axes (`full-x86_64`, `formal` [Miri+Loom+Kani], per-repo `fuzz` matrix, `bench-insns`). `os/tools/image/Containerfile` (`ubuntu:26.04`) defines the pinned reproducible toolchain image (`tools/toolchain-image.sh check`).
- **Versioning:** Platform API (`idl` + `libsys`) uses a monotonically increasing integer **API level**; OS releases use `YYYY.MM.patch` (`release/<version>` on `os`); component repos have no tags/versions.
- **Release channels (promote tested images without rebuilding):**
  - `nightly`: daily from green nightly `os/main` (from M4)
  - `beta`: weekly from nightly passing 72 h soak + zero perf regression (from M6)
  - `stable`: every 6 weeks after 2 weeks clean in `beta`, upgrade/rollback verified, and outside-developer trial complete (no earlier than M9).
