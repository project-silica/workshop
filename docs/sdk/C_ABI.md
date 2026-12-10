# Capability-Scoped C ABI (`silica.h`)

Silica provides a minimal, non-POSIX hosted C ABI (`system/hosted/include/silica.h`, linked via `libsilica.a`) for C programs and Rust `std` (`x86_64-silica-hosted.json`) workloads.

Unlike POSIX, **there is no global filesystem root, no `fork`/`exec`, no `uid`/`gid`, and no ambient environment**. A C program reaches only the directories, pipes, memory budget, and options its parent explicitly granted.

## Entry Point & Environment

Link `libsilica.a` and define standard C `main`:

```c
#include "silica.h"

int main(int argc, char **argv, char **envp) {
    (void)argc;
    (void)argv;
    (void)envp;
    const char *msg = "hello from C on Silica\n";
    silica_write(1, msg, 23);
    return 0;
}
```

- `argv[0]` is the program's name (`name=` option, or `"program"`).
- `envp` carries the parent's `key=value` options (also queryable via `silica_option(key)`).
- File descriptors `1` (stdout) and `2` (stderr) write to the program's log; descriptor `0` (stdin) returns EOF (`0`).
- Returning from `main` or calling `silica_exit(status)` reports the exit status to the parent, which reclaims all process memory in O(1).

## Capability-Scoped Path Resolution

Paths never escape granted `silica.fs.Directory` capabilities:

- `"/<name>/a/b"` resolves `"a/b"` inside the directory granted under `<name>`.
- `"a/b"` resolves relative to the first granted directory.
- `"/"` lists the names of all granted directories when opened with `SILICA_O_DIRECTORY`.
- `".."` never traverses above a granted directory root.
- If the parent revokes a directory capability while the program is running, subsequent operations on that directory or any file opened through it fail immediately with **`-SILICA_EACCES`** (never a crash).

## Error Convention

All functions that can fail return a negated `SILICA_E*` code (`< 0`):

| Constant | Value | Meaning |
| --- | --- | --- |
| `SILICA_EPERM` | `1` | Operation not permitted |
| `SILICA_ENOENT` | `2` | Entry not found |
| `SILICA_EIO` | `5` | Storage or transport I/O error |
| `SILICA_EBADF` | `9` | Invalid descriptor |
| `SILICA_EAGAIN` | `11` | Try again / futex value mismatch |
| `SILICA_ENOMEM` | `12` | Out of Untyped memory budget |
| `SILICA_EACCES` | `13` | Permission denied or capability revoked |
| `SILICA_EEXIST` | `17` | Entry already exists |
| `SILICA_EXDEV` | `18` | Cross-directory rename not supported |
| `SILICA_ENOTDIR` / `SILICA_EISDIR` | `20` / `21` | Entry kind mismatch |
| `SILICA_EINVAL` | `22` | Invalid argument or filename |
| `SILICA_EMFILE` | `24` | Descriptor table full |
| `SILICA_ENOSPC` | `28` | Volume full |
| `SILICA_EROFS` | `30` | Read-only capability or volume |
| `SILICA_EPIPE` | `32` | Closed pipe peer |
| `SILICA_ENOSYS` | `38` | Unsupported operation |
| `SILICA_ENOTEMPTY` | `39` | Directory not empty |
| `SILICA_ETIMEDOUT` | `110` | Timed wait expired |

## API Reference (`silica.h`)

### Files, Directories, and In-Process Pipes

```c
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
```

Open flags: `SILICA_O_READ`, `SILICA_O_WRITE`, `SILICA_O_READ_WRITE`, `SILICA_O_CREATE`, `SILICA_O_EXCLUSIVE`, `SILICA_O_TRUNCATE`, `SILICA_O_APPEND`, `SILICA_O_DIRECTORY`.
Seek modes: `SILICA_SEEK_SET`, `SILICA_SEEK_CUR`, `SILICA_SEEK_END`.

Call `silica_sync(fd)` on both modified files and their parent directory to guarantee crash durability.

### Threads & Synchronization

```c
uint32_t silica_thread_start(void (*f)(uintptr_t), uintptr_t arg, size_t stack);
int silica_thread_join(uint32_t tid);
int silica_futex_wait(uint32_t *word, uint32_t expected, int64_t timeout_ns);
int silica_futex_wake(uint32_t *word, int count);
```

Threads share the process's single kernel scheduling context (`slots::SCHED`), so spawning additional threads cannot amplify CPU share beyond the parent's allocation.

### Time, Memory, Randomness, and Options

```c
uint64_t silica_clock_ns(void);
void silica_sleep_ns(uint64_t ns);
void *silica_alloc(size_t size, size_t align);
void silica_free(void *ptr, size_t size, size_t align);
void silica_random(void *buf, size_t len);
const char *silica_option(const char *key);
_Noreturn void silica_exit(int status);
```

- `silica_clock_ns()` returns monotonic nanoseconds since boot.
- `silica_random()` fills `buf` from the process's seeded cryptographic PRNG (never blocks, no ambient `/dev/urandom`).
- `silica_alloc()` / `silica_free()` allocate directly from the process's bounded Untyped memory budget.
