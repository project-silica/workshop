# Porting a toolkit to Silica

Start with a single top-level window. The example below lets a toolkit own
its event loop and switches a solid swatch on each pointer press. Its only
grant is `ui`. The same loop can drive a software renderer that writes
premultiplied BGRA pixels. Keep the model outside the surface so it survives a
compositor restart.

## Build from this page

Run [workshop setup](../README.md) first. From the workshop root, run these
commands with a fresh app directory and an empty app build cache. The source
comes directly from this page. The final command verifies the signed bundle.
Development keys are for local testing only.

```bash
set -eu
mkdir -p target
dir=$(mktemp -d target/swatch.XXXXXX)
./tools/sdk.sh new swatch "$dir/app"
awk '/^\x60\x60\x60rust file=system\/sdk\/examples\/src\/toolkit.rs$/{inside=1;next} /^\x60\x60\x60$/{inside=0} inside' docs/PORTING_TOOLKITS.md > "$dir/app/src/main.rs"
./tools/sdk.sh build "$dir/app"
./tools/sdk.sh pack "$dir/app" "$dir/bundle"
./tools/sdk.sh verify "$dir/bundle" "$dir/bundle/dev.keys"
```

## A complete surface adapter

```rust file=system/sdk/examples/src/toolkit.rs
#![no_std]
#![no_main]
#![forbid(unsafe_code)]

extern crate alloc;
use alloc::vec::Vec;
use silica_sdk::protocols::ui::compositor::SurfaceRole;
use silica_sdk::rt::{
    END, ProcessInfo, slots,
    sys::{self, Wait},
};
use silica_sdk::surface::{SIG_COMPOSITOR_RESTART, SIG_SURFACE_EVENTS};
use silica_sdk::{Grants, Lost, Surface, SurfaceSpec, UiEvent};

silica_sdk::entry!(main);

fn main(info: &'static ProcessInfo) -> i64 {
    let Some(cap) = Grants::from_process(info).compositor() else { return 1 };
    let spec = SurfaceSpec { title: "Swatch".into(), role: SurfaceRole::Normal, min_width: 160, min_height: 120, glass_height: 0 };
    let mut surface = Surface::on(cap, spec, 480, 320);
    let mut events = Vec::new();
    let mut blue = true;
    let mut bits = SIG_COMPOSITOR_RESTART;
    loop {
        if bits & END != 0 {
            return 0;
        }
        let reconnect = bits & SIG_COMPOSITOR_RESTART != 0;
        if reconnect && !surface.connect() && surface.lost() != Some(Lost::PeerGone) {
            return 1;
        }
        let mut redraw = reconnect;
        if bits & SIG_SURFACE_EVENTS != 0 {
            surface.poll_events(&mut events);
            for event in events.drain(..) {
                match event {
                    UiEvent::Close => return 0,
                    UiEvent::Configure { .. } => redraw = true,
                    UiEvent::PointerButton { pressed: true, .. } => {
                        blue = !blue;
                        redraw = true;
                    }
                    _ => {}
                }
            }
        }
        if redraw && let Some((words, _, _)) = surface.frame() {
            words.fill(if blue { 0xff225bc8 } else { 0xff087c68 });
            if let Some(rect) = surface.frame_damage() {
                surface.present(&[rect]);
            }
        }
        if surface.lost() == Some(Lost::Revoked) {
            return 0;
        }
        let Ok(msg) = sys::recv(slots::EVENTS, Wait::Forever) else { return 1 };
        bits = msg.badge;
    }
}
```

## Renderer contract

* Use `silica_sdk::Surface` with the native runtime. For Rust std, disable
  SDK default features, enable `native` and use `NativeSurface` with the
  shared Silica runtime. The process shares an allocator and capability
  space. Each thread has its own IPC buffer. Do not add a second
  runtime or emulate file descriptors.
* Drain all events before layout. The SDK applies the latest configuration
  even after ring overflow. Set viewport size from the attached frame and
  transform logical coordinates by `scale_pct / 100` exactly once. Rebuild
  backing stores on size changes. Never retain a slice beyond the frame.
* Clear transparent layers when switching documents. Both buffers must
  contain a complete image before presentation. If your renderer reports
  exact damage, pass those rectangles directly. For speculative software
  repaints, `frame_damage()` compares the two existing buffers. Skip an
  unchanged frame. An empty rectangle list requests a full present.
* For animation, call `present_paced` with `SIG_FRAME_DONE`, and record a
  pending frame only when it succeeds. Wake for input, frame completion,
  revocation or a real engine notification. A skipped frame has no completion.
  Use `app_signal_bit` for private notifications.
* Render your title bar and controls on the right. Publish drag, control and
  glass material regions with `set_regions`. Leave transparent pixels where
  the compositor supplies glass. Expose the same hit targets in an
  `A11yTree`. Reuse the tree and call `clear()` on rebuild so each generation
  reaches the compositor. Resolve actions against the current tree.
* Dispatch IME text as a UTF-8 commit. Do not synthesize key presses from
  characters. Use the focus-gated typed clipboard and a live pointer grab for
  drag operations. See the [SDK guide](SDK.md) for Surface v8 and document
  delivery.
* Register a single `silica_rt::mem::watch_low` per program, or hold a
  `silica_native::MemoryWatch` on the std path. Release discardable caches
  on the owning thread and trim the heap. Keep the last presented frame
  alive until replacement or revocation.

## Verify the port

Run `./tools/check-docs.sh` to check the printed source against the compiled
example and `./tools/test.sh --guest desktop` to exercise the compositor,
including UTF-8 composition, input focus, revocation and restart. For a
foreign renderer, measure compositor damage before and after moving the
pointer over static content. A stationary application should remain asleep.
