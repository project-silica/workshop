# Capabilities, Manifests, and Live Revocation

Silica enforces least privilege at both **install/launch time** (declarative allowlist validation) and **runtime** (O(1) kernel capability revocation via the Capability Shield).

## `silica-app.toml` Schema

Every third-party application bundle must include a UTF-8 `silica-app.toml` file at the bundle root (maximum `4096` bytes):

```toml
[app]
id = "notepad"
name = "Silica Notepad"
version = "0.1.0"
bin = "bin/notepad"
memory_bits = 24
caps = ["ui", "session:observe", "dir:notes:rw"]
```

### Field Validation Rules

| Field | Required | Rules |
| --- | --- | --- |
| `id` | Yes | 1..=32 ASCII characters from `[a-z0-9-]`, cannot start or end with `-`, cannot collide with built-in IDs (`terminal`, `files`, `settings`). |
| `name` | Yes | 1..=48 printable ASCII characters (`0x20..=0x7E`), non-blank. |
| `version` | Yes | 1..=16 ASCII graphic characters (`0x21..=0x7E`, no whitespace). |
| `bin` | Yes | 1..=256 bytes, relative `/`-separated path inside the bundle. Every component must pass `silica_fs::valid_name` (no leading/trailing `/`, no `.` or `..`, no control chars or spaces). |
| `memory_bits` | No | Integer in `20..=30` (1 MiB to 1 GiB; default `24` = 16 MiB). Bounds the process's entire Untyped RAM budget (including any child processes it spawns). Requests outside `20..=30` are rejected (`MemoryOutOfRange`). |
| `caps` | No | String array of at most `16` unique capabilities drawn exclusively from the safe allowlist below (default `[]`). |

## Allowed Capability Scopes

Only the following capability strings are accepted by `silica_pkg::app::AppManifest::parse`:

| Manifest Cap | Protocol & Scope | Notes |
| --- | --- | --- |
| `ui` | `silica.ui.Compositor:surface` | Create normal application surfaces, receive events, and register `A11y`. Never grants `shell` or desktop-wide `a11y`. |
| `session:observe` | `silica.session.Manager:observe` | Read-only access to session status and active grants. Never grants `control`. |
| `audio:play` | `silica.audio.Mixer:play` | Create audio playback streams. |
| `dir:<name>:r` | `silica.fs.Directory` (read-only) | Scoped exclusively to `/apps/<id>/<name>` on the user data volume. `<name>` must be 1..=32 chars of `[a-z0-9_-]`. |
| `dir:<name>:rw` | `silica.fs.Directory` (read/write/create/delete) | Same per-app sandboxed directory `/apps/<id>/<name>` with write rights. Never grants ambient volume root. When calling `Directory::open_file(name, rights)`, pass scope bits `1 << 0` (`read`) and `1 << 1` (`write`). |
| `net:dns` | `silica.net.Dns:lookup` | Hostname lookup capability (granted when `sessiond` holds DNS authority). |
| `net:tcp` | `silica.net.Tcp:connect` | Outbound TCP client connections only. Never grants `listen` or `observe`. |
| `bundle:ro` | `silica.fs.Directory` (read-only) | Read-only root of the application's own immutable `pkgstore` bundle (for reading bundled assets or spawning helper binaries from its own Untyped budget). Never writable (`bundle:rw` is forbidden). |

### Refused Privileged Capabilities

Any unknown or privileged capability—such as `machine`, `root`, `system:power`, `system:control`, `device:block`, `device:network`, `ui:shell`, `session:control`, `volumes`, `pkg:import`, `net:listen`, `net:tcp:listen`, `bundle:rw`, or path-escaping `dir:../etc:rw`—is **refused by name** with `AppManifestError::ForbiddenCap`. `sessiond` skips invalid bundles cleanly (fail closed).

## Handling O(1) Live Revocation

When `sessiond` spawns your application, every declared capability is derived through a dedicated **intermediate revocable CSpace handle** registered in the session grant ledger.

At any moment, the user can open the desktop **Capability Shield** (in the bottom Telemetry Rail) and click **Revoke** on any grant held by your app. `sessiond` invokes `sys::cap_revoke` on that intermediate gate in O(1) time.

### What Your App Sees

- **Native Rust (`silica-sdk` / IDL)**: Any subsequent IPC call on the revoked client returns `Err(CallError::Transport(TransportError::Revoked))` (or `TransportError::PermissionDenied`).
- **Pre-flight check**: Call `Grants::is_alive(cap)` to check whether a capability slot still holds a valid endpoint, or `Grants::is_revoked(&err)` to classify IPC errors.
- **Hosted C ABI (`silica.h`)**: Calls through a revoked directory or file descriptor return `-SILICA_EACCES`.
- **WASI 0.2**: Filesystem calls through a revoked preopened directory return WASI `access` (`error-code::access`).

### Best Practices

1. **Never unwrap or panic on IPC errors**: Treat `Grants::is_revoked(&err)` as a normal state transition (e.g., show an `"Access Revoked"` banner or disable the affected feature while keeping the window responsive).
2. **Release derived state on revocation**: Clear cached directory/file handles when a directory grant is revoked so the UI truthfully reflects the current authority.
3. **Request minimal capabilities**: Users inspect every declared capability in the Capability Shield by name (`Surface`, `Session Observe`, `Audio Play`, `Dir <name> (RO/RW)`, `DNS Lookup`, `TCP Connect`, `Bundle (RO)`).
