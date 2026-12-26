# Silica Application SDK Guide

Every Silica application—native Rust GUI, WASI 0.2 component, C program, or ported foreign toolkit—receives only the exact kernel capabilities explicitly granted by its parent (`sessiond` for desktop apps). There is no global filesystem root, no ambient network access, and no privilege escalation path.

For WASI 0.2 components and the non-POSIX C ABI (`silica.h`), see [RUNTIMES.md](./RUNTIMES.md).

---

## 1. Quick Start (`./tools/sdk.sh`)

Run `./tools/toolchain.sh --prebuilt` first to install the native compilers and freestanding libraries. The default `amd64` port supports both Intel and AMD processors. For Arm64, pass `--arch aarch64` to both `build` and `pack`.

```bash
# 1. Scaffold a new #![no_std], #![forbid(unsafe_code)] GUI app
./tools/sdk.sh new notepad target/notepad

# 2. Cross-compile offline for amd64-projectsilica-silica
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
- `src/main.rs` — interactive GUI app with accessibility support.

`sdk.sh build` uses the registered Silica target, the toolchain's freestanding `core`, `alloc` and `compiler_builtins`, and the workshop's vendored sources. `pack` takes release builds from the same `CARGO_TARGET_DIR` and checks the ELF machine and executable entry before signing. Use `--bin <path>` to supply a specific executable, including a debug build.

### On a machine that runs Silica

`./tools/native-sdk.sh --arch <arch>` builds the SDK for the machine itself: `rustc`, Cargo, Clang, LLD and `silica-sdk` as programs of Silica, their libraries, and Silica's own sources. It is one bundle, `silica-sdk`. `pkgmake bundle` signs it and `silica-remote install` installs it.

Its application is the Workbench, a terminal with a folder for projects:

```
cargo new hello                  a Rust program with std
clang++ -O2 main.cc -o main      a C++ program
silica-sdk new notepad notepad   a GUI application, as above; `cargo build --release` builds it
silica-sdk sources silica        Silica's sources; there, `cargo build --release
                                 --manifest-path system/Cargo.toml -p virtio-rng` builds a driver
```

A program started there may change the folder it is started in and nothing else of yours. That folder is in `/projects`, or in `/downloads`, which is your Downloads. Cargo and your own programs may use the network; compilers, build scripts and macros may not. What Cargo builds there is byte for byte what it builds on the workstation from the same sources.

A window has 4 GiB for all that runs in it. A program takes nearly all that is free and leaves up to 256 MiB for one in another tab, so two builds at a time need two windows. Cargo shares its part among the compilers that run together; the last crate, often the largest, is compiled alone with all of it.

---

## 2. Building Native GUI Applications (`silica-sdk` & `kit`)

`silica-sdk` (`system/sdk`) is `#![no_std]` and `#![forbid(unsafe_code)]`. It re-exports `kit` (`silica_ui::kit`), `keys` (`silica_ui::keys`), `ui` (`silica_ui`), `protocols` (`silica_protocols`), `rt` (`silica_rt`), `pkg` (`silica_pkg`), and `idl` (`silica_idl_rt`).

New native apps should implement [`KitApp`] using the declarative retained-mode Silica Glass toolkit (`silica_sdk::kit`), which automatically provides:
- Two-pass flex/stack/overlay/scroll layout, UAX #14 text wrapping, and RTL mirroring.
- Live Light/Dark theme, system `AccentColor`, and HiDPI (`scale_pct`) scaling from the compositor state slot.
- Automatic `Surface::set_regions` (drag strip, client controls, and live optical glass `MaterialRegion`s).
- Per-node visual fingerprint diffing with buffer-age-2 coherent partial damage `Surface::present`.
- Automatic push-model `silica.ui.A11y` tree generation and `UiEvent::A11yPerform` dispatch.
- Tab/Shift+Tab focus management, keyboard activation, focus-gated clipboard Cut/Copy/Paste, cursor shapes, and strictly zero idle wakeups.

### Minimal Complete Application (`KitApp`)

```rust file=system/sdk/examples/src/counter.rs
#![no_std]
#![no_main]
#![forbid(unsafe_code)]

extern crate alloc;

use alloc::format;
use alloc::string::String;
use alloc::vec;
use silica_sdk::kit::{
    Align, ButtonVariant, Edges, Node, TextColor, TextOverflow, WindowControl, button, button_with_icon, card, column, label_styled,
    progress_bar, row, title_bar, toggle,
};
use silica_sdk::ui::icons::SvgIcon;
use silica_sdk::ui::tokens::{Metrics, TypeRamp};
use silica_sdk::{KitApp, UpdateCtx, ViewCtx, run_kit_app};

silica_sdk::entry!(main);

#[derive(Clone)]
enum Msg {
    Increment,
    Reset,
    ToggleGoal(bool),
    WindowControl(WindowControl),
}

struct CounterApp {
    count: u32,
    track_goal: bool,
}

impl KitApp for CounterApp {
    type Msg = Msg;

    fn view(&self, _ctx: &ViewCtx<'_>) -> Node<Msg> {
        let progress = self.count.min(10) * 100;
        let summary = if self.track_goal {
            format!("{} of 10 steps completed", self.count.min(10))
        } else {
            format!("Current count: {}", self.count)
        };

        let mut card_items = vec![
            label_styled("count", format!("{}", self.count), TypeRamp::LARGE, TextColor::Primary, TextOverflow::Clip),
            label_styled("summary", summary, TypeRamp::BODY, TextColor::Secondary, TextOverflow::Wrap),
            row(
                "actions",
                vec![
                    button_with_icon("inc", SvgIcon::Plus, "Increment", ButtonVariant::Primary, Some(Msg::Increment)),
                    button("reset", "Reset", ButtonVariant::Secondary, (self.count > 0).then_some(Msg::Reset)),
                ],
            )
            .gap(Metrics::SPACE_2)
            .align(Align::Center),
            toggle("goal", "Track progress to 10", self.track_goal, Some(Msg::ToggleGoal)),
        ];
        if self.track_goal {
            card_items.push(progress_bar("pb", "Goal progress", progress));
        }

        column(
            "root",
            vec![
                title_bar("tb", "Counter", Some(Msg::WindowControl)),
                column("body", vec![card("main_card", Some(String::from("Counter")), card_items)])
                    .fill()
                    .padding(Edges::all(Metrics::SPACE_4)),
            ],
        )
        .fill()
    }

    fn update(&mut self, msg: Msg, ctx: &mut UpdateCtx<'_>) {
        match msg {
            Msg::Increment => self.count = self.count.saturating_add(1),
            Msg::Reset => self.count = 0,
            Msg::ToggleGoal(v) => self.track_goal = v,
            Msg::WindowControl(ctrl) => ctx.handle_window_control(ctrl),
        }
    }
}

fn main(_info: &'static silica_sdk::rt::ProcessInfo) -> i64 {
    run_kit_app("Counter", 460, 320, CounterApp { count: 0, track_goal: true })
}
```

### The `KitApp` Trait & Contexts

```rust fragment
pub trait KitApp {
    type Msg: Clone;

    /// Build the declarative widget tree for the current state.
    fn view(&self, ctx: &ViewCtx<'_>) -> Node<Self::Msg>;

    /// Apply one message produced by user or accessibility interaction.
    fn update(&mut self, msg: Self::Msg, ctx: &mut UpdateCtx<'_>);

    /// Handle application-defined notification bits on `slots::EVENTS` (`bits >= 1 << 32`).
    fn on_signal(&mut self, bits: u64, ctx: &mut UpdateCtx<'_>) {}

    /// Observe raw `UiEvent`s not consumed by `KitRuntime` (e.g. app-global shortcuts).
    fn on_event(&mut self, ev: UiEvent, ctx: &mut UpdateCtx<'_>) -> bool { false }
}
```

- `ViewCtx` provides `theme` (already resolved with active Light/Dark + `AccentColor`), `theme_kind`, `accent`, logical `width` / `height`, `scale_pct`, `focused`, `tile`, and `rtl`.
- `UpdateCtx` provides `grants()`, `width()`, `height()`, `scale_pct()`, `theme_kind()`, `accent()`, `focused()`, `tile()`, `handle_window_control(WindowControl)`, `request_tile(Tile)`, `request_close()`, `set_title(&str)`, `set_rtl(bool)`, `clipboard_set(&str)`, and `clipboard_get()`.
- Use `run_kit_app(title, w, h, app)` or `run_kit_app_with_config(WindowConfig::new(...), info, app)` to launch the zero-idle-wakeup loop.

### Kit Widget & Layout Catalog (`silica_sdk::kit`)

Every node carries a deterministic `NodeId` (pass any `&str` key, or derive list keys with `NodeId::from_str("row").child(i)`):

- **Layout:** `column`, `row`, `stack` (overlay), `scroll`, `spacer`, `divider`, `card`, `grouped_section`. Fluent modifiers: `.width(Length::{Fit, Fixed(px), Fill(w)})`, `.height(...)`, `.fill()`, `.fill_width()`, `.size(w, h)`, `.min_size(w, h)`, `.max_width(w)`, `.padding(Edges)`, `.gap(px)`, `.align(Align)`, `.justify(Justify)`, `.background(Color)`, `.border(Color)`, `.radius(px)`, `.elevation(Elevation)`, `.material(MaterialKind)`, `.a11y_name(...)`.
- **Chrome & Navigation:** `title_bar` (unified glass toolbar with automatic `drag`, `controls`, and `MaterialKind::Toolbar` regions), `sidebar` (`MaterialKind::WindowSidebar` rail with badges), `tabs`, `segmented`, `menu` (`MenuItem` with icon, shortcut, destructive flag, separator), `alert_dialog` / `Widget::Sheet` (modal dialog with Escape dismissal and scrim hit-trapping).
- **Controls:** `button`, `button_with_icon` (`Primary`, `Secondary`, `Plain`, `Destructive`, disabled when `on_press == None`), `icon_button`, `toggle`, `checkbox`, `radio`, `slider`, `stepper`, `text_field`, `search_field`, `secure_field`.
- **Data & Feedback:** `label`, `label_styled` (`TypeRamp::*`, `TextColor::*`, `TextOverflow::{Wrap, Ellipsis, Clip}`), `table` / `list` (virtualized: only lays out, paints, and publishes visible rows), `progress_bar`, `spinner`, `tooltip`, `empty_state`.
- **Design Tokens (`silica_sdk::ui::tokens`):** Always style with `Theme` semantic tokens (`text_primary`, `text_secondary`, `text_muted`, `surface_primary`, `surface_elevated`, `accent_primary`, `accent_tint`, `divider_hairline`, `status_ok`, `status_warn`, `status_danger`), `TypeRamp`, `Metrics`, `Radii`, `Elevation`, and `MaterialKind` rather than hard-coded RGB values.

For custom pixel-level rendering (e.g. terminal grid or canvas viewport), `App` / `AppWindow` / `run_app` remain available alongside `KitApp`.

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

`KitWindow::run` and `AppWindow::run` block on `sys::recv(slots::EVENTS, Wait::Forever)` with zero periodic timers:
- Surface input wakes `slots::EVENTS` bit 16 when the compositor writes to the shared event ring.
- If `compositor` restarts, `sessiond` signals `slots::EVENTS` bit 0; the SDK drops the stale surface, trims freed memory, recreates the surface, and repaints preserved state.
- Resizing uses release-before-grow (freeing the non-displayed buffer and trimming the heap before allocating a larger `SharedMemory` frame) to stay within bounded `Untyped` memory budgets.

---

## 3. Porting Foreign Toolkits & Runtimes (`Surface` v8)

Applications that bring their own rendering engine, event loop, or Rust `std` / C runtime (such as a browser engine, game, or foreign UI toolkit) talk directly to `silica_sdk::Surface` (for `silica_rt` programs) or `silica_sdk::NativeSurface` (feature `native`, for Rust `std` programs on Silica's non-POSIX libc).

The [toolkit porting guide](PORTING_TOOLKITS.md) includes a complete
software renderer and a clean build from its source block. For a new native
app, use the counter above. `silica_sdk::kit` re-exports `silica_ui::kit`.
Keep durable state in your `KitApp`, use stable keys for repeated children,
and derive the tree from the current `ViewCtx`. Keep service calls in
`update`, since `view` can run again on a scale or theme change.

### Surface v8 input and data transfer

Use `Surface::client()` for the generated protocol methods. Handle a missing
client during reconnection. `clipboard_offer` lends a read-only frame with
MIME labels and a byte length. `clipboard_types` and `clipboard_read` require
focus. Lend a writable destination and consume only the returned length.
Keep the offer alive while it is available. `start_drag` also requires an
active primary pointer grab. Call `set_text_input` with the caret rectangle
and surrounding text while editing, and disable it on blur. Never send a
password as surrounding text. Append committed `UiEvent::Text` chunks via
`text_str()` in order. A single user-visible character can span records.

### Worked Example: Servo (`servo/ports/servoshell/silica/`)

Servo runs as a Rust `std` application over `silica-native` + `silica_sdk::NativeSurface` without any POSIX shims or background polling threads:

1. **Create the surface.** Call `NativeSurface::on(compositor_cap, SurfaceSpec { title, role: SurfaceRole::Normal, min_width, min_height, glass_height }, w, h)` and then `connect()`. The SDK lends the compositor a 4 KiB event ring (`EVENT_RING_VERSION = 4`) and read-only access to client-owned BGRA8888 pixels. Draw via `frame()` or `scaled_canvas()`. When a second buffer fits, the SDK draws into the one off screen. It can also operate with a single buffer.
2. **Level-Triggered Seqlock State + Edge Events:** Call `poll_events(&mut events)` on wakeup (`SIG_SURFACE_EVENTS`). `Surface` drains edge events (`Key`, `Text`, `PointerMove`, `PointerButton`, `PointerWheel`, `PointerLeave`, `A11yPerform`, `Close`) AND reads the lock-free seqlock `SurfaceState` slot at byte offset `3840` of the same 4 KiB page. Even if pointer motion overflows the ring while a heavy frame renders, the latest `width`, `height`, `scale_pct`, `focused`, `dark`, `accent`, `tile`, `closed`, and `serial` are never lost.
3. **Compositor-Owned Glass & Window Geometry:** The compositor owns outer 16 px rounded corners, layered shadows, and live linear-light backdrop blur. The client draws a crisp rectangular surface, leaves pixels transparent (`alpha == 0`) behind glass bars, and declares drag zones, client-owned controls, and optical material regions in a single call to `surface.set_regions(&drag, &controls, &material)`.
4. **Present changed pixels.** Pass damaged rectangles to `present(&damage)` or `present_paced(&damage, SIG_FRAME_DONE)`. Servo uses `frame_damage()` to compare completed software frames against the displayed buffer. On `None`, skip presentation and leave pacing idle. An empty list would request a full repaint. After a successful paced present, wait for `SIG_FRAME_DONE` before submitting the next frame. Occluded and minimized surfaces also receive completion.
5. **Push-Model Accessibility (Zero Blocking Pulls):** Build an `A11yTree` in-process and push it via `surface.push_a11y_tree(&tree)` (`Surface::set_a11y_tree @16`, backed by a single reusable read-only lent frame). Handle semantic actions directly when `UiEvent::A11yPerform { node_id, action }` arrives in the normal event stream—no extra endpoint, thread, or blocking IPC server is required.
6. **Handle restart and revocation.** After `Some(Lost::PeerGone)`, wait for `SIG_COMPOSITOR_RESTART` on `slots::EVENTS` and call `surface.connect()` to restore the window with preserved app state. Exit cleanly on `Some(Lost::Revoked)`.
7. **Respond to memory pressure.** Hold a `silica_native::MemoryWatch` for the process lifetime. On the low-memory wake, Servo requests WebRender cache eviction and script garbage collection, clears resident HTTP and glyph caches, and trims free heap storage. The notification is driven by allocator activity.

---

## 4. Capabilities, Manifests & Live Revocation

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
| `memory_bits` | No | Integer in `20..=36` (1 MiB–64 GiB; default `24` = 16 MiB). All the memory the process starts with; a machine with less memory gives a large one less. Only `system:pressure` lets it grow. |
| `caps` | No | Up to `16` unique capabilities from the allowlist below (default `[]`). |

### Allowed Capabilities & Canonical Grant Slot Order (`Grants`)

Capabilities declared in `silica-app.toml` are placed at fixed offsets from `silica_rt::slots::FIRST_GRANT` (undeclared slots remain `Cap::NONE`):

| Offset | Manifest Cap | Protocol & Scope | `Grants` Accessor |
| --- | --- | --- | --- |
| `+0` | `ui` | `silica.ui.Compositor` (app-badged identity grant) | `compositor()` / `compositor_client()` |
| `+1` | `session:observe` or `session:launch` | `silica.session.Manager` observation or observation plus launch | `session()` / `session_client()` |
| `+2` | `audio:play` | `silica.audio.Mixer:play` | `audio()` / `audio_client()` |
| `+3` | `net:dns` | `silica.net.Dns:lookup` | `dns()` / `dns_client()` |
| `+4` | `net:tcp`, `net:udp`, `net:loopback-listen` | `silica.net.Tcp:connect` (outbound), datagrams, listening on the loopback address | `tcp()` / `tcp_client()` |
| `+5` | `bundle:ro` | `silica.fs.Directory` (read-only bundle root) | `bundle()` / `bundle_client()` |
| `+6..=+10` | *(system bundles only)* | Home, volumes, devices, system, slots (signed `system.keys` bundles only) | `SLOT_HOME`..`SLOT_SLOTS` |
| `+11` | `notify` | `silica.ui.Notifications:notify` | `notifications_client()` |
| `+12` | `picker`, `screencast` | `silica.session.Picker:open+save`, and sharing a screen the user picks | `picker_client()` |
| `+13` | single-instance delivery | `silica.app.Activation` server | `activation()` |
| `+14` | *(none)* | The program loader, held by the runtime | — |
| `+15` | `fonts:ro` | `silica.fs.Directory` (system fonts, read-only) | `fonts()` / `fonts_client()` |
| `+16` | `certs:ro` | `silica.fs.Directory` (TLS root certificates, read-only) | `certs()` / `certs_client()` |
| `+17` | `audio:capture` | `silica.audio.Mixer:capture` | `audio_capture()` / `audio_capture_client()` |
| `+18` | `camera:capture` | `silica.camera.Device` | `camera()` / `camera_client()` |
| `+19` | `gpu:render` | `silica.gpu.Device` | `gpu()` / `gpu_client()` |
| `+20` | `downloads:rw` | `silica.fs.Directory` (the user's downloads) | `SLOT_DOWNLOADS` |
| `+21` | `system:pressure` | `silica.system.Pressure`: memory lent beyond `memory_bits`, and notice when it runs short | `grow_heap()` / `pressure_client()` |
| `+22` | `power:observe`, `power:wakelock` | `silica.power.Manager` | `SLOT_POWER` |
| `+23 + i` | `dir:<name>:r\|rw` | `silica.fs.Directory` scoped to `/apps/<id>/<name>` | `dir(i)` / `dir_by_name(name)` / `dir_client*` |

An app with `system:pressure` starts with `memory_bits` and its heap grows by what the session lends it. `AppWindow` arranges that; a program without a window calls `Grants::grow_heap()` once.

`PowerStatus` has no invented readings: with no sensor or battery, `source` is `unspecified`, `battery_pct` is `255` and `thermal_mc` is the smallest `i32`.

Unknown or privileged capabilities (e.g. `machine`, `root`, `system:power`, `ui:shell`, `session:control`, `net:listen`, `bundle:rw`, or path-escaping `dir:../etc:rw`) are refused by name (`AppManifestError::ForbiddenCap`).

### Opening documents and notifying the user

Declare `handles = ["text/*"]` and `single_instance = true` to receive text
documents. Serve `silica.app.Activation` on `SLOT_ACTIVATION` alongside the
event notification using `serve_events_until` and `activation::dispatch`.
An activation may carry only arguments. Match names in order to the present
file handles (up to four). Treat names as labels. Wrap each handle in
`Channel::owned` to call `silica.fs.File`. Return `busy` if accepting a
document would discard edits. See [Text](../system/desktop/apps/text/src/main.rs)
for the event loop.

For a user-initiated Open or Save, request `picker`. Pass MIME filters to
`open_file` or `open_files`. Use `save_file` with a suggested name and MIME
type to get a writable file. Keep the document dirty until writes and
`sync` succeed. Cancellation leaves the current document unchanged.
To open a file in another application, request `session:launch` and pass a
read-only handle, display name and MIME type to `Manager::open`.

With `notify`, call `notifications_client().post` on the available client
with a title, body, action labels and icon. Keep the returned ID to dismiss
your own notification. Listing other applications' notifications, responding
and changing Do Not Disturb belong to the desktop shell.

### O(1) Live Revocation

`sessiond` derives every app capability through an intermediate revocable CSpace gate. When the user revokes a grant in Capability Shield, `sys::cap_revoke` invalidates it in O(1):
- Native IPC returns `Err(CallError::Transport(TransportError::Revoked))` (or `PermissionDenied`). Use `Grants::is_alive(cap)` and `Grants::is_revoked(&err)` and never panic on revoked handles.
- Release cached child handles when a directory grant is revoked so the UI reflects actual authority.

---

## 5. Packaging, Signing & `pkgstore`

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

### Native packaging tools

Build the same Rust commands for a Silica guest from the workshop root.
Use `aarch64-projectsilica-silica` for Arm64.

```bash
target=amd64-projectsilica-silica
(
  cd os
  CARGO_TARGET_DIR="$PWD/../target/native-packaging" ../tools/silica-cargo.sh \
    build --release --locked --offline --target "$target" --bin pkgmake --bin silica-sdk
)
./tools/test.sh --arch all --guest toolchain
```

The executables are in `target/native-packaging/$target/release/`. The test
launches each as a Silica child with explicit directory grants. It uses
a public test fixture for signing. Keep production signing keys offline.

In a native workspace, `silica-sdk new example /work/example` resolves the
SDK under `/work/system/sdk`. Set `SILICA_ROOT` to select another granted
workspace. A path in the environment grants no access by itself.

For application bundles, run `silica-sdk verify /bundle /trust/keys` with
read-only access to the bundle and separately provisioned public keys.
For a detached manifest, run the following command with one trusted signer
record, the expected package name and a stable read-only source tree.

```text
pkgmake verify /trust/keys protocols /src /out/manifest /out/signature
```

The command checks both signatures and reconstructs the canonical manifest
from all files under `/src`. It prints the package identity on success.
Changing a file, adding an unlisted file, omitting a file or supplying a
different package name fails verification. The check covers the bytes read
during that invocation. Use the package store for immutable installation.

### Importing & Dynamic Discovery

Clients holding `silica.pkg.Store:import` install bundles atomically in three steps:
1. `begin(frame, manifest_len)` — validates binary manifest + dual signature against `pkg.keys` (refuses unsigned with `Error::Unsigned`).
2. `need(from)` + `put(index, frame, len, last)` — uploads missing files; digest mismatches fail with `Error::WrongFile`.
3. `commit()` — atomically publishes the bundle; power loss before `commit` leaves nothing visible.

`sessiond` holds `silica.pkg.Store:read`, enumerates bundles, validates `silica-app.toml`, spawns apps via `silica_proc::spawn` with their declared bounded `Untyped` memory and intermediate revocable grants, and exposes every grant in Capability Shield.
