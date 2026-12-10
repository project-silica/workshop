# Silica Application SDK

Welcome to the Silica OS developer documentation. Silica is a capability microkernel operating system with isolated userspace services, typed IDL protocols, and **zero ambient authority**.

Every application—whether a native Rust GUI app, a WASI 0.2 component, or a capability-scoped C program—receives only the exact kernel capabilities explicitly granted by its parent (`sessiond` for desktop applications). There is no global root filesystem, no ambient network access, and no privileged escalation path.

## Documentation Map

| Guide | What it covers |
| --- | --- |
| [GETTING_STARTED.md](./GETTING_STARTED.md) | Scaffold, cross-compile, sign, and verify your first native GUI app with `./tools/sdk.sh`. |
| [GUI_APPS.md](./GUI_APPS.md) | `silica-sdk` API: `App`, `AppWindow`, `RenderCtx`, `EventCtx`, `Grants`, 12 px rounded chrome, `A11yTree`, and zero-idle-wakeup event loops. |
| [CAPABILITIES.md](./CAPABILITIES.md) | `silica-app.toml` manifest schema, allowlisted scopes, O(1) live revocation handling, and Capability Shield. |
| [PACKAGING.md](./PACKAGING.md) | Content-addressed BLAKE2s-256 `pkgstore` bundles, dual Ed25519 + ML-DSA-87 signing, and `sessiond` dynamic launch. |
| [WASI_COMPONENTS.md](./WASI_COMPONENTS.md) | Running capability-sandboxed WASI 0.2 components (Rust, C, JavaScript, Python) on Silica's `wasi` host. |
| [C_ABI.md](./C_ABI.md) | Pure capability-scoped C programming against `silica.h` and `libsilica.a` (non-POSIX boundary). |

## Architecture Overview

1. **Zero Ambient Authority**: At launch, `sessiond` validates your bundle's `silica-app.toml`, enforces a strict Untyped memory ceiling (`memory_bits` in `20..=25`, i.e., 1 MiB to 32 MiB), and mints dedicated **intermediate revocable CSpace handles** for every declared capability.
2. **O(1) Live Revocation**: Users can revoke any individual capability from an active application at any time through the desktop **Capability Shield**. Revoked handles fail immediately with `TransportError::Revoked` (native IPC) or `-SILICA_EACCES` (C ABI) without crashing your process.
3. **Zero Idle Wakeups**: Native GUI apps block inside a single-threaded `Listener::recv_listening(slots::EVENTS, Wait::Forever)` loop that handles both shared-memory `UiEvent` rings and incoming `silica.ui.A11y` requests with strictly `0` idle timer wakeups.
4. **Protocol Reference from Source**: Generate up-to-date Markdown documentation for every published `.idl` protocol in `idl/protocols/silica/` at any time:

```bash
./tools/sdk.sh docs target/idl-docs
```

## Native SDK Crate Surface (`silica-sdk`)

`silica-sdk` (`system/sdk`) is `#![no_std]` and `#![forbid(unsafe_code)]`. It re-exports the underlying Silica crates so applications need only one dependency in `Cargo.toml`:

- `silica_sdk::entry!` — declares the process entry point (`fn(&'static ProcessInfo) -> i64`).
- `silica_sdk::Grants` — typed accessors over `slots::FIRST_GRANT + n` matching `sessiond`'s canonical slot layout.
- `silica_sdk::App`, `AppWindow`, `WindowConfig`, `RenderCtx`, `EventCtx`, `run_app`, `run_app_with_config` — managed window lifecycle, 12 px translucent rounded chrome, release-before-grow resizing, theme sync, and `A11y` serving.
- `silica_sdk::ui` (`silica_ui`) — software `Canvas`, SDF rounded primitives, vector icons, TrueType font rendering, `A11yTree`, and `DaylightQuartz` / `DarkPrism` theme tokens.
- `silica_sdk::protocols` (`silica_protocols`) — generated Rust clients/servers for all published Silica IDL protocols.
- `silica_sdk::rt` (`silica_rt`) — runtime startup record (`ProcessInfo`), IPC channels, shared memory, rings, clock, and logging (`println!`).
- `silica_sdk::pkg` (`silica_pkg`) — `pkgstore` bundle manifest and `silica-app.toml` (`AppManifest`) parser/serializer.
- `silica_sdk::idl` (`silica_idl_rt`) — wire framing, `Array`, `CallError`, and `TransportError`.
