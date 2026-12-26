# Silica

Silica is a capability-based operating system written in Rust: a zero-heap microkernel (`< 12k` LOC core), isolated userspace drivers and services, typed IDL protocols, zero ambient authority (`no fork`, signals, TTYs, `uid 0`, or global namespace), and native encrypted binary-RPC management.

It boots SMP on `amd64` and `aarch64` under QEMU, confines DMA via IOMMU, serves HTTP/TCP and Noise IK remote management, and ships a `~3 MiB` production server image.

## Quick Start

```sh
git clone https://github.com/project-silica/workshop.git
cd workshop
./bootstrap.sh
./tools/toolchain.sh --prebuilt    # Silica's compiler, C library and linker
./tools/init.sh
./tools/boot.sh --system          # amd64 system image (add --arch aarch64 for Arm)
```

Run `./tools/test.sh --fast` for lint, host tests, builds and guest checks.
You can also [build the toolchain](docs/RUNTIMES.md#2-native-silica-ccrust-toolchain--capability-scoped-c-abi) from its sources.

## Desktop

Run `./tools/boot.sh --desktop --gui --resolution 1920x1080`. In Settings,
open Displays to change the virtual scanout or the session scale. On a
firmware-only framebuffer, resolution stays fixed. The virtual GPU accepts
host resizes at least 800 pixels wide and 600 high, up to the pixel count of
1920×1080. Outside that range the previous mode stays active. Run
`./tools/test.sh --guest desktop_virtio` for the live GPU test, or
`./tools/test.sh --guest desktop` for the fixed framebuffer.

Each Terminal tab starts in the signed-in user's home. Use `ls`, `cd`,
`cat`, `cp`, `mv`, `rm` and `open`. Quote names with spaces. Both `/` and
`~` refer to the granted home. `cp` copies a file to a new name, and `mv`
moves a file or directory to a new name. `rm` moves an entry to `~/Trash`
and refuses to overwrite an existing entry. `cat` prints UTF-8 files up to
64 KiB. For larger documents, `open` sends a read-only file capability to
the associated application.

## Documentation & Layout

- [AGENTS.md](AGENTS.md) — Engineering workflow, autonomy contract, and commands.
- [spec/SPEC.md](spec/SPEC.md) — Single authoritative OS specification (invariants, ceilings, architecture defaults, verification, what a stable release holds).
- [spec/IDL.md](spec/IDL.md) — IDL grammar, wire format, and Rust codegen.
- [spec/UNSAFE_MODULES.md](spec/UNSAFE_MODULES.md) — Machine-parsed `unsafe` allowlist.
- [spec/OPEN_WORK.toml](spec/OPEN_WORK.toml) — Active work backlog.
- [Porting toolkits](docs/PORTING_TOOLKITS.md) includes a complete Surface adapter and a build from the printed source.
- [docs/SDK.md](docs/SDK.md) & [docs/RUNTIMES.md](docs/RUNTIMES.md) — Application SDK, WASI 0.2, and capability-scoped C ABI guides.
- Sub-repositories, listed and pinned in `workspace.toml`: `devtools/`, `idl/`, `kernel/`, `system/`, `os/` (`tools -> os/tools`), and `ci/`, which holds the `.github` repository. Each has its own `README.md`.
- `./bootstrap.sh --toolchain` also checks out the pinned `toolchain/`, `llvm-project/`, `mlibc/` and `rust/` sources.
