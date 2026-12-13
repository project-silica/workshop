# Building Native GUI Applications (`silica-sdk`)

`silica-sdk` eliminates all compositor, framebuffer, event-ring, resize, and accessibility boilerplate while preserving Silica's `#![no_std]` and `#![forbid(unsafe_code)]` guarantees.

## Minimal Complete Application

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

## The `App` Trait

```rust fragment
pub trait App {
    /// Render the current frame into `ctx.canvas`.
    fn render(&mut self, ctx: &mut RenderCtx<'_>);

    /// Handle one input or window lifecycle `UiEvent`.
    /// Return `true` to trigger an immediate repaint and damage commit.
    fn on_event(&mut self, ev: UiEvent, ctx: &mut EventCtx<'_>) -> bool { false }

    /// Handle an accessibility action (`silica.ui.A11y::perform`) for `node`.
    /// Also invoked when `A11yAction::Focus` targets an application node so
    /// multi-control apps can synchronize internal widget focus.
    /// Return `true` if handled (triggering a repaint).
    fn on_a11y_action(&mut self, node: u32, action: A11yAction, ctx: &mut EventCtx<'_>) -> bool { false }

    /// Append application-specific semantic nodes to `tree`, attaching top-level
    /// controls to `window_id` (`Role::Window`).
    /// Called immediately after `render`.
    fn build_a11y(&mut self, tree: &mut A11yTree, window_id: u32) {}
}
```

## Window Chrome & `RenderCtx`

By default (`WindowConfig::auto_chrome = true`), `AppWindow` handles Silica's visual design system automatically before calling `App::render`:

1. Clears the surface to transparent (`0x00000000`) so the compositor alpha-blends crisp **12 px rounded corners**.
2. Fills the rounded window body with `ctx.theme.surface_primary`.
3. Draws the 36 px translucent frosted-glass header strip (`set_glass_regions`) with live hover and press feedback on the top-right `[split] [expand] [x]` window controls.
4. Registers the root `Role::Window` and window control buttons in `ctx.a11y`.
5. After `App::render`, strokes the 1 px outer focus/hairline border and commits damage to `silica.ui.Surface`.

Use `ctx.content_rect()` to obtain the client bounding box below the header strip (`Rect::new(0, header_height, width, height - header_height)`).

### Custom Tabbed Headers & Badges

To add a status badge to the automatic header, configure `WindowConfig` and launch with `run_app_with_config`:

```rust fragment
let cfg = WindowConfig::new("Notes", 640, 480)
    .with_badge("Synced", true);
run_app_with_config(cfg, info, app)
```

For full control (such as horizontal tabs in a 68 px header), disable `auto_chrome` and call `ctx.clear_window_surface()`, `ctx.draw_header_with_tabs(...)`, and `ctx.draw_window_border()` inside `render`:

```rust fragment
let cfg = WindowConfig::new("Notes", 640, 480)
    .with_header_height(silica_sdk::TABBED_HEADER_HEIGHT)
    .with_auto_chrome(false);
```

`ctx.draw_header` and `ctx.draw_header_with_tabs` automatically record `WindowHeaderHits` back into `AppWindow`, so the `[split]`, `[expand]`, and `[x]` controls continue working without extra code. Access tab hit targets inside `on_event` via `ctx.header_hits().tabs`.

## Theme Synchronization

Silica supports two WCAG-AA verified themes:
- `ThemeKind::DaylightQuartz` (light)
- `ThemeKind::DarkPrism` (dark)

`AppWindow` synchronizes the active theme automatically on startup (`ProcessInfo::args[0]` and initial `Configure`) and whenever the user changes the desktop theme (a new `UiEvent::Configure`). Always draw using `ctx.theme` semantic tokens (`text_primary`, `text_secondary`, `text_muted`, `surface_primary`, `surface_elevated`, `accent_primary`, `accent_tint`, `divider_hairline`, `status_ok`, `status_warn`, `status_danger`) rather than hard-coded RGB values.

## `EventCtx` & Input Handling

`App::on_event` receives decoded `silica_sdk::UiEvent` values:
- `UiEvent::Key { usage: u16, pressed: bool, repeat: bool, mods: u8, ch: u32 }` — USB HID Page 7 `usage`, compositor key `repeat`, modifier bitmask (`MOD_SHIFT`, `MOD_CTRL`, `MOD_ALT`, `MOD_SUPER` in `silica_sdk::protocols::ui::events`), and Unicode scalar `ch` (when non-zero).
- `UiEvent::PointerMove { x: i32, y: i32, mods: u8 }` — surface-local pointer coordinates.
- `UiEvent::PointerButton { button: u16, pressed: bool, x: i32, y: i32, mods: u8 }` — `button == 1` is primary click.
- `UiEvent::PointerWheel { dx: i32, dy: i32, dx_120: i16, dy_120: i16, mods: u8 }` — scroll deltas in steps and in `1/120` detents (`UiEvent::wheel_120`).
- `UiEvent::Text { .. }` — composed text (`ev.text_str()`).
- `UiEvent::Configure { width: u32, height: u32, flags: u32, serial: u32, scale_pct: u16 }` — the window's whole state: size, focus (`CONFIGURE_FOCUSED`), theme (`CONFIGURE_DARK`), tile and scale. `AppWindow` applies it before your `on_event` sees it and always redraws and presents afterwards, naming `serial`, so the desktop knows your window shows its current state.
- `UiEvent::PointerLeave`, `UiEvent::Close`.

`EventCtx` (passed to both `on_event` and `on_a11y_action`) provides:
- `ctx.width()`, `ctx.height()`, `ctx.theme_kind()`, `ctx.theme()`, `ctx.focused()`, `ctx.tile()`
- `ctx.grants()` — typed capability grants (`&Grants`)
- `ctx.header_hits()` — latest header & tab hit rects
- `ctx.set_badge(label, ok)` / `ctx.clear_badge()` — dynamically update the automatic header status badge
- `ctx.request_redraw()` — schedule a repaint
- `ctx.request_tile(Tile)` — request floating / left / right / maximized tiling
- `ctx.request_close()` — close the window and exit with status `0`

## `silica_sdk::ui` Quick Reference

- `silica_sdk::ui::gamma`: `Canvas` (`fill_rect`, `with_clip`), `Color` (`rgb`, `rgba`, `with_alpha`), `Rect` (`new`, `contains`, `inset`, `is_empty`).
- `silica_sdk::ui::draw`: `fill_rounded_rect`, `stroke_rounded_rect`, `fill_circle`, `draw_line`.
- `silica_sdk::ui::font`: `GlyphAtlas`, `FontFamily::{Sans, Mono}`, `Weight::{Light, Regular, Medium, SemiBold}`, `draw_text`, `measure_text`.
- `silica_sdk::ui::a11y`: `A11yTree`, `A11yNode`, `Role::{Window, Button, TextInput, Label, Badge, List, ListItem}`, `ACTION_ACTIVATE`, `ACTION_FOCUS`, `ACTION_DISMISS`, `ACTION_SCROLL_UP`, `ACTION_SCROLL_DOWN`, `STATE_FOCUSED`, `STATE_DISABLED`. Note: button activation uses `A11yAction::Activate`.

## Wrapping Returned Capability Handles into Typed IDL Clients

When an IDL call returns a new capability `Handle` (for example `Directory::open_file` or `Directory::create_file` returning `reply.file: Handle`), wrap it in an owned `Channel` before constructing the typed client:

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

## Zero Idle Wakeups & Compositor Restart Recovery

`AppWindow::run` blocks on `Listener::recv_listening(slots::EVENTS, Wait::Forever)` with strictly zero periodic timers:
- Surface input events wake `slots::EVENTS` bit 16 only when the compositor writes to the 4 KiB shared event ring.
- `silica.ui.A11y` RPCs (`snapshot` and `perform`) arrive directly on the listener endpoint.
- If `compositor` restarts, `sessiond` signals `slots::EVENTS` bit 0; `AppWindow` automatically drops the stale surface, trims freed memory, creates a fresh surface, and repaints your preserved application state.
- Resizing up to `1920x1200` uses a **release-before-grow** strategy (freeing the CPU scratch buffer and trimming the heap before allocating a larger `SharedMemory` frame) so maximize transitions fit inside bounded Untyped memory budgets.

## Canonical Grant Slot Order (`Grants`)

When `sessiond` launches a `pkgstore` application, capabilities declared in `silica-app.toml` are always placed at fixed deterministic offsets from `silica_rt::slots::FIRST_GRANT`:

| Offset | Constant | Manifest Cap | Accessor on `Grants` |
| --- | --- | --- | --- |
| `+0` | `SLOT_COMPOSITOR` | `ui` | `grants.compositor()` / `compositor_client()` |
| `+1` | `SLOT_SESSION` | `session:observe` | `grants.session()` / `session_client()` |
| `+2` | `SLOT_AUDIO` | `audio:play` | `grants.audio()` / `audio_client()` |
| `+3` | `SLOT_DNS` | `net:dns` | `grants.dns()` / `dns_client()` |
| `+4` | `SLOT_TCP` | `net:tcp` | `grants.tcp()` / `tcp_client()` |
| `+5` | `SLOT_BUNDLE` | `bundle:ro` | `grants.bundle()` / `bundle_client()` |
| `+6 + i` | `SLOT_FIRST_DIR + i` | `dir:<name>:r\|rw` | `grants.dir(i)` / `dir_by_name(name)` / `dir_client(i)` / `dir_client_by_name(name)` |

Any capability **not** declared in `silica-app.toml` is left empty (`Cap::NONE`), so its accessor returns `None`.
