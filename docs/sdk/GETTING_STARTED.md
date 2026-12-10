# Getting Started with the Silica SDK

This guide walks through creating, cross-compiling, signing, and verifying a native `#![no_std]`, `#![forbid(unsafe_code)]` Silica desktop GUI application using `./tools/sdk.sh`.

## 1. Scaffold a New Application

```bash
./tools/sdk.sh new notepad target/notepad
```

This creates three files in `target/notepad`:

- `Cargo.toml` — configures a `no_std`, `no_main` binary crate depending on `silica-sdk`.
- `silica-app.toml` — declarative capability manifest read by `sessiond` and `sdk.sh pack`.
- `src/main.rs` — minimal interactive GUI app implementing `silica_sdk::App` with A11y support.

### Generated `Cargo.toml`

```toml
[package]
name = "notepad"
version = "0.1.0"
edition = "2024"
publish = false

[[bin]]
name = "notepad"
path = "src/main.rs"
test = false
bench = false

[dependencies]
silica-sdk = { path = "/path/to/silica/system/sdk" }

[profile.release]
panic = "abort"
lto = "thin"
opt-level = "z"
```

### Generated `silica-app.toml`

```toml
[app]
id = "notepad"
name = "Notepad"
version = "0.1.0"
bin = "bin/notepad"
memory_bits = 24
caps = ["ui"]
```

## 2. Cross-Compile for Silica (`x86_64-silica-user`)

```bash
./tools/sdk.sh build target/notepad
```

`sdk.sh build` builds a release ELF binary offline against `kernel/targets/x86_64-silica-user.json` using `-Zbuild-std=core,alloc,compiler_builtins` and the workshop's vendored sources. The compiled ELF is placed at:

```text
target/notepad/target/x86_64-silica-user/release/notepad
```

*(If `CARGO_TARGET_DIR` is set in your environment, Cargo places the ELF under `$CARGO_TARGET_DIR/x86_64-silica-user/release/notepad`; `sdk.sh pack` resolves `CARGO_TARGET_DIR` automatically.)*

To build with debug symbols instead of `--release`, pass `--debug`:

```bash
./tools/sdk.sh build target/notepad --debug
```

## 3. Pack and Sign a `pkgstore` Bundle

Create a 32-byte signing seed (keep seeds off target machines in production) and its matching Ed25519 + ML-DSA-87 public key bundle (`pkg.keys`), or omit `--seed` during local development to emit a `dev.keys` file automatically:

```bash
# Development pack (writes bundle + dev.keys):
./tools/sdk.sh pack target/notepad target/notepad-bundle

# Production pack with an explicit 32-byte seed file:
./tools/sdk.sh pack target/notepad target/notepad-bundle \
  --seed target/signer.seed \
  --bin target/notepad/target/x86_64-silica-user/release/notepad
```

`pack` performs the following checks before writing any output:
1. Parses and strictly validates `silica-app.toml` via `silica_pkg::app::AppManifest::parse_bytes` (refusing unknown/privileged capabilities, path traversals, reserved built-in IDs, or out-of-range `memory_bits`).
2. Stages `silica-app.toml`, the ELF at `<manifest.bin>`, and any optional static files under `assets/` into `<out-dir>/files/`.
3. Builds the canonical `silica-pkg` binary manifest (`<out-dir>/manifest`) containing every file's size and BLAKE2s-256 digest.
4. Signs the manifest's BLAKE2s-256 identity with dual Ed25519 + ML-DSA-87 signatures (`<out-dir>/sig`).
5. Prints the 64-character hex bundle identity to stdout.

## 4. Verify the Signed Bundle

```bash
./tools/sdk.sh verify target/notepad-bundle target/notepad-bundle/dev.keys
```

`verify` checks:
- Dual Ed25519 + ML-DSA-87 signatures against `<keys-file>`.
- Exact byte size and BLAKE2s-256 digest of every file under `files/`.
- Presence and full validation of `files/silica-app.toml` and its referenced `bin` file.

On success it prints:

```text
OK <64-hex-bundle-id> notepad 0.1.0
```

## 5. Generate Published Protocol Docs

Generate complete Markdown reference pages for every published Silica IDL protocol (`silica.ui.Compositor`, `silica.ui.Surface`, `silica.ui.A11y`, `silica.session.Manager`, `silica.fs.Directory`, `silica.fs.File`, `silica.audio.Mixer`, `silica.pkg.Store`, and more):

```bash
./tools/sdk.sh docs target/idl-docs
```

Open `target/idl-docs/INDEX.md` to browse every protocol method, scope, struct, enum, and error code.
