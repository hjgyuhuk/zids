---
name: decisions
description: Distilled engineering knowledge — generalized anti-patterns, confirmed patterns, and architectural trade-offs. Raw logs never land here. When a new decision reverses an old one, replace or remove the obsolete entry (rely on git history for archaeology).
---

# Anti-patterns
- ❌ **Clearing `setWindowClipBox` immediately when a pure-shrink unmaximize animation ends**: Wayland clients commit resized buffers asynchronously, exposing 1 frame of full maximized buffer at the restored position — hold the target clip box until `onWindowDimensions` confirms shrink (with a `250ms` fallback timer wired into poll timeout).
- ❌ **Moving `win.x`/`win.y` directly to proposed dimensions during top/left edge resize**: async client commits and grid-snapped terminals cause the opposite edge to jitter — anchor `win.y = anchor_bottom - win.actual_h` and `win.x = anchor_right - win.actual_w` against committed dimensions.
- ❌ **Opening a fresh short-lived `sd_bus` connection per BlueZ `StartDiscovery` call**: BlueZ stops discovery immediately when the caller's D-Bus unique name disconnects — keep a persistent mutex-guarded command bus connection in `src/platform/bt_status.c`.
- ❌ **Omitting `removed` listener on `river_libinput_device_v1`**: hot-plugging input devices leaks slots and keeps sending requests to dead proxies — attach a complete `river_libinput_device_v1_listener` with `removed` cleanup and static no-ops for unused callbacks.

# Confirmed Patterns
- ✅ **Asymmetric window geometry animation over River**: propose dimensions immediately on grow, defer `propose_dimensions` until completion on pure shrink while animating `set_position` + `set_clip_box`, and follow `visualRect().w` in SSD titlebar layout without resizing the Vulkan swapchain.
- ✅ **Conditional fullscreen Z-order elevation**: elevate a fullscreen window above its output's taskbar only when it is the topmost visible window on that output; otherwise keep it in normal Z-order so newly focused windows or dialogs appear on top.
- ✅ **External `ziui` package separation**: `zids` depends on upstream `ziui` via `build.zig.zon` and forwards `-Dvulkan` through `b.dependency("ziui", ...)`, isolating desktop shell churn from the core GUI library.
- ✅ **Isolated DPMS connection with mode confirmation & retry in `ziui-idle`**: toggle outputs via a short-lived `wl_display` using `zwlr_output_power_manager_v1` (avoiding re-entrant dispatch on the main `ext-idle-notify-v1` connection) and wait for `.mode == target_mode` with 300ms retry (up to 3 attempts) to survive transient DRM commit failures on `virtio-gpu`/River when waking from `Off`.
