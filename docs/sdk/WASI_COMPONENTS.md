# Running WASI 0.2 Components on Silica

Silica includes a zero-`unsafe`, `#![no_std]` WebAssembly runtime (`silica-wasm`) and a WASI 0.2 (Preview 2) host (`system/wasi`) that executes both **WASI 0.2 Component Model** binaries and lowered core WebAssembly modules under strict capability isolation.

## Capability Security Model

Every WASI resource maps directly to a Silica capability granted to the `wasi` host process:

- **Filesystem (`wasi:filesystem/*`)**: Only directories explicitly preopened via `dirs=` are reachable. Paths are resolved one component at a time relative to the preopened `silica.fs.Directory`; absolute paths and `..` escaping the preopen fail with `not-permitted`. Live revocation of the underlying Silica directory capability immediately fails subsequent WASI I/O with `access`.
- **Sockets & Networking (`wasi:sockets/*`)**: **Default-deny** (`access-denied`) unless explicit `tcp=` (`silica.net.Tcp`) and/or `dns=` (`silica.net.Dns`) capabilities are granted to the host process.
- **Environment (`wasi:cli/environment`)**: Internal host options (`module=`, `dirs=`, `tcp=`, `dns=`, `pages=`) are **never** exposed to guest code. Only explicit `env=<key>=<value>` entries are returned by `get-environment`.
- **Memory & Fuel Bounds**: Guest linear memory is bounded by `pages=<n>` (default `256` pages = 16 MiB) and enforced within the host's own Untyped memory budget.

## `wasi` Host Startup Options

Parents spawning `wasi` configure it via `silica_proc::Program::options` (space-separated `key=value` words) and `Program::grants` (indexed from `0` at `slots::FIRST_GRANT`):

| Option | Meaning |
| --- | --- |
| `module=<grant>` | Required. Grant index of the read-only `Frame` holding the `.wasm` component or module. |
| `name=<label>` | Optional program name (`argv[0]` and log prefix; defaults to `main`). |
| `args=<a>,<b>,...` | Optional comma-separated command-line arguments passed after `name`. |
| `env=<k>=<v>` | Optional explicit environment variable exposed via `wasi:cli/environment` (repeatable). |
| `dirs=<name>:<grant>[:r],...` | Optional preopened `silica.fs.Directory` capabilities (`:r` enforces read-only). |
| `stdin=<grant>` / `stdout=<grant>` / `stderr=<grant>` | Optional shared-memory `silica_rt::ring` frames for stdio pipes (defaults: empty stdin, process log for stdout/stderr). |
| `tcp=<grant>` | Optional `silica.net.Tcp` grant enabling `wasi:sockets/tcp`. |
| `dns=<grant>` | Optional `silica.net.Dns` grant enabling `wasi:sockets/ip-name-lookup`. |
| `pages=<n>` | Maximum 64 KiB Wasm linear memory pages (default `256` = 16 MiB). |

### Exit Codes

- `0`: Component `wasi:cli/run` returned `Ok(())` or exited cleanly with status `0`.
- `1`: `wasi:cli/run` returned `Err(())`.
- `2`: Invalid module/component or missing `module=` grant.
- `3`: Guest trapped (trap details are written to the host log).
- Other: Explicit exit code passed to `wasi:cli/exit`.

## Building WASI 0.2 Components Across Languages

### Rust (`wasm32-wasip2`)

```bash
rustup target add wasm32-wasip2
cargo build --release --target wasm32-wasip2
```

Standard Rust `std::fs`, `std::io`, `std::env::args`, `std::env::vars`, and `std::time` compile directly to WASI 0.2 component imports supported by Silica's `wasi` host.

### C (`wasm32`)

Minimal freestanding C modules (see `system/wasi/programs/` for examples) compile with `clang --target=wasm32` and `rust-lld -flavor wasm`, or with WASI SDK targeting `wasm32-wasip2`:

```bash
clang --target=wasm32 -O2 -fno-builtin -nostdlib -c hello.c -o hello.o
rust-lld -flavor wasm --no-entry --export-dynamic -o hello.wasm hello.o
```

### JavaScript and Python Components

Language runtimes compiled to WASI 0.2 components—such as **QuickJS / ComponentizeJS** for JavaScript and **RustPython / componentize-wasm** for Python—execute inside the same capability-sandboxed `wasi` host:

- Source files and standard library bundles are supplied read-only through a preopened directory grant (`dirs=app:<grant>:r`) or embedded directly in the component binary.
- Script I/O is strictly confined to explicitly granted `dirs=` capabilities and optional `stdin=`/`stdout=`/`stderr=` rings.
- Increase `pages=<n>` (and the host process's `memory_bits`) when running full scripting interpreters that require more than 16 MiB of linear memory.
- Outbound HTTP/TLS and raw TCP remain denied by default unless the parent explicitly grants `tcp=` and `dns=` capabilities.
