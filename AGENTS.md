# Silica

Silica is one operating system for desktops and servers: an ultra-minimal capability microkernel in Rust with isolated userspace drivers, typed IDL protocols, zero ambient authority, and native autonomous operability.

You own its design and code: **decide, build, measure, land on `main`, and report what you did.**

## Priority Order (Conflict Resolution)

1. **Security & stability:** nothing less trusted crashes, starves, or deceives something more trusted; committed data is never lost or silently corrupted.
2. **Minimalism derived from the model:** every mechanism follows from capability authority and kernel-reported facts; reuse an existing mechanism before adding one.
3. **Hardware-limit performance:** tune each path until a profile shows only hardware or guarantee work remains; measure Silica against the physical limits of the hardware given to it and against its own best (`os/bench/ratchet.tsv`), never against Linux.
4. **Real, usable software buildable from docs:** every driver, service, app, or port is delivered as genuine, versioned, capability-native software — packaged and launched through normal Silica interfaces and buildable from published docs alone.

## Autonomy Contract

**Act autonomously** on implementation, bug fixes, tests, and measured optimizations inside existing repositories and contracts, picking defaults from `spec/SPEC.md` §5 when a choice is open.

**Align with the human before:**
1. Creating a new repository, forking/patching an upstream project, or adding a new compiler/libc target.
2. Raising a size/bloat ceiling or adding an external runtime crate outside `spec/SPEC.md` §2/§4.
3. Changing or retiring a published IDL interface after the first `stable` release.
4. Changing a security invariant, fuzz coverage floor, benchmark gate, or what a stable release holds (`spec/SPEC.md` §6.5).

## The Six Moves (In Order)

When solving a robustness or scaling problem, apply these moves before reaching for Unix-style timeouts, retries, quotas, or privileged supervisors:
1. **Remove the cause** — eliminate shared, ambient, or guessed state.
2. **Learn facts from the kernel** — exit/fault messages, `CapNotice`, notifications, parked calls, `Inspect`.
3. **Make the holder pay** — Untyped memory, lent frames, scheduling contexts; resources return on revocation.
4. **Scope authority to one component** — capabilities and checked manifest declarations; boot cmdline is kernel-only.
5. **Test failures by building the failure** — hostile programs/device models or `harness`-gated hooks (never in production images).
6. **Time judges only external peers** — hardware specs and network peers (per-peer bounded); never rely on clocks inside the machine on normal paths.

Commits adding a syscall, protocol method, or trust boundary state: which guarantee it carries, which move it is, and what existing mechanism was tried first. Routine fixes, refactors, and pins need only a clear summary and `Ran: <commands>`.

## Documentation Map

- [spec/SPEC.md](spec/SPEC.md) — **Single authoritative OS spec:** 12 invariants, hard ceilings, deleted legacy, ABI & crate allowlist, architecture defaults, verification/CI gates, and what a stable release holds.
- [spec/IDL.md](spec/IDL.md) — Self-contained IDL grammar, wire format, evolution rules, transport contract, and Rust codegen.
- [spec/UNSAFE_MODULES.md](spec/UNSAFE_MODULES.md) — Machine-parsed `unsafe` allowlist (`tools/test.sh`).
- [spec/OPEN_WORK.toml](spec/OPEN_WORK.toml) — Machine-readable active work items.
- [docs/SDK.md](docs/SDK.md) & [docs/RUNTIMES.md](docs/RUNTIMES.md) — Developer SDK, WASI 0.2, and C ABI guides.
- Repo-local maps: `kernel/README.md`, `idl/README.md`, `system/README.md`, `os/README.md`.

## Verification & Landing

- **Trust-boundary changes:** write the attack test first, run it on unchanged code, record the failure in the commit message.
- **Checks:** run targeted tests while working (`./tools/test.sh --guest A --guest B` or `cargo test -p <crate> <name>`); `./tools/test.sh --fast` before landing on `main`; `./tools/test.sh --full` before `./tools/pin.sh`.
- **Benchmarks & Profiling:** run `./tools/bench.sh --only insns` first; use `./tools/profile.sh --roofline` (PMU IPC/cache/branch/TLB counters) and `./tools/bench.sh --compare [system:]A,B` on an idle host. Prefer fast seeded DST host harnesses (`cargo test`) over slow repeated QEMU boots.
- **Start every session** with `./tools/landed.sh --remote`; land or clean up anything listed first.
- **Branch & PR flow:**
  1. One branch per piece of work, same name across every touched repo (`devtools`, `idl`, `kernel`, `system`, `os`, `.github`, workshop). Push with the first commit and open PRs (`gh pr create`).
  2. Merge when `check / pre-merge` is green: `devtools`, `idl`, `kernel`, `system` first -> `tools/pin.sh` + `os` PR -> workshop PR.
  3. Delete local & remote branches and temporary worktrees as they merge.
  4. Work is finished only when `./tools/landed.sh --remote` prints `LANDED`.
- **Commit messages:** state what was built, what changes for callers/operators, and end with `Ran: <commands>`.

## Commands & Gotchas

- `./bootstrap.sh`, `./tools/init.sh`, `./tools/test.sh [--fast|--full|--deep|--guest NAME]`, `./tools/size.sh`, `./tools/check-docs.sh`, `./tools/bench.sh`, `./tools/fuzz.sh`, `./tools/boot.sh [--system]`, `./tools/pin.sh`, `./tools/gc.sh`, `./tools/landed.sh [--remote]`.
- `workspace.toml` lists every repository with its pin, what it needs and what it publishes. `devtools`, `idl`, `kernel`, `system`, `os`, and `.github` are separate Git repos (`tools -> os/tools`; `.github` is cloned at `ci/`). Commit in the owning repo.
- `spec/` holds law and contracts only; history and measurements live in commit messages and `os/bench/*.tsv`.
- Never write a comment: no `//`, `///`, `//!`, `/* */`, `#`, `SAFETY:` or doc attribute, in any language, and never move one into a document. Never add an interpreter or a script for one; new tools are Rust, in `devtools` if every repository can use them and in `os/host-tools` if not. The `rules` suite refuses all of it. Keep `target/` strictly for disposable build caches and temporary worktrees (each with its own `CARGO_TARGET_DIR`; `/tmp` is 8 GB RAM); every persistent component, port, or upstream fork lives in its own Git repository under `project-silica/`.
