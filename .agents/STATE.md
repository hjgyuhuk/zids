---
name: state
description: Current work state — focus, verified progress, blockers/unverified hypotheses, temporary guardrails for the active task, and next steps. Written as a handoff for the next session. Keep under ~100 lines: promote durable lessons to DECISIONS.md, delete superseded progress and expired guardrails.
---

# Now
- Focus: Extracted `zids` into a standalone repository consuming upstream `https://github.com/hjgyuhuk/ziui` via `build.zig.zon`.

# Progress
- [Done] Extracted all desktop shell modules (`src/*.zig`), River/wlr/BlueZ/SNI C bridges (`src/platform/*.c`), vendored SVG rasterizer (`vendor/plutovg`, `vendor/plutosvg`), session launcher (`scripts/ziui-session.sh`, `scripts/ziui-desktop.desktop`), and documentation (`doc/RIVER_DESKTOP.md`).
- [Done] Rewired imports from relative `ziui` paths to external `@import("ziui")` + `@import("zids")` with zero modifications to `ziui`.
- [Done] Integrated modified `waylock` (centered `wl_shm` password input box + username) under `vendor/waylock/` as a Linux build target (`-Dwaylock=true` default) and updated `lockScreen()` + `ziui-session.sh` to prefer the sibling `waylock` binary.
- [Done] Implemented native Zig `ziui-idle` daemon (`src/idle/`) using `ext-idle-notify-v1` + `systemd-logind` (`sd-bus`) with swayidle-compatible CLI/config parsing and updated `ziui-session.sh` to prefer sibling `ziui-idle`.
- [Done] Verified cross-platform builds & tests: macOS + Windows (`zig build test && zig build && zig build -Dtarget=x86_64-windows`) and Linux aarch64 (`zig build test && zig build -Dvulkan=false && zig build -Dvulkan=true`).

# Active Guardrails
- Keep `ziui` strictly read-only as a pinned external dependency in `build.zig.zon`.

# Next
- Optional P1 desktop features: virtual workspaces, region screenshot refinements, and `org.bluez.Agent1` PIN pairing UI.
