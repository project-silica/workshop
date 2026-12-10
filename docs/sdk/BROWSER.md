# Capability-Isolated Multi-Process Browser & Servo Embedder Bridge

Silica isolates untrusted web content using kernel capability boundaries instead of seccomp filters or ambient namespaces. Every web origin runs in a dedicated, memory-bounded process holding **zero filesystem, zero direct TCP/DNS, and zero device capabilities**. Closing a tab revokes its Untyped capability in O(1), reclaiming all pages and threads immediately.

## Capability-Isolated Architecture

The browser splits privilege across four explicit components communicating exclusively over typed Silica IDL protocols:

```text
+-------------------------------------------------------------------+
|  browser-shell (Trusted UI Chrome, silica-sdk / silica.ui.Surface)|
|  Caps: ui, session:observe, dir:downloads:rw,                     |
|        silica.browser.Net:download+admin, silica.proc.Launcher    |
+-------------------+---------------------------+-------------------+
                    | silica.browser.Tab v1     | silica.browser.Net:
                    | (lent pixel Frame,        |   download + admin
                    |  4 KiB UiEvent ring,      |
                    |  wake Notification)       v
                    v             +---------------------------------+
+-------------------------------+ | browser-net (Network Broker)    |
| browser-content (Per-Origin)  | | Caps: net:tcp, net:dns,         |
| + Servo Embedder Bridge       | |       ca-certs (RO),            |
| Caps: silica.browser.Net:fetch| |       cookie-store (partitioned)|
|       ONLY (ZERO FS/TCP/DNS)  | +----------------+----------------+
+---------------+---------------+                  ^
                |      silica.browser.Net:fetch    |
                +----------------------------------+
```

### Capability Matrix

| Component | Allowed Capabilities | Explicitly Denied (Zero Authority) |
| --- | --- | --- |
| **`browser-shell`** | `silica.ui.Compositor:surface`, `silica.session.Manager:observe`, confirmed `dir:downloads:rw`, `silica.browser.Net:download+admin`, `silica.proc.Launcher:spawn` | Direct raw network sockets (`net:tcp`, `net:dns`), untrusted HTML/JS/CSS parsing |
| **`browser-net`** | `silica.net.Tcp`, `silica.net.Dns`, read-only `ca-certs`, origin-partitioned cookie/cache storage | Compositor surfaces, user `Downloads` directory, process spawning |
| **`browser-content`** (per origin/tab) | `silica.browser.Net:fetch` (fetch scope ONLY), lent BGRA8888 pixel `Frame`, lent 4 KiB `UiEvent` ring `Frame`, `wake` `Notification`, `silica.browser.Tab` server endpoint | **ALL** `silica.fs.Directory` (no `file://`), **ALL** `silica.net.Tcp` / `silica.net.Dns`, `silica.browser.Net:download` / `:admin`, **ALL** hardware/device capabilities |
| **`servo-silica-embedder`** (out-of-tree crate) | Pure library bridge inside `browser-content`; `#![forbid(unsafe_code)]`; depends ONLY on `silica-protocols`, `silica-idl-rt`, `silica-rt`, `silica-ui`, `silica-browser` | Zero ambient OS calls, zero POSIX shims |

## Published Browser Protocols

1. **`silica.browser.Net` v1** (`idl/protocols/silica/browser/net.idl`)
   - Scopes: `fetch = 0` (`browser-content`), `download = 1` (`browser-shell` only), `admin = 2` (`browser-shell` only).
   - `fetch_start(origin, method, url, headers, body, ready) -> req_id`: enforces valid HTTP/HTTPS URLs and CRLF-free headers; attaches cookies strictly partitioned by `origin`; verifies TLS 1.3 chains against `browser-net`'s read-only `ca-certs`.
   - `fetch_poll(req_id) -> (status, headers, body_chunk, done, tls_verified, is_download, suggested_filename)`: streams response chunks. When `is_download` is `true`, `browser-net` quarantines the payload so untrusted content cannot touch disk; `browser-shell` confirms with the user and streams via `read_download`.
   - `fetch_cancel(req_id)`: releases bounded inflight slots immediately.
   - `read_download(req_id, frame, offset, len) -> (read, done)` (`download` scope only): streams confirmed download bytes into `browser-shell`'s lent `Frame` for atomic write into `dir:downloads:rw`.
   - `clear_origin(origin)` (`admin` scope only): clears stored cookies/cache for one origin or all origins.

2. **`silica.browser.Tab` v1** (`idl/protocols/silica/browser/tab.idl`)
   - `attach(pixels, width, height, events, wake)`: binds `browser-shell`'s lent BGRA8888 pixel `Frame`, 4 KiB `UiEvent` shared ring, and frame-ready `Notification`.
   - `navigate(url)`: validates navigation and fetches strictly through `silica.browser.Net:fetch`.
   - `resize(pixels, width, height)`: release-before-grow replacement of the lent pixel `Frame`.
   - `poll_frame() -> (dirty, title, url, loading, tls_verified, damage_x, damage_y, damage_w, damage_h, pending_download_id, pending_download_name)`: reports exact dirty rectangle and document state; clears dirty state so idle tabs produce zero redundant repaints.
   - `a11y_snapshot(start_index)` & `a11y_perform(node_id, action)`: exports rendered DOM accessibility nodes into `browser-shell`'s `silica.ui.A11y` tree and dispatches semantic actions (`Activate`, `Focus`, `ScrollUp`, `ScrollDown`).

## Servo Embedder Bridge (`servo-silica-embedder`)

Upstream Servo (HTML/CSS/DOM/Layout/WebRender) integrates out-of-tree behind three bridge adapters in `target/servo-silica/` (`servo-silica-embedder`):

- **`SilicaWebViewHost` (`src/webview.rs`)**
  - Adapts Servo's software WebRender (`swgl` / `RenderingContext`) directly onto `silica.browser.Tab`'s lent BGRA8888 pixel `Frame` via `silica_ui::gamma::Canvas` with **zero intermediate framebuffer copies**.
  - Clips every rendered tile against `(0, 0, width, height)` via `Rect::intersect`, accumulates the union damage rectangle, and suppresses `wake` pulses when a tile clips empty.
  - Reports `WaitMode::Forever` when idle (`!wake_pending && !loading && damage.is_empty()`), maintaining **strictly `0` idle wakeups at rest**.
- **`SilicaNetworkBridge` (`src/network.rs`)**
  - Adapts Servo's `ResourceThreads` / `Fetch` pipeline strictly onto `silica.browser.Net:fetch`.
  - Validates at construction that the granted scope carries `BROWSER_NET_FETCH` and ZERO `BROWSER_NET_DOWNLOAD` or `BROWSER_NET_ADMIN` bits.
  - Refuses `file://` and non-HTTP(S) schemes (`net::Error::Denied`), rejects CRLF header injection (`net::Error::Invalid`), enforces a bounded `MAX_INFLIGHT = 16` request table (`net::Error::NoRoom`), and strips quarantined download bytes from content view.
- **`SilicaInputA11yBridge` (`src/input_a11y.rs`)**
  - Decodes fixed 16-byte `silica_protocols::ui::events::UiEvent` ring records into typed `ServoInputEvent`s (`Key`, `MouseMove`, `MouseButton`, `Wheel`, `Resize`, `Focus`, `Theme`, `Close`).
  - Serves paginated `TabA11yNode` snapshots and dispatches `a11y_perform` actions (`Activate`, `Focus`, `ScrollUp`, `ScrollDown`), rejecting unknown nodes or unsupported actions with `tab::Error::UnknownNode`.
- **`CapabilityAudit` (`src/capabilities.rs`)**
  - Mechanically audits `browser-content`'s capability set against zero-ambient invariants, failing closed on any `FsDirectory`, `NetTcp`, `NetDns`, `DeviceManager`, or elevated `silica.browser.Net` scope.

## Using `os/tools/servo-silica.sh`

Because full web engines are large and fast-moving, the browser is built out-of-tree under `target/servo-silica/` and distributed as a dual-signed `pkgstore` bundle at `target/bundles/silica-browser.pkg`, keeping the base `desktop.img` untouched and well under its `128 MiB` ceiling.

```bash
# Run the full pipeline: scaffold -> check -> pack -> verify
./os/tools/servo-silica.sh all
```

Individual subcommands:

| Subcommand | What it does |
| --- | --- |
| `scaffold` | Generates the standalone out-of-tree Cargo workspace at `target/servo-silica/` (`servo-silica-embedder`) wired to Silica's published crates and vendored dependencies for offline builds. |
| `check` | Compiles `servo-silica-embedder` and runs all embedder unit tests offline (frame lending, zero-copy damage clipping, zero idle wakeups, origin-scoped fetch delegation, CRLF/download quarantine, zero-ambient capability audit, `UiEvent` ring decode, and DOM `a11y_snapshot`/`a11y_perform`). |
| `pack` | Cross-compiles `browser-shell`, `browser-net`, and `browser-content` for `x86_64-silica-user.json`, writes a validated `silica-app.toml` (`id = "silica-browser"`, `memory_bits = 25`, `caps = ["ui", "session:observe", "dir:downloads:rw"]`) and `assets/servo-embedder-manifest.toml`, and packs + dual-signs (Ed25519 + ML-DSA-87) `target/bundles/silica-browser.pkg` via `silica-sdk pack`. |
| `verify` | Runs `silica-sdk verify` against `target/bundles/silica-browser.keys` (verifying both Ed25519 and ML-DSA-87 signatures, every file's BLAKE2s-256 digest and size, and `silica-app.toml` allowlist invariants) and confirms any cached `desktop.img` remains `<= 128 MiB` with zero browser binaries baked in. |

### Linking Upstream Servo (`libservo`)

When cross-compiling full upstream Servo (`github.com/servo/servo`) against `x86_64-silica-hosted.json` (using the sysroot from `./os/tools/toolchain-silica.sh sysroot`):

1. Enable Servo's software WebRender backend (`swgl`) and pass the lent `silica.browser.Tab` BGRA8888 buffer pointer/stride directly to `SilicaWebViewHost`.
2. Replace Servo's default `hyper`/OS-socket `Fetch` transport with `SilicaNetworkBridge` backed by `silica_protocols::browser::net::Client` (holding ONLY `fetch` scope).
3. Wire `SilicaInputA11yBridge::decode_ring_events` to Servo's `WebView::notify_input_event` and export Servo's accessibility tree nodes through `SilicaInputA11yBridge::a11y_snapshot` / `a11y_perform`.
4. Package the resulting `browser-content` ELF into `target/bundles/silica-browser.pkg` and sign with your release seed (`pkgmake` / `silica-sdk pack`).
