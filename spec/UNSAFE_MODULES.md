# Modules allowed to contain unsafe code

`tools/test.sh` reads this table: an `unsafe` block or impl in any file outside these paths fails the `unsafe` check. State each use's invariant at the call site.

| Repo | Path | Why `unsafe` is needed |
| --- | --- | --- |
| kernel | `kernel-core/src/mem.rs` | A capability's physical address as a reference to the kernel object there; zeroing and copying physical memory |
| kernel | `kernel/arch/` | Entry and exit stubs, context switch, boot trampoline, CPU features, control registers, port and MMIO access |
| kernel | `boot-uefi/src/` | UEFI calls, loading the kernel image, the jump to it |
| kernel | `libsys/src/arch/`, `libsys/src/buffer.rs` | The syscall instruction, the timestamp counter, process entry; the IPC buffer's words (`libsys/src/lib.rs` exports `unsafe fn` wrappers with no `unsafe` blocks) |
| kernel | `roottest/src/` | The in-OS test program: deliberate faults, thread entries, code it writes and runs |
| kernel | `kernel-core/tests/support/`, `kernel-core/src/proofs.rs`, `kernel-core/src/exhaustive.rs` | Host memory presented to the kernel as physical memory in tests and proofs |
| kernel | `kernel-core/tests/loom_models.rs` | State a modelled lock protects, as a loom `UnsafeCell` |
| kernel | `accel/src/` | For programs only, never the kernel or the loader (`tools/check-deps.sh`): calls to code built for processor features, made only when the kernel names them (`Features`); vector loads and stores (`arch/`); `mem`, which copies, sets, compares and searches memory by pointer, and its C names (`mem/c.rs`) |
| system | `rt/src/` | Process entry and panic handler; the IPC buffer (and a reply written in place there); `mem` (own/lent memory as `Mmio`, buddy blocks, `SharedMemory` and `OwnedObject` drop, `ReadLentMemory` as a mutable slice of memory lent only read-only); `heap`; `log`, `random` |
| system | `shm/src/` | `mmio` (checked volatile access to a mapped range, write-combining copies in `arch/wc_copy.rs`) and `ring` (records and bytes in memory a hostile peer also writes), shared by `silica_rt` and `silica_native` |
| system | `native/src/` | The `std` bridge: calls into the runtime inside Silica's libc (`__silica_sys_native_*`) with pointers to the caller's buffers; its own and lent memory as `Mmio`, `ReadLentMem` as a mutable slice of memory lent only read-only |
| system | `proc/src/` | Filling a child's memory through the parent's scratch mapping; the root task's view of the ramdisk |
| system | `hosted/src/` | The hosted ABI (`silica_*`): pointers and lengths a program passes, thread stacks and thread-local data laid out in its memory, the thread pointer, its image's TLS segment, futex words |
| system | `init/src/`, `systest/src/`, `stress/src/`, `devmgr/src/`, `hostedcheck/src/`, `wasicheck/src/`, `hosted/programs/hosted-std/src/arch/` | Program entry symbols; destroying objects the program made; `devmgr`: firmware tables and configuration space; `hosted-std`: raw POSIX `mmap`/`mprotect`/JIT test FFI |
| system | `storage/fs/tests/memory.rs` | A counting allocator: the engine holds no more memory than its configuration says |
| system | `drivers/framework/src/` | Device registers and DMA memory as `Mmio`; drivers go through those accessors |
| system | `rt/fuzz/fuzz_targets/`, `drivers/framework/fuzz/fuzz_targets/`, `drivers/nvme/fuzz/fuzz_targets/`, `drivers/e1000e/fuzz/fuzz_targets/`, `devmgr/fuzz/fuzz_targets/` | Host memory standing in for registers and shared memory a hostile device or peer writes |
| os | `fdpass/src/` | A host tool only, never in an image: `sendmsg` with `SCM_RIGHTS`, for which stable Rust has no function |

Programs reach their own and lent memory through `silica_rt::mem` (`Memory::shared`, `SharedMemory`, `Lent`, `peer`) without `unsafe`.
