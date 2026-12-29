pub const wm_state = @import("wm_state.zig");
pub const river_protocol = @import("river_protocol.zig");
pub const taskbar = @import("taskbar.zig");
pub const titlebar = @import("titlebar.zig");
pub const ui_icons = @import("ui_icons.zig");
pub const app_registry = @import("app_registry.zig");
pub const icon_atlas = @import("icon_atlas.zig");
pub const start_menu = @import("start_menu.zig");
pub const window_switcher = @import("window_switcher.zig");
pub const sys_status = @import("sys_status.zig");
pub const status_panel = @import("status_panel.zig");
pub const notifications = @import("notifications.zig");
pub const wallpaper = @import("wallpaper.zig");
pub const idle_config = @import("idle/config.zig");

test {
    _ = wm_state;
    _ = taskbar;
    _ = titlebar;
    _ = ui_icons;
    _ = app_registry;
    _ = icon_atlas;
    _ = start_menu;
    _ = window_switcher;
    _ = sys_status;
    _ = status_panel;
    _ = notifications;
    _ = wallpaper;
    _ = idle_config;
}
