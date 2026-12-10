# Packaging, Signing, and Dynamic Launch (`pkgstore`)

Silica does not install applications by mutating a global `/usr/bin` tree. Instead, every application is an **immutable, content-addressed bundle** stored in `silica.pkg.Store` (`pkgstore`).

## Bundle Structure

A bundle directory produced by `./tools/sdk.sh pack` contains:

```text
<out-dir>/
├── manifest          # Binary silica-pkg manifest ("SILICA PKG\0\0" v1)
├── sig               # 4691-byte dual signature (64 B Ed25519 + 4627 B ML-DSA-87)
├── dev.keys          # Written only when --seed is omitted (development verification)
└── files/
    ├── silica-app.toml
    ├── bin/<app-id>
    └── assets/...    # Optional static assets copied from <app-dir>/assets/
```

### Cryptographic Integrity

- Every file in `files/` is recorded in `manifest` with its exact byte length and **BLAKE2s-256** digest.
- The bundle's **identity** is the 32-byte BLAKE2s-256 digest of `manifest` itself.
- `sig` carries **both** an Ed25519 signature (64 bytes) and an ML-DSA-87 post-quantum signature (4627 bytes) bound to the domain context `"silica package v1"` over the 32-byte bundle identity (`silica_formats::pkgsig`). Both signatures must verify under the same trusted signer record in `pkg.keys`.
- Two bundles sharing identical files deduplicate their bytes automatically in `pkgstore`.

## Packing & Verification Commands

### Generate Signing Keys (Production)

```bash
# 1. Create a 32-byte secret seed offline (never store on target machines):
head -c 32 /dev/urandom > target/release.seed

# 2. Export the corresponding public key record (Ed25519 + ML-DSA-87) for boot `pkg.keys`:
CARGO_TARGET_DIR=target/host-tools cargo run --manifest-path os/host-tools/Cargo.toml \
  --bin pkgmake --offline -- keys target/release.seed target/pkg.keys
```

Multiple trusted signers are supported by concatenating their public key records into `pkg.keys`.

### Pack & Sign an Application

```bash
./tools/sdk.sh build target/my-app
./tools/sdk.sh pack target/my-app target/my-app-bundle --seed target/release.seed
```

### Verify Before Distribution or Import

```bash
./tools/sdk.sh verify target/my-app-bundle target/pkg.keys
```

Verification fails closed on any signature mismatch, missing file, length mismatch, BLAKE2s-256 mismatch, invalid `silica-app.toml`, or missing `bin` entry.

## Importing into `silica.pkg.Store`

A client holding `silica.pkg.Store:import` installs a verified bundle in three atomic steps (see generated `silica_pkg_store.md` from `./tools/sdk.sh docs`):

1. **`begin(frame, manifest_len)`**: Place `manifest` followed immediately by `sig` in a read-only `Frame` and call `begin`. `pkgstore` validates the binary manifest and checks the dual signature against the machine's provisioned `pkg.keys`. Unsigned bundles are refused with `Error::Unsigned`.
2. **`need(from)` + `put(index, frame, len, last)`**: Query which file indices are not already present in the content-addressed store and stream each missing file's bytes in `Frame` chunks. `pkgstore` hashes every uploaded file and refuses mismatched bytes with `Error::WrongFile`.
3. **`commit()`**: Atomically publishes the bundle under its 32-byte identity. Power loss prior to `commit` leaves no partial bundle visible.

## Dynamic Discovery & Sandboxed Launch (`sessiond`)

`sessiond` holds `silica.pkg.Store:read` and automatically discovers installed GUI applications:

1. On startup, on `pkgstore` restart, and whenever an uncached `app_id` is requested in `launch`, `sessiond` enumerates `pkgstore::list`, opens each bundle's read-only root `Directory`, and checks for `silica-app.toml`.
2. Each `silica-app.toml` is parsed with `AppManifest::parse_bytes` (max 4 KiB). Bundles with malformed manifests, reserved IDs, out-of-range `memory_bits`, or forbidden capabilities are logged and skipped cleanly.
3. Valid discovered applications appear in `silica.session.Manager::status().apps` alongside the built-in `terminal`, `files`, and `settings` apps.
4. Calling `silica.session.Manager::launch("<app-id>")` while the session is `Active`:
   - Reads `<manifest.bin>` read-only from the immutable `pkgstore` bundle directory (bounded by `manifest.memory_bits`).
   - Mints dedicated intermediate revocable CSpace handles for every capability declared in `manifest.caps` at the exact canonical SDK slot offsets (`0..4+i`).
   - Passes `app_id=<id>` (and `dirs=<name0>,<name1>` when directory grants exist) in startup options, and the active dark-theme flag in `ProcessInfo::args[0]`.
   - Spawns the isolated child process via `silica_proc::spawn` and registers every grant in `SessionCore` so `list_grants` and `revoke_grant` work identically to built-in apps.
