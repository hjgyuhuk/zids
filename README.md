# zids — ziui Desktop System

A lightweight, native Wayland desktop environment for [River](https://codeberg.org/river/river) (0.5.x+), built in Zig `0.17.1` on top of the standalone [`ziui`](https://github.com/hjgyuhuk/ziui) GUI library.

<img width="1841" height="1152" alt="截屏2026-12-29 下午1 09 02" src="https://github.com/user-attachments/assets/1e826813-d5a2-4c1a-b238-3ab49055c53d" />

<img width="1604" height="864" alt="image" src="https://github.com/user-attachments/assets/ea7b033d-f72a-497b-a8c3-67cd287429e1" />

## Components

- **`ziui-desktop`** (`src/river_main.zig`, Linux): River window manager (`river-window-management-v1`, `river-xkb-bindings-v1`, `river-libinput-config-v1`, `river-input-management-v1`) + multi-monitor taskbars, SSD titlebars, Aero Snap & window animations, fullscreen mode, Start Menu, Alt+Tab switcher, SNI tray, Audio/Wi-Fi/Bluetooth/Battery panels, notifications & OSD, and `wl_shm` wallpaper host.
- **`ziui-settings`** (`src/settings_app.zig`, cross-platform UI + live Linux desktop sync): Standalone desktop settings app covering Appearance, Wallpaper, Sound, Display, Input, Network, Bluetooth, and Keyboard Shortcuts.
- **`waylock`** (`vendor/waylock/`, Linux): Bundled modified `waylock` (`ext-session-lock-v1` + PAM) screen locker with centered `wl_shm` password input box and username display; installs `zig-out/bin/waylock` and `zig-out/lib/pam.d/waylock` (disable with `-Dwaylock=false`).
- **`ziui-idle`** (`src/idle/`, Linux): Native Zig idle management daemon (`ext-idle-notify-v1` + `systemd-logind` via `sd-bus`), CLI/config-compatible with `swayidle` (disable with `-Didle=false`).
- **`scripts/ziui-session.sh` & `scripts/ziui-desktop.desktop`**: Ready-to-use `greetd` / Wayland session launcher with optional `polkit`, `fcitx5`, `ziui-idle`/`swayidle`, and `xdg-desktop-portal` startup.

## Build & Verify

```bash
# Cross-platform unit tests & ziui-settings build
zig build test
zig build

# Cross-compile ziui-settings for Windows
zig build -Dtarget=x86_64-windows

# Linux (builds ziui-desktop, ziui-settings, waylock, and ziui-idle)
zig build -Dvulkan=true   # default Vulkan 2D backend
zig build -Dvulkan=false  # GLES3/EGL fallback backend
zig build -Dwaylock=false -Didle=false # skip optional Linux helper binaries
```

See [doc/RIVER_DESKTOP.md](doc/RIVER_DESKTOP.md) for architecture details and `greetd` deployment instructions.
