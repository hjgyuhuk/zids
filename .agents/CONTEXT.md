---
name: context
description: Static facts of this project — goal, global invariants, and environment boundaries valid for months. Update only when a durable fact changes. Never add tasks, progress, temporary rules, or file/line locations here.
---

# Goal
- `zids`: standalone River Wayland desktop environment (`ziui-desktop`) and settings app (`ziui-settings`) consuming the upstream `ziui` Zig GUI library as an external package dependency without modifying `ziui`.

# Invariants
- **Strict upstream `ziui` boundary**: consume `ziui` solely through its public module exports (`@import("ziui")`); never patch or fork `ziui` internals for desktop-specific features.
- **Pure-Zig WM & UI testability**: window manager state (`src/wm_state.zig`), panels, wallpaper config, and icon atlas logic stay decoupled from Wayland C FFI so `zig build test` runs on all platforms (macOS, Linux, Windows).
- **Zero idle CPU burn**: event loops block on Wayland/D-Bus/inotify file descriptors and only tighten poll intervals while animations or fade-outs are active.
- **Native system backends**: use `libsystemd` `sd-bus` for BlueZ/SNI/Notifications and Wayland protocols (`river-*`, `wlr-output-management`) directly rather than scraping external CLI output where protocols exist.

# Environment & Boundaries
- **Toolchain**: Zig `0.17.1`.
- **Dependencies**: `ziui` (`https://github.com/hjgyuhuk/ziui`), `zigimg`, `zig-wayland` / `zig-xkbcommon` (Linux `waylock`), vendored static `plutovg`/`plutosvg` for SVG app icons, and vendored modified `waylock` (`vendor/waylock/`).
- **Linux system libraries**: `wayland-client`, `xkbcommon`, `libsystemd`, `libpam` + `wayland-protocols`/`wayland-scanner` (for bundled `waylock` / `ziui-idle`, optional via `-Dwaylock=false` / `-Didle=false`), plus `ziui`'s Linux graphics/font dependencies (`vulkan` when `-Dvulkan=true`, `EGL`/`GLESv2`, `freetype`, `fontconfig`).
- **Standard verification commands**: `zig build test`, `zig build`, `zig build -Dtarget=x86_64-windows`, `zig build -Dvulkan=false` (Linux), `zig build -Dvulkan=true` (Linux).
