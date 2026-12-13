# Silica Application SDK Guide

Every Silica application—native Rust GUI, WASI 0.2 component, or capability-scoped C program—receives only the exact kernel capabilities explicitly granted by its parent (`sessiond` for desktop apps). There is no global filesystem root, no ambient network access, and no privilege escalation path.

For WASI 0.2 components and the non-POSIX C ABI (`silica.h`), see [RUNTIMES.md](./RUNTIMES.md).

---

## 1. Quick Start (`./tools/sdk.sh`)

```bash
# 1. Scaffold a new #![no_std], #![forbid(unsafe_code)] GUI app
./tools/sdk.sh new notepad target/notepad

# 2. Cross-compile offline for x86_64-silica-user
./tools/sdk.sh build target/notepad        # pass --debug for debug symbols

# 3. Pack and sign as a pkgstore bundle (emits dev.keys when --seed is omitted)
./tools/sdk.sh pack target/notepad target/notepad-bundle

# 4. Verify dual Ed25519 + ML-DSA-87 signatures, manifest, and file digests
./tools/sdk.sh verify target/notepad-bundle target/notepad-bundle/dev.keys

# 5. Generate Markdown reference docs for every published .idl protocol
./tools/sdk.sh docs target/idl-docs
```

`sdk.sh new` creates:
- `Cargo.toml` — `no_std`, `no_main` binary crate depending on `silica-sdk` (`system/sdk`), built with `panic = "abort"`, `lto = "thin"`, `opt-level = "z"`.
- `silica-app.toml` — declarative capability manifest validated by `sessiond` and `sdk.sh pack`.
- `src/main.rs` — interactive GUI app implementing `silica_sdk::App` with accessibility support.

`sdk.sh build` cross-compiles offline against `kernel/targets/x86_64-silica-user.json` using `-Zbuild-std=core,alloc,compiler_builtins` and the workshop's vendored sources (respecting `CARGO_TARGET_DIR`).

---

## 2. Building Native GUI Applications (`silica-sdk`)

`silica-sdk` (`system/sdk`) is `#![no_std]` and `#![forbid(unsafe_code)]`. It re-exports `silica_ui` (`ui`), `silica_protocols` (`protocols`), `silica_rt` (`rt`), `silica_pkg` (`pkg`), and `silica_idl_rt` (`idl`), and handles compositor setup, framebuffer management, event rings, resizing, theme sync, and accessibility automatically.

### Minimal Complete Application

```rust file=system/sdk/examples/src/counter.rs
#![no_std]
#![no_main]
#![forbid(unsafe_code)]

extern crate alloc;

use alloc::format;
use silica_sdk::ui::a11y::{A11yNode, ACTION_ACTIVATE, ACTION_FOCUS, Role};
use silica_sdk::ui::draw::{fill_rounded_rect, stroke_rounded_rect};
use silica_sdk::ui::font::{FontFamily, Weight, draw_text};
use silica_sdk::{A11yAction, A11yTree, App, EventCtx, Rect, RenderCtx, UiEvent, run_app};

silica_sdk::entry!(main);

struct CounterApp {
    count: u32,
    btn: Rect,
    btn_id: u32,
}

impl App for CounterApp {
    fn render(&mut self, ctx: &mut RenderCtx<'_>) {
        let body = ctx.content_rect();
        let th = ctx.theme;

        let msg = format!("Count: {}", self.count);
        draw_text(&mut ctx.canvas, ctx.atlas, body.x + 20, body.y + 20, FontFamily::Sans, 16, Weight::SemiBold, th.text_primary, &msg);

        self.btn = Rect::new(body.x + 20, body.y + 56, 120, 32);
        fill_rounded_rect(&mut ctx.canvas, self.btn, 8.0, th.accent_tint);
        stroke_rounded_rect(&mut ctx.canvas, self.btn, 8.0, 1.0, th.accent_primary);
        draw_text(
            &mut ctx.canvas,
            ctx.atlas,
            self.btn.x + 16,
            self.btn.y + 9,
            FontFamily::Sans,
            13,
            Weight::Medium,
            th.accent_primary,
            "Increment",
        );
    }

    fn on_event(&mut self, ev: UiEvent, _ctx: &mut EventCtx<'_>) -> bool {
        match ev {
            UiEvent::PointerButton { button: 1, pressed: true, x, y, .. } if self.btn.contains(x, y) => {
                self.count = self.count.saturating_add(1);
                true
            }
            _ => false,
        }
    }

    fn build_a11y(&mut self, tree: &mut A11yTree, window_id: u32) {
        if !self.btn.is_empty() {
            self.btn_id = tree.push(
                A11yNode::new(window_id, Role::Button, "Increment", format!("{}", self.count), self.btn)
                    .with_actions(ACTION_ACTIVATE | ACTION_FOCUS),
            );
        }
    }

    fn on_a11y_action(&mut self, node: u32, action: A11yAction, _ctx: &mut EventCtx<'_>) -> bool {
        if action == A11yAction::Activate && node == self.btn_id {
            self.count = self.count.saturating_add(1);
            return true;
        }
        false
    }
}

fn main(_info: &'static silica_sdk::rt::ProcessInfo) -> i64 {
    run_app("Counter", 480, 320, CounterApp { count: 0, btn: Rect::EMPTY, btn_id: 0 })
}
```

### The `App` Trait

```rust fragment
pub trait App {
    /// Render the current frame into `ctx.canvas`.
    fn render(&mut self, ctx: &mut RenderCtx<'_>);

    /// Handle one input or window lifecycle `UiEvent`.
    /// Return `true` to trigger an immediate repaint and damage commit.
    fn on_event(&mut self, ev: UiEvent, ctx: &mut EventCtx<'_>) -> bool { false }

    /// Handle an accessibility action (`silica.ui.A11y::perform`) for `node`.
    /// Return `true` if handled (triggering a repaint).
    fn on_a11y_action(&mut self, node: u32, action: A11yAction, ctx: &mut EventCtx<'_>) -> bool { false }

    /// Append semantic nodes to `tree`, attaching top-level controls to `window_id`.
    /// Called immediately after `render`.
    fn build_a11y(&mut self, tree: &mut A11yTree, window_id: u32) {}
}
```

### Window Chrome, Themes & `EventCtx`

With default `WindowConfig::auto_chrome = true`, `AppWindow` clears transparent rounded corners, fills `ctx.theme.surface_primary`, draws the translucent header strip (`set_glass_regions`) with window controls, populates root `A11y` nodes, strokes the focus/hairline border, and presents with the configure serial. Use `ctx.content_rect()` for the client area.

For custom badges or tabbed headers, configure `WindowConfig` and call `run_app_with_config`:

```rust fragment
let cfg = WindowConfig::new("Notes", 640, 480)
    .with_badge("Synced", true);
run_app_with_config(cfg, info, app)
```

For full control (such as horizontal tabs), disable `auto_chrome` and call `ctx.clear_window_surface()`, `ctx.draw_header_with_tabs(...)`, and `ctx.draw_window_border()` inside `render`. `ctx.header_hits().tabs` exposes recorded tab hit rects.

Always draw with `ctx.theme` semantic tokens (`text_primary`, `text_secondary`, `text_muted`, `surface_primary`, `surface_elevated`, `accent_primary`, `accent_tint`, `divider_hairline`, `status_ok`, `status_warn`, `status_danger`) rather than hard-coded RGB values. `AppWindow` synchronizes theme, focus, tile, size, and scale from `UiEvent::Configure`.

`UiEvent` variants delivered to `on_event`:
- `Key { usage, pressed, repeat, mods, ch }` — USB HID Page 7 usage, modifier mask (`MOD_SHIFT`, `MOD_CTRL`, `MOD_ALT`, `MOD_SUPER`), Unicode scalar `ch`.
- `PointerMove { x, y, mods }`, `PointerButton { button, pressed, x, y, mods }` (`button == 1` primary), `PointerWheel { dx, dy, dx_120, dy_120, mods }`, `PointerLeave`.
- `Text { .. }` (`ev.text_str()`).
- `Configure { width, height, flags, serial, scale_pct }` — full window state (`CONFIGURE_FOCUSED`, `CONFIGURE_DARK`). `AppWindow` applies it before `on_event`, redraws, and presents with `serial`.
- `Close`.

`EventCtx` exposes `width()`, `height()`, `theme_kind()`, `theme()`, `focused()`, `tile()`, `grants()`, `header_hits()`, `set_badge()` / `clear_badge()`, `request_redraw()`, `request_tile(Tile)`, and `request_close()`.

### Wrapping Returned Capability Handles

When an IDL call returns a capability `Handle` (e.g. `Directory::open_file`), wrap it in an owned `Channel`:

```rust fragment
use silica_sdk::protocols::fs::{directory, file};
use silica_sdk::rt::ipc::{Channel, Handle};

const FS_READ: u32 = 1 << 0;
const FS_WRITE: u32 = 1 << 1;

if let Some(mut dir) = ctx.grants().dir_client_by_name("notes") {
    if let Ok(rep) = dir.open_file("note.txt", FS_READ | FS_WRITE) {
        let mut f = file::Client::<Channel, Handle>::from(Channel::owned(rep.file));
        let _ = f.sync();
    }
}
```

### Zero Idle Wakeups & Compositor Restart Recovery

`AppWindow::run` blocks on `Listener::recv_listening(slots::EVENTS, Wait::Forever)` with zero periodic timers:
- Surface input wakes `slots::EVENTS` bit 16 when the compositor writes to the shared event ring.
- If `compositor` restarts, `sessiond` signals `slots::EVENTS` bit 0; `AppWindow` drops the stale surface, trims freed memory, recreates the surface, and repaints preserved state.
- Resizing uses release-before-grow (freeing scratch buffers and trimming the heap before allocating a larger `SharedMemory` frame) to stay within bounded `Untyped` memory budgets.

---

## 3. Capabilities, Manifests & Live Revocation

Every application bundle includes a UTF-8 `silica-app.toml` at the bundle root (max 4096 bytes):

```toml
[app]
id = "notepad"
name = "Silica Notepad"
version = "0.1.0"
bin = "bin/notepad"
memory_bits = 24
caps = ["ui", "session:observe", "dir:notes:rw"]
```

### Field Validation

| Field | Required | Rules |
| --- | --- | --- |
| `id` | Yes | 1..=32 ASCII `[a-z0-9-]`, cannot start or end with `-`. |
| `name` | Yes | 1..=48 printable ASCII (`0x20..=0x7E`), non-blank. |
| `version` | Yes | 1..=16 ASCII graphic chars (`0x21..=0x7E`, no whitespace). |
| `bin` | Yes | 1..=256 bytes, relative `/`-separated path inside the bundle passing `silica_fs::valid_name`. |
| `memory_bits` | No | Integer in `20..=30` (1 MiB–1 GiB; default `24` = 16 MiB). Bounds the process's entire Untyped budget. |
| `caps` | No | Up to `16` unique capabilities from the allowlist below (default `[]`). |

### Allowed Capabilities & Canonical Grant Slot Order (`Grants`)

Capabilities declared in `silica-app.toml` are placed at fixed offsets from `silica_rt::slots::FIRST_GRANT` (undeclared slots remain `Cap::NONE`):

| Offset | Manifest Cap | Protocol & Scope | `Grants` Accessor |
| --- | --- | --- | --- |
| `+0` | `ui` | `silica.ui.Compositor` (app-badged identity grant) | `compositor()` / `compositor_client()` |
| `+1` | `session:observe` | `silica.session.Manager:observe` | `session()` / `session_client()` |
| `+2` | `audio:play` | `silica.audio.Mixer:play` | `audio()` / `audio_client()` |
| `+3` | `net:dns` | `silica.net.Dns:lookup` | `dns()` / `dns_client()` |
| `+4` | `net:tcp` | `silica.net.Tcp:connect` (outbound only) | `tcp()` / `tcp_client()` |
| `+5` | `bundle:ro` | `silica.fs.Directory` (read-only bundle root) | `bundle()` / `bundle_client()` |
| `+6..=+10` | *(system bundles only)* | Home, volumes, devices, system, slots (signed `system.keys` bundles only) | `SLOT_HOME`..`SLOT_SLOTS` |
| `+11 + i` | `dir:<name>:r\|rw` | `silica.fs.Directory` scoped to `/apps/<id>/<name>` | `dir(i)` / `dir_by_name(name)` / `dir_client*` |

Unknown or privileged capabilities (e.g. `machine`, `root`, `system:power`, `ui:shell`, `session:control`, `net:listen`, `bundle:rw`, or path-escaping `dir:../etc:rw`) are refused by name (`AppManifestError::ForbiddenCap`).

### O(1) Live Revocation

`sessiond` derives every app capability through an intermediate revocable CSpace gate. When the user revokes a grant in Capability Shield, `sys::cap_revoke` invalidates it in O(1):
- Native IPC returns `Err(CallError::Transport(TransportError::Revoked))` (or `PermissionDenied`). Use `Grants::is_alive(cap)` and `Grants::is_revoked(&err)` and never panic on revoked handles.
- Release cached child handles when a directory grant is revoked so the UI reflects actual authority.

---

## 4. Packaging, Signing & `pkgstore`

Applications ship as immutable, content-addressed bundles in `silica.pkg.Store` (`pkgstore`):

```text
<out-dir>/
├── manifest          # Binary silica-pkg manifest ("SILICA PKG\0\0" v1)
├── sig               # 4691 B dual signature (64 B Ed25519 + 4627 B ML-DSA-87)
├── dev.keys          # Written only when --seed is omitted
└── files/
    ├── silica-app.toml
    ├── bin/<app-id>
    └── assets/...    # Optional static assets from <app-dir>/assets/
```

- Every file is recorded with exact length and **BLAKE2s-256** digest; the bundle identity is the BLAKE2s-256 digest of `manifest`; identical files deduplicate across bundles.
- `sig` binds both Ed25519 and ML-DSA-87 over domain context `"silica package v1"` and the 32-byte identity; both must verify against the same signer record in `pkg.keys`.

### Production Signing Keys

```bash
# Keep release.seed offline (never on target machines):
head -c 32 /dev/urandom > target/release.seed
CARGO_TARGET_DIR=target/host-tools cargo run --manifest-path os/host-tools/Cargo.toml \
  --bin pkgmake --offline -- keys target/release.seed target/pkg.keys

./tools/sdk.sh pack target/my-app target/my-app-bundle --seed target/release.seed
./tools/sdk.sh verify target/my-app-bundle target/pkg.keys
```

### Importing & Dynamic Discovery

Clients holding `silica.pkg.Store:import` install bundles atomically in three steps:
1. `begin(frame, manifest_len)` — validates binary manifest + dual signature against `pkg.keys` (refuses unsigned with `Error::Unsigned`).
2. `need(from)` + `put(index, frame, len, last)` — uploads missing files; digest mismatches fail with `Error::WrongFile`.
3. `commit()` — atomically publishes the bundle; power loss before `commit` leaves nothing visible.

`sessiond` holds `silica.pkg.Store:read`, enumerates bundles, validates `silica-app.toml`, spawns apps via `silica_proc::spawn` with their declared bounded `Untyped` memory and intermediate revocable grants, and exposes every grant in Capability Shield.
