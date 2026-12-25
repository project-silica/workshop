# Silica Runtimes: WASI 0.2 & Capability-Scoped C ABI

Silica runs sandboxed WebAssembly components and capability-scoped C/Rust `std` programs directly on kernel capabilities—no global filesystem, no `fork`/`exec`, no `uid`/`gid`, and no POSIX emulation layer.

---

## 1. WASI 0.2 Components (`silica-wasm` & `system/wasi`)

Silica includes a `#![no_std]`, `#![forbid(unsafe_code)]` WebAssembly interpreter (`silica-wasm`) and a WASI 0.2 (Preview 2) host (`system/wasi`) executing both Component Model binaries and lowered core modules under strict capability isolation:

- **Filesystem (`wasi:filesystem/*`):** Only directories explicitly preopened via `dirs=` are reachable. Paths resolve one component at a time relative to each granted `silica.fs.Directory`; absolute paths and escaping `..` fail with `not-permitted`. Live revocation immediately fails subsequent I/O with `access`.
- **Sockets (`wasi:sockets/*`):** Default-deny (`access-denied`) unless explicit `tcp=` (`silica.net.Tcp`) and/or `dns=` (`silica.net.Dns`) capabilities are granted.
- **Environment (`wasi:cli/environment`):** Host options (`module=`, `dirs=`, `tcp=`, `dns=`, `pages=`) are never exposed to guests; only explicit `env=<k>=<v>` entries appear in `get-environment`.
- **Memory bounds:** Guest linear memory is bounded by `pages=<n>` (default `256` = 16 MiB) within the host's own Untyped budget.

### Host Startup Options (`silica_proc::Program`)

| Option | Meaning |
| --- | --- |
| `module=<grant>` | Required. Grant index of the read-only `Frame` holding the `.wasm` component/module. |
| `name=<label>` | Optional `argv[0]` and log prefix (default `main`). |
| `args=<a>,<b>,...` | Optional comma-separated arguments after `name`. |
| `env=<k>=<v>` | Optional explicit guest environment variable (repeatable). |
| `dirs=<name>:<grant>[:r],...` | Optional preopened `silica.fs.Directory` capabilities (`:r` = read-only). |
| `stdin=<g>` / `stdout=<g>` / `stderr=<g>` | Optional `silica_rt::ring` frames for stdio pipes. |
| `tcp=<grant>` / `dns=<grant>` | Optional `silica.net.Tcp` / `silica.net.Dns` grants. |
| `pages=<n>` | Maximum 64 KiB Wasm memory pages (default `256`). |

Exit codes: `0` clean exit / `Ok(())`, `1` `Err(())`, `2` invalid module or missing `module=`, `3` guest trap, or explicit exit code from `wasi:cli/exit`.

### Building Components

- **Rust (`wasm32-wasip2`):** `rustup target add wasm32-wasip2 && cargo build --release --target wasm32-wasip2`. Standard `std::fs`, `std::io`, `std::env`, and `std::time` compile directly to supported WASI 0.2 imports.
- **C (`wasm32`):** Compile with `clang --target=wasm32 -O2 -fno-builtin -nostdlib -c hello.c -o hello.o` and link with `rust-lld -flavor wasm --no-entry --export-dynamic -o hello.wasm hello.o` (or WASI SDK for `wasm32-wasip2`).
- **JavaScript and Python runtimes:** Runtimes compiled to WASI 0.2 components (such as QuickJS / ComponentizeJS or RustPython / componentize-wasm) execute inside the same sandboxed `wasi` host with scripts supplied read-only via `dirs=app:<grant>:r` and increased `pages=`/`memory_bits` as needed; networking stays denied unless `tcp=`/`dns=` are granted.

---

## 2. Native Silica C/C++/Rust Toolchain & Capability-Scoped C ABI

The hosted targets are `amd64-projectsilica-silica` and `aarch64-projectsilica-silica`.
The build pairs Silica's LLVM, Clang and LLD with mlibc, `ld-silica.so`,
libunwind, libc++abi, libc++ and Rust's `std::os::silica`. It also builds
freestanding Rust core for `riscv64-projectsilica-silica`. The compiler is
the latest stable Rust release and accepts no unstable options.

On an AMD64 Linux host, `./tools/toolchain.sh --prebuilt` downloads the
toolchain `os/manifest.toml` names, checks its SHA-256 and installs it. The
`toolchain` repository's workflow built it from the pinned sources.

To build it yourself, start from a fresh workshop. Allow network access for
source acquisition and the Rust bootstrap downloads. Build and verify the
compiler on the host.

```sh
./bootstrap.sh --toolchain
./tools/pin.sh --toolchain --check
./tools/toolchain.sh --arch all
./tools/init.sh
./tools/test.sh --arch all --guest hosted --guest toolchain --fresh
```

The four source revisions come from `bootstrap.pins`. Rust's gitlinks
select Cargo and backtrace and must agree with the separate LLVM checkout.
Existing checkouts stay in place. If a revision differs or files have
changed, use a fresh workshop to reconstruct the pinned build. After
qualifying new source revisions on their main branches, maintainers run
`./tools/pin.sh --toolchain` to update only these four pins.

### Starting programs from Rust `std`

`std::process::Command` starts a program with what the command names and
nothing else: no directory, no network, and no memory but its own.

```rust
use std::os::silica::process::{CommandExt, DirAccess, Image};

let compiler = Image::open("/sdk/bin/rustc")?;
let out = Command::new("rustc")
    .image(&compiler, 31) // 2 GiB of this program's memory, back when it ends
    .grant_dir("sdk", "/sdk", DirAccess::Run)
    .grant_dir("work", "/work", DirAccess::ReadWrite)
    .current_dir("/work")
    .args(["--crate-type=lib", "lib.rs"])
    .output()?;
```

The first name is where the child finds the directory (`/sdk`), the second
where it is here. A child given a directory with `DirAccess::Run` can start the programs in it
by name, as code written for other systems does; one given none cannot.
`posix_spawn` and `waitpid` do the same for C. There is no `fork` or `exec`,
and no signal reaches a program.

`mmap` of a file maps the file service's own memory, which all who read the
file share. A write by anyone is seen by everyone who mapped it. Writable
shared mappings of files are refused.

For minimal non-POSIX C programs without `mlibc`, `system/hosted/include/silica.h` (linked via `silica.o`) provides a compact capability-scoped C ABI. A program reaches only the directories, pipes, memory budget, and options its parent explicitly granted.

```c
#include "silica.h"

int main(int argc, char **argv, char **envp) {
    (void)argc; (void)argv; (void)envp;
    const char *msg = "hello from C on Silica\n";
    silica_write(1, msg, 23);
    return 0;
}
```

- `argv[0]` is `name=` (or `"program"`), `envp` carries `key=value` options (also via `silica_option(key)`), fds `1`/`2` write to the process log, fd `0` returns EOF, and exiting lets the parent reclaim all memory in O(1).
- **Path resolution:** `"/<name>/a/b"` resolves inside directory grant `<name>`, `"a/b"` resolves relative to the first grant, `"/"` lists granted directory names with `SILICA_O_DIRECTORY`, `".."` never escapes a grant root, and live revocation fails immediately with `-SILICA_EACCES`.
- **Error convention:** All fallible calls return negated `SILICA_E*` codes: `EPERM` (1), `ENOENT` (2), `EIO` (5), `EBADF` (9), `EAGAIN` (11), `ENOMEM` (12), `EACCES` (13), `EEXIST` (17), `EXDEV` (18), `ENOTDIR` (20), `EISDIR` (21), `EINVAL` (22), `EMFILE` (24), `ENOSPC` (28), `EROFS` (30), `EPIPE` (32), `ENOSYS` (38), `ENOTEMPTY` (39), `ETIMEDOUT` (110).

### API Summary (`silica.h`)

```c
/* Files, directories, and in-process pipes */
int silica_open(const char *path, int flags);
intptr_t silica_read(int fd, void *buf, size_t len);
intptr_t silica_write(int fd, const void *buf, size_t len);
int64_t silica_seek(int fd, int64_t offset, int whence);
int silica_sync(int fd);
int silica_truncate(int fd, uint64_t size);
int silica_close(int fd);
int silica_mkdir(const char *path);
int silica_remove(const char *path);
int silica_rename(const char *old_path, const char *new_path);
int silica_stat(const char *path, struct silica_stat *out);
int silica_next_entry(int fd, struct silica_entry *out);
int silica_pipe(int fds[2]);

/* Threads & synchronization (shared single SchedContext — no CPU amplification) */
uint32_t silica_thread_start(void (*f)(uintptr_t), uintptr_t arg, size_t stack);
int silica_thread_join(uint32_t tid);
int silica_futex_wait(uint32_t *word, uint32_t expected, int64_t timeout_ns);
int silica_futex_wake(uint32_t *word, int count);

/* Time, bounded Untyped memory, seeded CSPRNG, options, exit */
uint64_t silica_clock_ns(void);
void silica_sleep_ns(uint64_t ns);
void *silica_alloc(size_t size, size_t align);
void silica_free(void *ptr, size_t size, size_t align);
void silica_random(void *buf, size_t len);
const char *silica_option(const char *key);
_Noreturn void silica_exit(int status);
```

Open flags: `SILICA_O_READ`, `SILICA_O_WRITE`, `SILICA_O_READ_WRITE`, `SILICA_O_CREATE`, `SILICA_O_EXCLUSIVE`, `SILICA_O_TRUNCATE`, `SILICA_O_APPEND`, `SILICA_O_DIRECTORY`. Seek modes: `SILICA_SEEK_SET`, `SILICA_SEEK_CUR`, `SILICA_SEEK_END`. Call `silica_sync(fd)` on modified files and their parent directory for crash durability.
