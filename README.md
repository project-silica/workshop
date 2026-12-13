# Silica

Silica is a capability-based operating system written in Rust: a zero-heap microkernel (`< 12k` LOC core), isolated userspace drivers and services, typed IDL protocols, zero ambient authority (`no fork`, signals, TTYs, `uid 0`, or global namespace), and native encrypted binary-RPC management.

It boots SMP on `x86_64` and `aarch64` under QEMU, confines DMA via IOMMU, serves HTTP/TCP and Noise IK remote management, and ships a `~3 MiB` production server image.

## Quick Start

```sh
git clone https://github.com/project-silica/workshop.git
cd workshop
./bootstrap.sh
./tools/init.sh
./tools/boot.sh --system          # x86_64 system image (add --arch aarch64 for Arm)
./tools/test.sh --fast            # lint, host tests, builds, fast guest suite
```

## Documentation & Layout

- [AGENTS.md](AGENTS.md) — Engineering workflow, autonomy contract, and commands.
- [spec/SPEC.md](spec/SPEC.md) — Single authoritative OS specification (invariants, ceilings, architecture defaults, verification, milestones).
- [spec/IDL.md](spec/IDL.md) — IDL grammar, wire format, and Rust codegen.
- [spec/UNSAFE_MODULES.md](spec/UNSAFE_MODULES.md) — Machine-parsed `unsafe` allowlist.
- [spec/OPEN_WORK.toml](spec/OPEN_WORK.toml) — Active work backlog.
- [docs/SDK.md](docs/SDK.md) & [docs/RUNTIMES.md](docs/RUNTIMES.md) — Application SDK, WASI 0.2, and capability-scoped C ABI guides.
- Sub-repositories pinned in `bootstrap.pins`: `idl/`, `kernel/`, `system/`, `os/` (`tools -> os/tools`), and `.github/`. Each has its own `README.md`.
