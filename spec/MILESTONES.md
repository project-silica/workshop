# Milestones

Active open items and bug tracking live in [OPEN_WORK.toml](OPEN_WORK.toml) and `os/bench/open.tsv`, not here.

## Universal Gate (Required at Every Milestone)

- All due size/bloat budgets (`spec/INVARIANTS.md` §2) and performance gates (`spec/VERIFICATION.md` §3) pass with **zero** open gaps in `os/bench/open.tsv` for due metrics.
- Boot matrix green: 1, 2, 8, 64 vCPUs x 256 MB and 16 GB RAM.
- Every new trust boundary has a promise beside the code, a pre-fix failing attack test, and 10 min clean fuzzing.
- Every new restartable component survives kill-under-load within deadline with zero leaks.
- Every published protocol has generated docs and a clean-room client; owner can inspect state, capabilities, and logs; lower-layer workarounds are fixed before building higher layers.
- Declared once via `SILICA_MILESTONE=<n> ./tools/test.sh --deep --fresh` from a fresh clone with zero skips.

## Exit Gates (M0–M9)

| M | Name | Exit Gate |
| --- | --- | --- |
| **M0** | Harness | Stub kernel builds 3 targets; `--fast` `< 60 s`; IDL compiler matches wire vectors; failing test prints 1 `ERROR:`; reproducible byte-identical builds. |
| **M1** | Kernel Core | Boots OVMF across boot matrix, prints serial, runs userspace syscall/exit; faults delivered to supervisor; panic backtrace symbolizes; 10 min syscall fuzz clean; model tests & M1 budgets pass. |
| **M2** | IPC, SMP, Caps | 1M IPC round trips on 8 vCPUs + mid-call revocation (`Gone`); Untyped exhaustion isolated; cap fuzz + Kani copy + exhaustive revoke + Loom clean; docs-only echo client/server; debug cap/thread inspect; `aarch64` parity; M2 perf gates met. |
| **M3** | Drivers & Services | Manifest service manager boots system; confined `virtio-blk`, `virtio-net`, and clean-room `nvme` hit hardware-limit throughput/p99 and recover from kill-under-load `<= 250 ms` with zero lost committed writes; hostile `virtio-rogue` fails every boundary; fault injection contained; hotplug disk add/remove; local framebuffer console + keyboard survive driver restarts; `trace`/`log`/`caps` inspectable; shutdown/reboot clean. |
| **M4** | Network Server *(Server Deliverable)* | Boots, DHCP/static net, RTC + NTP/NTS, serves 10k concurrent HTTP requests (64 conns, 1 KB–1 MB hash-verified, 0 errors) over `virtio-net` and `e1000e`; Noise IK remote management inspects, restarts, and updates services safely; `netd` kill resumes `<= 1 s`; parsers fuzzed 10 min; Linux tap interop green; 24 h mixed soak leak-free; `0` idle wakeups over 60 s; boot, idle-memory, and TCP gates met. |
| **M5** | Storage, Security & Updates | Disk install, A/B update + corrupt-B auto-rollback; power-cut crash consistency at every block boundary; full-disk clean errors; Secure/measured boot + TPM2 FDE; sandboxed WASI & C-ABI apps enforce directory grants + mid-run revocation; unmodified Rust `std` program passes; storage gates met. |
| **M6** | Desktop *(Desktop Deliverable)* | Login -> terminal + file manager + settings with glass panels at 60 fps software 1080p on 4 vCPUs, `<= 1` frame input-to-frame; saved doc survives forced power-off; compositor/app kill restores session; `0` idle wakeups; full accessibility tree; meets the Desktop UX Baseline below with approved golden images for every screen. |
| **M7a** | App Platform & SDK | Python & JS run on WASI component runtime with strict capability sandboxing (zero ambient FS/net/env); clean-room outside-dev SDK trial builds/packages a GUI app from docs alone; desktop launcher discovers and runs installed `pkgstore` apps dynamically, built-in apps ship as ordinary signed bundles, and the Dock updates live when a bundle is installed; apps open documents, use the file picker, post notifications, and share a typed clipboard through published protocols; `hosted/` C-ABI boundary audited capability-native (`spec/INVARIANTS.md` §3). |
| **M7b** | Real Browser (Servo) | Dedicated `project-silica/servo` repository builds real Servo (`servoshell`-grade UX: multi-tab browsing, bookmarks/favorites, history, omnibox/search, downloads, full WebPKI HTTPS) packaged as a signed `pkgstore` bundle and launched like any normal app under capability isolation on real websites. Browser chrome is drawn with the Silica toolkit (no foreign widget toolkit), uses the platform picker for downloads and uploads, and has find-in-page and zoom. |
| **M7c** | Native Self-Hosting | Dedicated `project-silica/` toolchain repository builds native Silica `rustc`, `cargo`, and `rust-lld` (targeting Silica directly, without a Linux/musl shim) packaged as a signed `pkgstore` bundle; on-device `cargo build` of an SDK GUI app and the Silica kernel reproduces host build bytes. |
| **M8** | Real Hardware & GPU | Passes `--full` on 1 named reference laptop + 1 named reference server; Wi-Fi, audio, external display, 100 suspend/resume cycles, hardware-limit battery idle/draw; server NVMe/NIC at wire/hardware limit; 1 week laptop dogfooding; Vulkan Venus conformance subset; `riscv64` boots. |
| **M9** | Virtualization & Release | `Vcpu` hypervisor boots isolated guest; 72 h soak on both reference machines; blank/corrupt recovery installer; outside-dev trial fixed; independent security review zero high findings; signed release + SBOM. |

## Desktop UX Baseline (M6, M7a, M7b)

The desktop is judged as a product, not a demo. Each item is checked by a guest test or an approved golden image.

- **Session:** first-run setup with passphrase confirmation; login; lock, log out, restart and shut down from the Dock; compositor, shell or app restart restores windows where they were.
- **Dock:** floating translucent Dock with labels on hover, running indicators, pin, unpin, reorder, context menu and real icons; its status cluster shows time and date, network, sound, privacy and Control Center (there is no top menu bar).
- **Windows:** rounded corners and shadows drawn by the compositor for every window; new windows centered at a size the app declares; size and position remembered per app.
- **Settings:** Appearance, Dock, Accessibility, Language & Region, Displays (resolution and scale), Sound, Network (DHCP, static, DNS), Keyboard & Pointer, Date & Time (time zone), Users & Passphrase, Privacy & Permissions, Notifications, Software Update, Storage, About; every control changes the system through a protocol and updates live.
- **Files and documents:** per-user home with Documents, Downloads, Pictures and Trash; open a file in the app that handles it; a file picker that hands the app only the file chosen; notifications.
- **Copy and text:** plain language with no internal names outside System Report; any script, right-to-left layout and input methods; every screen usable by keyboard alone.
- **Goldens:** approved images of every screen in Light and Dark at 100% and 200% scale (`spec/VERIFICATION.md` §2).

## Device Arrival Schedule

| M | Required Devices & Platform Services |
| --- | --- |
| **M1** | Serial console; UEFI framebuffer, boot entropy, wall-clock handoff |
| **M2** | Per-CPU timers; userspace IRQ routing |
| **M3** | PCIe ECAM + hotplug; `virtio-{blk,net,console,input,rng}`, `nvme`; framebuffer text console + kernel panic screen; shutdown/reboot |
| **M4** | RTC, NTP/NTS, `e1000e`, hardware watchdog |
| **M5** | NVMe/AHCI storage + multi-namespace disks, TPM 2.0 |
| **M6** | GOP + `virtio-gpu` (dual output), xHCI + USB HID hotplug, `virtio-sound` + HDA |
| **M8** | Reference laptop/server hardware (Wi-Fi, BT, battery/thermal/lid/suspend, native GPU, camera, USB storage) |
